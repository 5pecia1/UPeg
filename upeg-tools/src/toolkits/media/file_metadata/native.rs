use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, ExitStatus, Stdio};
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant};

use serde_json::{Map, Value, json};
use upeg_core::FileValue;

use super::super::file_input_bytes;

const MAX_INPUT_BYTES: usize = 50 * 1024 * 1024;
const MAX_JSON_BYTES: u64 = 4 * 1024 * 1024;
const TIMEOUT: Duration = Duration::from_secs(15);
const UNAVAILABLE: &str = "The bundled ExifTool reader is unavailable.";
const BAD_OUTPUT: &str = "ExifTool could not read the file metadata.";
const INVALID_FILE: &str =
    "The file is invalid or damaged and ExifTool could not read its metadata.";
const UNSUPPORTED: &str = "ExifTool does not support metadata inspection for this file type.";

#[cfg(windows)]
const LAUNCHER: &str = "exiftool.exe";
#[cfg(not(windows))]
const LAUNCHER: &str = "exiftool";

pub(super) fn inspect(input: &FileValue) -> Result<Value, String> {
    let bytes = file_input_bytes(input)?;
    if bytes.is_empty() {
        return Err("The input file is empty.".into());
    }
    if bytes.len() > MAX_INPUT_BYTES {
        return Err("The input file exceeds the 50 MiB limit.".into());
    }

    let root = std::env::var_os("UPEG_EXIFTOOL_DIR")
        .map(PathBuf::from)
        .ok_or(UNAVAILABLE)?;
    let launcher = resolve_launcher(&root)?;
    inspect_bytes(input, bytes, &launcher)
}

fn resolve_launcher(root: &Path) -> Result<PathBuf, String> {
    if !root.is_absolute() {
        return Err(UNAVAILABLE.into());
    }
    let root = root.canonicalize().map_err(|_| UNAVAILABLE)?;
    let launcher = root
        .join(LAUNCHER)
        .canonicalize()
        .map_err(|_| UNAVAILABLE)?;
    if !launcher.starts_with(&root) || !launcher.is_file() {
        return Err(UNAVAILABLE.into());
    }
    Ok(launcher)
}

fn inspect_bytes(input: &FileValue, bytes: &[u8], launcher: &Path) -> Result<Value, String> {
    let name = input
        .name
        .rsplit(['/', '\\'])
        .next()
        .filter(|name| !name.is_empty())
        .unwrap_or("file");
    let suffix = name
        .rsplit_once('.')
        .map(|(_, extension)| extension)
        .filter(|ext| {
            !ext.is_empty()
                && ext.len() <= 16
                && ext.bytes().all(|byte| byte.is_ascii_alphanumeric())
        })
        .map_or_else(String::new, |extension| format!(".{extension}"));

    // A private directory keeps the temporary copy separate from unrelated files.
    let scratch = tempfile::tempdir().map_err(|_| "Could not prepare a temporary file.")?;
    let filename = format!("input{suffix}");
    let path = scratch.path().join(&filename);
    {
        let mut file =
            std::fs::File::create(&path).map_err(|_| "Could not prepare a temporary file.")?;
        file.write_all(bytes)
            .map_err(|_| "Could not prepare a temporary file.")?;
    }

    let mut command = Command::new(launcher);
    command
        .current_dir(scratch.path())
        .env_clear()
        .args([
            "-config",
            "",
            "-json",
            "-G1:4",
            "-a",
            "-n",
            "-struct",
            "-x",
            "System:all",
            "-charset",
            "filename=UTF8",
            "--",
        ])
        .arg(filename);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt as _;

        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        command.creation_flags(CREATE_NO_WINDOW);
        for key in ["SystemRoot", "WINDIR", "TEMP", "TMP"] {
            if let Some(value) = std::env::var_os(key) {
                command.env(key, value);
            }
        }
    }

    let (status, json) = read_bounded(&mut command, TIMEOUT)?;
    let mut records: Vec<Map<String, Value>> =
        serde_json::from_slice(&json).map_err(|_| BAD_OUTPUT)?;
    if records.len() != 1 {
        return Err(BAD_OUTPUT.into());
    }
    let record = records.pop().ok_or(BAD_OUTPUT)?;
    report(name, bytes.len(), record, status.success())
}

