use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{self, Read, Seek as _, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, Weak};

use flate2::read::GzDecoder;
use serde::{Deserialize, Serialize};
use sha2::{Digest as _, Sha256};
use tempfile::NamedTempFile;
use upeg_toolkit_catalog::{NativeArtifact, sha256_hex};

use crate::{NativeError, open_url, source_identity_for};

const MAX_ARTIFACT_BYTES: u64 = 25 * 1024 * 1024;
const MAX_EXPANDED_BYTES: u64 = 64 * 1024 * 1024;

#[derive(Debug, PartialEq, Eq, Serialize, Deserialize)]
struct Receipt {
    app_version: String,
    abi_digest: String,
    toolkit_id: String,
    target: String,
    #[serde(default)]
    source_identity: String,
    artifact: NativeArtifact,
}

static PATH_LOCKS: Mutex<Option<HashMap<PathBuf, Weak<Mutex<()>>>>> = Mutex::new(None);

pub(super) fn path_lock(path: &Path) -> Result<Arc<Mutex<()>>, NativeError> {
    let mut locks = PATH_LOCKS.lock().map_err(lock_error)?;
    let locks = locks.get_or_insert_with(HashMap::new);
    if let Some(lock) = locks.get(path).and_then(Weak::upgrade) {
        return Ok(lock);
    }
    locks.retain(|_, lock| lock.strong_count() > 0);
    let lock = Arc::new(Mutex::new(()));
    locks.insert(path.to_path_buf(), Arc::downgrade(&lock));
    Ok(lock)
}

fn lock_error<T>(_: std::sync::PoisonError<T>) -> NativeError {
    NativeError::Process("installer lock poisoned".into())
}

fn open_local_artifact(
    id: &str,
    artifact: &NativeArtifact,
    source: &Path,
) -> Result<File, NativeError> {
    let filename = artifact
        .url
        .rsplit('/')
        .next()
        .filter(|name| !name.is_empty() && *name != "." && *name != ".." && !name.contains('\\'))
        .ok_or_else(|| NativeError::Download("artifact URL has invalid filename".into()))?;
    let flat = source.join(filename);
    let path = if flat.exists() {
        flat
    } else {
        source
            .join(id)
            .join(env!("CARGO_PKG_VERSION"))
            .join(filename)
    };
    let metadata = fs::metadata(&path)
        .map_err(|error| NativeError::Download(format!("{}: {error}", path.display())))?;
    if !metadata.is_file() || metadata.len() != artifact.size {
        return Err(NativeError::Integrity);
    }
    File::open(&path).map_err(|error| NativeError::Download(format!("{}: {error}", path.display())))
}

pub(super) fn atomic_write(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let parent = path.parent().ok_or(io::ErrorKind::InvalidInput)?;
    fs::create_dir_all(parent)?;
    let mut temp = NamedTempFile::new_in(parent)?;
    temp.write_all(bytes)?;
    persist(temp, path)
}

fn persist(temp: NamedTempFile, path: &Path) -> io::Result<()> {
    temp.as_file().sync_all()?;
    temp.persist(path).map_err(|error| error.error)?;
    Ok(())
}

pub(super) fn artifact_dir(
    root: &Path,
    abi: &str,
    source_identity: &str,
    id: &str,
    artifact: &NativeArtifact,
) -> PathBuf {
    root.join(artifact_scope(abi, source_identity))
        .join(id)
        .join(&artifact.sha256)
}

fn artifact_scope(abi: &str, source_identity: &str) -> String {
    sha256_hex(format!("{abi}\0{source_identity}").as_bytes())
}

fn artifact_filename(id: &str) -> String {
    let extension = if cfg!(windows) { ".exe" } else { "" };
    format!("upeg-toolkit-{id}{extension}")
}

fn artifact_limits(artifact: &NativeArtifact) -> Result<(), NativeError> {
    let valid_digest =
        |value: &str| value.len() == 64 && value.bytes().all(|b| b.is_ascii_hexdigit());
    if artifact.size > MAX_ARTIFACT_BYTES
        || artifact.expanded_size > MAX_EXPANDED_BYTES
        || artifact.encoding != "gzip"
        || !valid_digest(&artifact.sha256)
        || !valid_digest(&artifact.expanded_sha256)
    {
        return Err(NativeError::Integrity);
    }
    Ok(())
}

/// Hash exactly the declared bytes and probe for trailing data so even a growing
/// file, chunked response, or gzip expansion cannot overrun its budget.
fn copy_verified(
    mut source: impl Read,
    mut dest: impl Write,
    size: u64,
    digest: &str,
) -> Result<(), NativeError> {
    let mut hasher = Sha256::new();
    let mut buffer = [0_u8; 16 * 1024];
    let mut bounded = source.by_ref().take(size);
    loop {
        let count = match bounded.read(&mut buffer) {
            Ok(0) => break,
            Ok(count) => count,
            Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
            Err(error) => return Err(NativeError::Download(error.to_string())),
        };
        let bytes = &buffer[..count];
        hasher.update(bytes);
        dest.write_all(bytes).map_err(process_error)?;
    }
    if bounded.limit() != 0 || format!("{:x}", hasher.finalize()) != digest {
        return Err(NativeError::Integrity);
    }
    loop {
        match source.read(&mut buffer[..1]) {
            Ok(0) => return Ok(()),
            Ok(_) => return Err(NativeError::Integrity),
            Err(error) if error.kind() == io::ErrorKind::Interrupted => {}
            Err(error) => return Err(NativeError::Download(error.to_string())),
        }
    }
}

