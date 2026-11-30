use super::*;

fn file(name: &str, bytes: Vec<u8>) -> FileValue {
    FileValue {
        name: name.into(),
        content: upeg_core::FileContent::Bytes(bytes),
        mime: None,
    }
}

#[test]
fn report_preserves_group_instances_and_discards_filesystem_tags() {
    let fields = json!({
        "SourceFile": "temporary/input.mp4",
        "System:FileName": "input.mp4",
        "System:Directory": "temporary",
        "System:Copy1:FileModifyDate": "2025:02:01",
        "ExifTool:ExifToolVersion": 13.64,
        "File:FileType": "MP4",
        "File:MIMEType": "video/mp4",
        "QuickTime:Duration": 4.125,
        "Track10:ImageWidth": 1280,
        "Track2:ImageWidth": 640,
        "Track2:Copy1:ImageWidth": 320,
        "Track2:CompressorID": "avc1",
        "Track2:Copy1:VideoFrameRate": 29.97,
        "Track3:Copy2:AudioFormat": "mp4a",
        "XMP-dc:Subject": ["one", "two"],
        "ExifTool:Copy1:Warning": "Microsoft Xtra format error",
        "ExifTool:Copy2:Warning": "Metadata warning for input.mp4",
    });
    let result = report("clip.mp4", 500, fields.as_object().unwrap().clone(), true).unwrap();
    assert_eq!(
        result["file"],
        json!({
            "name": "clip.mp4", "size_bytes": 500, "file_type": "MP4", "mime_type": "video/mp4"
        })
    );
    assert_eq!(
        result["summary"],
        json!({
            "duration": 4.125, "width": 640, "video_codec": "avc1", "audio_codec": "mp4a",
            "frame_rate": 29.97
        })
    );
    assert_eq!(result["tags"]["Track10"]["ImageWidth"], 1280);
    assert_eq!(result["tags"]["Track2:Copy1"]["ImageWidth"], 320);
    assert_eq!(result["tags"]["XMP-dc"]["Subject"], json!(["one", "two"]));
    assert_eq!(
        result["warnings"],
        json!([
            "ExifTool reported a metadata warning.",
            "Microsoft Xtra format error"
        ])
    );
    let result = result.to_string();
    for value in [
        "SourceFile",
        "System",
        "ExifToolVersion",
        "temporary",
        "input.mp4",
    ] {
        assert!(!result.contains(value), "{value}");
    }
}

#[test]
fn report_finds_lens_and_orientation_in_exif_and_xmp() {
    let fields = json!({
        "File:MIMEType": "image/jpeg",
        "ExifIFD:Copy1:LensModel": "Example 28 mm",
        "XMP-aux:Lens": "Fallback",
        "XMP-tiff:Orientation": 6,
    });
    let metadata = report("photo.jpg", 500, fields.as_object().unwrap().clone(), true).unwrap();
    assert_eq!(metadata["summary"]["lens_model"], "Example 28 mm");
    assert_eq!(metadata["summary"]["orientation"], 6);
}

#[test]
fn reports_basic_details_for_unknown_files_and_errors_for_corruption() {
    let mut fields = Map::new();
    fields.insert("ExifTool:Error".into(), "Unknown file type".into());
    assert_eq!(
        report("unknown.bin", 123, fields.clone(), false).unwrap(),
        json!({"file":{"name":"unknown.bin","size_bytes":123},"summary":{},"tags":{},"warnings":[UNSUPPORTED]})
    );
    fields.insert("ExifTool:Error".into(), "File format error".into());
    assert_eq!(
        report("corrupt.jpg", 123, fields, false).unwrap_err(),
        INVALID_FILE
    );

    let fields = Map::from_iter([("ExifTool:Warning".into(), "JPEG format error".into())]);
    assert_eq!(
        report("corrupt.jpg", 123, fields, true).unwrap_err(),
        INVALID_FILE
    );
}

#[test]
fn empty_and_oversize_files_fail_before_exiftool_lookup() {
    assert_eq!(
        inspect(&file("empty.pdf", Vec::new())).unwrap_err(),
        "The input file is empty."
    );
    assert_eq!(
        inspect(&file("large.mov", vec![0; MAX_INPUT_BYTES + 1])).unwrap_err(),
        "The input file exceeds the 50 MiB limit."
    );
}

#[test]
fn relative_and_missing_launcher_are_rejected() {
    assert_eq!(resolve_launcher(Path::new(".")).unwrap_err(), UNAVAILABLE);
    let empty = tempfile::tempdir().unwrap();
    assert_eq!(resolve_launcher(empty.path()).unwrap_err(), UNAVAILABLE);
}