fn read_bounded(command: &mut Command, timeout: Duration) -> Result<(ExitStatus, Vec<u8>), String> {
    const TIMED_OUT: &str = "ExifTool timed out while reading metadata.";
    let mut child = command
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| UNAVAILABLE)?;
    let deadline = Instant::now() + timeout;
    let result = (|| {
        let stdout = child.stdout.take().ok_or(BAD_OUTPUT)?;
        let (send, receive) = mpsc::sync_channel(1);
        thread::Builder::new()
            .name("exiftool-output".into())
            .spawn(move || {
                let mut output = Vec::new();
                let result = stdout
                    .take(MAX_JSON_BYTES + 1)
                    .read_to_end(&mut output)
                    .map_err(|_| BAD_OUTPUT)
                    .and_then(|length| {
                        if length as u64 > MAX_JSON_BYTES {
                            Err("ExifTool metadata exceeds the output size limit.")
                        } else {
                            Ok(output)
                        }
                    });
                let _ = send.send(result);
            })
            .map_err(|_| BAD_OUTPUT)?;

        let output = receive
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
            .map_err(|error| match error {
                mpsc::RecvTimeoutError::Timeout => TIMED_OUT,
                mpsc::RecvTimeoutError::Disconnected => BAD_OUTPUT,
            })??;

        loop {
            if let Some(status) = child.try_wait().map_err(|_| BAD_OUTPUT)? {
                return Ok((status, output));
            }
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                return Err(TIMED_OUT);
            }
            thread::sleep(remaining.min(Duration::from_millis(10)));
        }
    })();
    if result.is_err() {
        let _ = child.kill();
        let _ = child.wait();
    }
    result.map_err(str::to_owned)
}

fn report(
    name: &str,
    size: usize,
    mut fields: Map<String, Value>,
    success: bool,
) -> Result<Value, String> {
    let source = fields.remove("SourceFile");
    let temporary_name = source
        .as_ref()
        .and_then(Value::as_str)
        .and_then(|path| path.rsplit(['/', '\\']).next())
        .filter(|part| !part.is_empty());
    let mut file = json!({ "name": name, "size_bytes": size });
    let mut tags = Map::new();
    let mut warnings = Vec::new();
    let mut unsupported = false;
    for (key, value) in fields {
        let Some((group, tag)) = key.rsplit_once(':') else {
            continue;
        };
        let family = group.split(':').next().unwrap_or(group);
        match family {
            "System" | "MacOS" | "Linux" | "Windows" | "ZoneIdentifier" => continue,
            "ExifTool" => {
                let message = value.as_str().unwrap_or_default();
                match (tag, message) {
                    (
                        "Error" | "Warning",
                        "Unknown file type" | "Unsupported file type" | "Unsupported RAW file type",
                    ) => {
                        unsupported = true;
                    }
                    ("Error", _) => return Err(INVALID_FILE.into()),
                    ("Warning", _) if is_structural_warning(message) => {
                        return Err(INVALID_FILE.into());
                    }
                    ("Warning", message) if !message.is_empty() => {
                        // A diagnostic can mention a filesystem path, so use a neutral message for those.
                        let message = if message.contains(['/', '\\'])
                            || temporary_name.is_some_and(|name| message.contains(name))
                        {
                            "ExifTool reported a metadata warning."
                        } else {
                            message
                        };
                        warnings.push(message.to_owned());
                    }
                    _ => {}
                }
                continue;
            }
            _ => {}
        }

        // Family 4 grouping supplied by ExifTool gives every repeated tag a
        // distinct key (e.g. Track2:Copy1), so grouping does not drop copies.
        if let Value::Object(entries) = tags.entry(group.to_owned()).or_insert_with(|| json!({})) {
            entries.insert(tag.to_owned(), value);
        }
    }

    if unsupported {
        return Ok(json!({ "file": file, "summary": {}, "tags": {}, "warnings": [UNSUPPORTED] }));
    }
    if !success {
        return Err(BAD_OUTPUT.into());
    }

    for (key, tag) in [("file_type", "FileType"), ("mime_type", "MIMEType")] {
        if let Some(value) = group_tag(&tags, "File", tag) {
            file[key] = value.clone();
        }
    }
    let summary = summary(&tags);
    warnings.sort();
    warnings.dedup();
    Ok(json!({ "file": file, "summary": summary, "tags": tags, "warnings": warnings }))
}