pub(super) fn verified_file(path: &Path, artifact: &NativeArtifact) -> bool {
    if artifact_limits(artifact).is_err() {
        return false;
    }
    let Ok(metadata) = fs::metadata(path) else {
        return false;
    };
    if !metadata.is_file() || metadata.len() != artifact.expanded_size {
        return false;
    }
    File::open(path).is_ok_and(|file| {
        copy_verified(
            file,
            io::sink(),
            artifact.expanded_size,
            &artifact.expanded_sha256,
        )
        .is_ok()
    })
}

fn process_error(error: io::Error) -> NativeError {
    NativeError::Process(error.to_string())
}

#[cfg(unix)]
fn ensure_executable(path: &Path) -> Result<(), NativeError> {
    use std::os::unix::fs::PermissionsExt as _;
    let mode = fs::metadata(path)
        .map_err(process_error)?
        .permissions()
        .mode();
    if mode & 0o7777 != 0o700 {
        fs::set_permissions(path, fs::Permissions::from_mode(0o700)).map_err(process_error)?;
    }
    Ok(())
}

fn read_receipt(path: &Path) -> Option<Receipt> {
    serde_json::from_slice(&fs::read(path).ok()?).ok()
}

fn write_receipt(
    dir: &Path,
    abi: &str,
    source_identity: &str,
    id: &str,
    artifact: &NativeArtifact,
) -> Result<(), NativeError> {
    let receipt = Receipt {
        app_version: env!("CARGO_PKG_VERSION").to_owned(),
        abi_digest: abi.to_owned(),
        toolkit_id: id.to_owned(),
        target: env!("UPEG_NATIVE_TARGET").to_owned(),
        source_identity: source_identity.to_owned(),
        artifact: artifact.clone(),
    };
    let path = dir.join("receipt.json");
    if read_receipt(&path).as_ref() == Some(&receipt) {
        return Ok(());
    }
    let bytes =
        serde_json::to_vec(&receipt).map_err(|error| NativeError::Process(error.to_string()))?;
    atomic_write(&path, &bytes).map_err(process_error)
}

pub(super) fn install_from_source(
    root: &Path,
    abi: &str,
    id: &str,
    artifact: &NativeArtifact,
    source: Option<&Path>,
) -> Result<PathBuf, NativeError> {
    artifact_limits(artifact)?;
    let source_identity = source_identity_for(source);
    let dir = artifact_dir(root, abi, &source_identity, id, artifact);
    let lock = path_lock(&dir)?;
    let _guard = lock.lock().map_err(lock_error)?;
    let path = dir.join(artifact_filename(id));
    if verified_file(&path, artifact) {
        #[cfg(unix)]
        ensure_executable(&path)?;
    } else {
        install_verified(&path, &dir, id, artifact, source)?;
    }
    write_receipt(&dir, abi, &source_identity, id, artifact)?;
    Ok(path)
}

fn install_verified(
    path: &Path,
    dir: &Path,
    id: &str,
    artifact: &NativeArtifact,
    source: Option<&Path>,
) -> Result<(), NativeError> {
    fs::create_dir_all(dir).map_err(process_error)?;
    let mut compressed = tempfile::tempfile_in(dir).map_err(process_error)?;
    match source {
        Some(source) => copy_verified(
            open_local_artifact(id, artifact, source)?,
            &mut compressed,
            artifact.size,
            &artifact.sha256,
        )?,
        None => copy_verified(
            open_url(&artifact.url)?.into_body().into_reader(),
            &mut compressed,
            artifact.size,
            &artifact.sha256,
        )?,
    }
    compressed.rewind().map_err(process_error)?;
    let mut expanded = NamedTempFile::new_in(dir).map_err(process_error)?;
    copy_verified(
        GzDecoder::new(compressed),
        expanded.as_file_mut(),
        artifact.expanded_size,
        &artifact.expanded_sha256,
    )?;
    #[cfg(unix)]
    ensure_executable(expanded.path())?;
    persist(expanded, path).map_err(process_error)
}

pub(super) fn last_compatible_from_source(
    root: &Path,
    abi: &str,
    id: &str,
    source: Option<&Path>,
) -> Option<PathBuf> {
    let source_identity = source_identity_for(source);
    let entries = fs::read_dir(root.join(artifact_scope(abi, &source_identity)).join(id)).ok()?;
    for entry in entries.flatten() {
        let dir = entry.path();
        let lock = path_lock(&dir).ok()?;
        let _guard = lock.lock().ok()?;
        let Some(receipt) = read_receipt(&dir.join("receipt.json")) else {
            continue;
        };
        if receipt.app_version != env!("CARGO_PKG_VERSION")
            || receipt.abi_digest != abi
            || receipt.toolkit_id != id
            || receipt.target != env!("UPEG_NATIVE_TARGET")
            || receipt.source_identity != source_identity
            || entry.file_name().to_str() != Some(receipt.artifact.sha256.as_str())
        {
            continue;
        }
        let path = dir.join(artifact_filename(id));
        if verified_file(&path, &receipt.artifact) {
            #[cfg(unix)]
            ensure_executable(&path).ok()?;
            return Some(path);
        }
    }
    None
}