#[cfg(unix)]
#[test]
fn rejects_unbounded_output_and_child_timeout() {
    let mut oversized = Command::new("/bin/sh");
    oversized.args(["-c", "exec /usr/bin/head -c 5000000 /dev/zero"]);
    assert_eq!(
        read_bounded(&mut oversized, Duration::from_secs(5)).unwrap_err(),
        "ExifTool metadata exceeds the output size limit."
    );

    let mut stalled = Command::new("/bin/sh");
    stalled.args(["-c", "exec /bin/sleep 30"]);
    assert_eq!(
        read_bounded(&mut stalled, Duration::from_millis(25)).unwrap_err(),
        "ExifTool timed out while reading metadata."
    );
}

// Manual integration check against fixtures shipped with the official ExifTool source.
#[test]
#[ignore = "requires UPEG_EXIFTOOL_DIR and UPEG_EXIFTOOL_TEST_FIXTURES from ExifTool 13.64"]
fn real_exiftool_reads_image_pdf_video_and_unknown_file() {
    let fixtures: PathBuf = std::env::var_os("UPEG_EXIFTOOL_TEST_FIXTURES")
        .unwrap()
        .into();
    let image = file("GPS.jpg", std::fs::read(fixtures.join("GPS.jpg")).unwrap());
    let metadata = inspect(&image).unwrap();
    assert_eq!(metadata["file"]["mime_type"], "image/jpeg");
    assert_eq!(metadata["summary"]["width"], 120);
    assert!(metadata["summary"]["latitude"].is_number());
    assert!(metadata["summary"]["longitude"].as_f64().unwrap() < 0.0);
    assert_eq!(metadata["summary"]["orientation"], 1);
    assert!(metadata["tags"]["IPTC"].is_object());
    assert!(metadata["tags"]["ExifIFD"].is_object());

    let pdf = file("PDF.pdf", std::fs::read(fixtures.join("PDF.pdf")).unwrap());
    let metadata = inspect(&pdf).unwrap();
    assert_eq!(metadata["file"]["mime_type"], "application/pdf");
    assert_eq!(metadata["summary"]["page_count"], 1);
    assert_eq!(metadata["summary"]["creator_tool"], "Adobe Photoshop 7.0");
    assert!(metadata["summary"].get("orientation").is_none());

    let heic = file(
        "QuickTime.heic",
        std::fs::read(fixtures.join("QuickTime.heic")).unwrap(),
    );
    let metadata = inspect(&heic).unwrap();
    assert_eq!(metadata["file"]["mime_type"], "image/heif");
    assert_eq!(metadata["summary"]["width"], 1596);
    assert_eq!(metadata["summary"]["height"], 1064);
    assert!(metadata["tags"]["QuickTime:Copy1"].is_object());

    let video = file(
        "QuickTime.mov",
        std::fs::read(fixtures.join("QuickTime.mov")).unwrap(),
    );
    let metadata = inspect(&video).unwrap();
    assert_eq!(metadata["file"]["mime_type"], "video/quicktime");
    assert_eq!(metadata["summary"]["width"], 320);
    assert_eq!(metadata["summary"]["height"], 240);
    assert!(metadata["summary"]["duration"].is_number());
    assert_eq!(metadata["summary"]["frame_rate"], 30);
    assert_eq!(metadata["summary"]["video_codec"], "jpeg");
    assert!(metadata["summary"]["audio_codec"].is_string());
    assert!(metadata["tags"]["Track1"].is_object());
    assert!(metadata["tags"]["Track2"].is_object());
    assert!(metadata["tags"]["Track2:Copy1"].is_object());

    let unknown = file(
        "../../--unknown.bin",
        vec![0xA3, 0xBB, 0x00, 0x42, 0xE3, 0x04, 0x22],
    );
    let metadata = inspect(&unknown).unwrap();
    assert_eq!(
        metadata["file"],
        json!({"name":"--unknown.bin","size_bytes":7})
    );
    assert_eq!(metadata["warnings"], json!([UNSUPPORTED]));
    for name in ["GPS.jpg", "PDF.pdf", "QuickTime.mov", "PNG.png"] {
        let mut bytes = std::fs::read(fixtures.join(name)).unwrap();
        bytes.truncate(32);
        assert_eq!(
            inspect(&file(name, bytes)).unwrap_err(),
            INVALID_FILE,
            "{name}"
        );
    }
}