fn is_structural_warning(message: &str) -> bool {
    let message = message.to_ascii_lowercase();
    matches!(message.as_str(), "file format error" | "jpeg format error")
        || message.starts_with("truncated atom")
        || message.starts_with("invalid atom")
        || message.starts_with("invalid xref")
        || matches!(
            message.as_str(),
            "error seeking in file"
                | "error reading file"
                | "error reading xref table"
                | "error reading trailer"
                | "error reading main dictionary"
        )
        || message.starts_with("no pdf trailer")
        || (message.starts_with("truncated '") && message.contains("' data (missing "))
        || ((message.starts_with("truncated ") || message.starts_with("corrupted "))
            && message.ends_with(" image"))
        || (message.starts_with("invalid ") && message.ends_with(" chunk size"))
}

fn group_tag<'a>(tags: &'a Map<String, Value>, family: &str, tag: &str) -> Option<&'a Value> {
    tags.get(family)
        .and_then(|value| value.get(tag))
        .or_else(|| {
            tags.iter().find_map(|(group, value)| {
                group
                    .split_once(':')
                    .filter(|(base, _)| *base == family)
                    .and_then(|_| value.get(tag))
            })
        })
}

fn track_tag<'a>(tags: &'a Map<String, Value>, tag: &str) -> Option<&'a Value> {
    tags.iter()
        .filter_map(|(group, value)| {
            let base = group.split(':').next()?;
            let index = base.strip_prefix("Track")?.parse::<u32>().ok()?;
            Some((index, value.get(tag)?))
        })
        .min_by_key(|(index, _)| *index)
        .map(|(_, value)| value)
}

fn summary(tags: &Map<String, Value>) -> Map<String, Value> {
    let common: &[(&str, &[(&str, &str)])] = &[
        (
            "width",
            &[
                ("File", "ImageWidth"),
                ("PNG", "ImageWidth"),
                ("GIF", "ImageWidth"),
                ("RIFF", "ImageWidth"),
                ("Matroska", "ImageWidth"),
                ("IFD0", "ImageWidth"),
                ("QuickTime", "ImageWidth"),
                ("ExifIFD", "ExifImageWidth"),
            ],
        ),
        (
            "height",
            &[
                ("File", "ImageHeight"),
                ("PNG", "ImageHeight"),
                ("GIF", "ImageHeight"),
                ("RIFF", "ImageHeight"),
                ("Matroska", "ImageHeight"),
                ("IFD0", "ImageHeight"),
                ("QuickTime", "ImageHeight"),
                ("ExifIFD", "ExifImageHeight"),
            ],
        ),
        (
            "duration",
            &[
                ("QuickTime", "Duration"),
                ("Matroska", "Duration"),
                ("RIFF", "Duration"),
                ("Composite", "Duration"),
            ],
        ),
        (
            "make",
            &[
                ("IFD0", "Make"),
                ("XMP-tiff", "Make"),
                ("Keys", "Make"),
                ("UserData", "Make"),
            ],
        ),
        (
            "model",
            &[
                ("IFD0", "Model"),
                ("XMP-tiff", "Model"),
                ("Keys", "Model"),
                ("UserData", "Model"),
            ],
        ),
        (
            "lens_model",
            &[
                ("ExifIFD", "LensModel"),
                ("XMP-exifEX", "LensModel"),
                ("XMP-aux", "Lens"),
                ("Keys", "LensModel"),
                ("Composite", "LensID"),
            ],
        ),
        (
            "orientation",
            &[("IFD0", "Orientation"), ("XMP-tiff", "Orientation")],
        ),
        (
            "date_time_original",
            &[
                ("ExifIFD", "DateTimeOriginal"),
                ("XMP-exif", "DateTimeOriginal"),
            ],
        ),
        (
            "create_date",
            &[
                ("PDF", "CreateDate"),
                ("ExifIFD", "CreateDate"),
                ("QuickTime", "CreateDate"),
                ("XMP-xmp", "CreateDate"),
            ],
        ),
        (
            "latitude",
            &[("Composite", "GPSLatitude"), ("XMP-exif", "GPSLatitude")],
        ),
        (
            "longitude",
            &[("Composite", "GPSLongitude"), ("XMP-exif", "GPSLongitude")],
        ),
        (
            "altitude",
            &[("Composite", "GPSAltitude"), ("XMP-exif", "GPSAltitude")],
        ),
        ("page_count", &[("PDF", "PageCount")]),
        (
            "title",
            &[
                ("PDF", "Title"),
                ("XMP-dc", "Title"),
                ("Keys", "Title"),
                ("ItemList", "Title"),
                ("UserData", "Title"),
            ],
        ),
        (
            "author",
            &[
                ("PDF", "Author"),
                ("XMP-dc", "Creator"),
                ("IFD0", "Artist"),
                ("Keys", "Artist"),
                ("ItemList", "Artist"),
                ("UserData", "Artist"),
            ],
        ),
        (
            "creator_tool",
            &[
                ("PDF", "Creator"),
                ("XMP-xmp", "CreatorTool"),
                ("IFD0", "Software"),
                ("Keys", "Software"),
                ("UserData", "Software"),
            ],
        ),
        (
            "frame_rate",
            &[
                ("QuickTime", "VideoFrameRate"),
                ("Matroska", "VideoFrameRate"),
                ("RIFF", "VideoFrameRate"),
            ],
        ),
        (
            "video_codec",
            &[("Matroska", "VideoCodecID"), ("RIFF", "VideoCodec")],
        ),
        (
            "audio_codec",
            &[("Matroska", "AudioCodecID"), ("RIFF", "AudioCodec")],
        ),
    ];
    let mut summary = Map::new();
    for (key, candidates) in common {
        if let Some(value) = candidates.iter().find_map(|(group, tag)| {
            let value = group_tag(tags, group, tag)?;
            // With numeric conversion, a composite LensID may be an
            // unidentified manufacturer code instead of a lens model.
            if *key == "lens_model" && !value.is_string() {
                return None;
            }
            Some(value)
        }) {
            summary.insert((*key).into(), value.clone());
        }
    }
    for (key, candidates) in [
        ("width", &["ImageWidth", "SourceImageWidth"][..]),
        ("height", &["ImageHeight", "SourceImageHeight"][..]),
        ("duration", &["TrackDuration", "MediaDuration"][..]),
        ("frame_rate", &["VideoFrameRate"][..]),
        ("video_codec", &["CompressorID", "CompressorName"][..]),
        ("audio_codec", &["AudioFormat"][..]),
    ] {
        if !summary.contains_key(key)
            && let Some(value) = candidates.iter().find_map(|tag| track_tag(tags, tag))
        {
            summary.insert(key.into(), value.clone());
        }
    }
    if group_tag(tags, "File", "MIMEType").and_then(Value::as_str) == Some("application/pdf") {
        // EXIF tags in embedded images do not describe the PDF itself.
        summary.retain(|key, _| {
            matches!(
                key.as_str(),
                "page_count" | "title" | "author" | "creator_tool" | "create_date"
            )
        });
    }
    summary
}

#[cfg(test)]
mod tests;
