//! Verified public release assets shared by the two companion installers.

use std::ffi::OsStr;
use std::fs::File;
use std::io::{self, Read};
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use serde::Deserialize;
use sha2::{Digest as _, Sha256};

const REPOSITORY: &str = "https://github.com/5pecia1/UPeg";
const SCHEMA: &str = "upeg-release-manifest/v2";
const MANIFEST_LIMIT: u64 = 256 * 1024;
const CHECKSUM_LIMIT: u64 = 4 * 1024;
const ASSET_LIMIT: u64 = 1024 * 1024 * 1024;

#[cfg(unix)]
#[derive(Debug)]
pub(crate) struct InstallDirectory {
    file: File,
    physical: std::path::PathBuf,
}

#[cfg(unix)]
impl InstallDirectory {
    pub(crate) fn path(&self) -> &Path {
        &self.physical
    }

    pub(crate) fn recheck(&self, path: &Path) -> io::Result<()> {
        use std::os::unix::fs::MetadataExt as _;

        let physical = path.canonicalize()?;
        let current = physical.symlink_metadata()?;
        let held = self.file.metadata()?;
        if physical != self.physical
            || !current.is_dir()
            || (current.dev(), current.ino()) != (held.dev(), held.ino())
        {
            return Err(io::Error::other("the install directory changed"));
        }
        Ok(())
    }
}

/// Lock the directory used to stage and publish a companion installation.
/// The open descriptor keeps the lock until this attempt returns or exits.
#[cfg(unix)]
pub(crate) fn lock_install_directory(path: &Path) -> io::Result<InstallDirectory> {
    use rustix::fs::{Mode, OFlags, open};
    use std::fs::TryLockError;
    use std::os::unix::fs::MetadataExt as _;

    std::fs::create_dir_all(path)?;
    let physical = path.canonicalize()?;
    let directory = File::from(open(
        &physical,
        OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC,
        Mode::empty(),
    )?);
    if directory.metadata()?.uid() != rustix::process::getuid().as_raw() {
        return Err(io::Error::new(
            io::ErrorKind::PermissionDenied,
            "the install directory belongs to another user",
        ));
    }
    directory.try_lock().map_err(|error| match error {
        TryLockError::WouldBlock => io::Error::new(
            io::ErrorKind::WouldBlock,
            "another companion installation is in progress; retry once it finishes",
        ),
        TryLockError::Error(error) => error,
    })?;
    let locked = InstallDirectory {
        file: directory,
        physical,
    };
    locked.recheck(path)?;
    Ok(locked)
}

#[derive(Clone, Debug, Deserialize, PartialEq, Eq)]
pub(crate) struct ReleaseAsset {
    #[serde(skip)]
    pub version: String,
    pub name: String,
    pub bytes: u64,
    pub sha256: String,
}

#[derive(Deserialize)]
struct Manifest {
    schema: String,
    tag: String,
    version: String,
    profile: String,
    build_commit: String,
    files: Vec<ReleaseAsset>,
}

pub(crate) fn resolve_asset(version: &str, name: &str) -> Result<ReleaseAsset, String> {
    resolve_asset_cancellable(version, name, &AtomicBool::new(false))
}

pub(crate) fn resolve_asset_cancellable(
    version: &str,
    name: &str,
    cancelled: &AtomicBool,
) -> Result<ReleaseAsset, String> {
    if !stable_version(version) || !is_companion_name(version, name) {
        return Err("the running version has no supported public companion asset".into());
    }
    let file = tempfile::NamedTempFile::new().map_err(io_error)?;
    fetch(
        version,
        "release-manifest.json",
        file.path(),
        MANIFEST_LIMIT,
        cancelled,
    )?;
    let body = std::fs::read(file.path()).map_err(io_error)?;
    select_asset(&body, version, name)
}

pub(crate) fn download_asset_cancellable(
    asset: &ReleaseAsset,
    path: &Path,
    cancelled: &AtomicBool,
) -> Result<(), String> {
    if !stable_version(&asset.version)
        || !is_companion_name(&asset.version, &asset.name)
        || !valid_digest(&asset.sha256, 64)
        || !(1..=ASSET_LIMIT).contains(&asset.bytes)
    {
        return Err("invalid release asset".into());
    }
    verify_asset_checksum(asset, cancelled)?;
    fetch(&asset.version, &asset.name, path, asset.bytes, cancelled)?;
    if std::fs::metadata(path).map_err(io_error)?.len() != asset.bytes
        || sha256(path)? != asset.sha256
    {
        return Err("the downloaded package does not match its published size and SHA-256".into());
    }
    check_cancelled(cancelled)
}

pub(crate) fn verify_asset_checksum(
    asset: &ReleaseAsset,
    cancelled: &AtomicBool,
) -> Result<(), String> {
    let checksum = tempfile::NamedTempFile::new().map_err(io_error)?;
    fetch(
        &asset.version,
        &format!("{}.sha256", asset.name),
        checksum.path(),
        CHECKSUM_LIMIT,
        cancelled,
    )?;
    let text = std::fs::read_to_string(checksum.path()).map_err(io_error)?;
    if !valid_checksum(&text, asset) {
        return Err("the published checksum disagrees with the release manifest".into());
    }
    Ok(())
}
fn select_asset(body: &[u8], version: &str, name: &str) -> Result<ReleaseAsset, String> {
    let manifest: Manifest = serde_json::from_slice(body)
        .map_err(|error| format!("invalid release manifest: {error}"))?;
    if manifest.schema != SCHEMA
        || manifest.version != version
        || manifest.tag != format!("v{version}")
        || !valid_digest(&manifest.build_commit, 40)
        || !matches!(
            manifest.profile.as_str(),
            "public" | "full" | "linux" | "linux-macos"
        )
        || (manifest.profile == "linux" && is_macos(name))
    {
        return Err("the release manifest does not describe the requested public release".into());
    }
    let mut names = std::collections::HashSet::new();
    for asset in &manifest.files {
        if !safe_filename(&asset.name)
            || !valid_digest(&asset.sha256, 64)
            || !(1..=ASSET_LIMIT).contains(&asset.bytes)
            || !names.insert(asset.name.as_str())
        {
            return Err("the release manifest contains an invalid or duplicate asset".into());
        }
    }
    if !names.contains(format!("{name}.sha256").as_str()) {
        return Err(format!("v{version} does not publish a checksum for {name}"));
    }
    let mut asset = manifest
        .files
        .into_iter()
        .find(|asset| asset.name == name)
        .ok_or_else(|| format!("v{version} does not publish {name}"))?;
    version.clone_into(&mut asset.version);
    Ok(asset)
}

fn safe_filename(name: &str) -> bool {
    !name.is_empty()
        && name != "."
        && name != ".."
        && name
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || b".-+_".contains(&byte))
}

pub(crate) fn stable_version(version: &str) -> bool {
    version.split('.').count() == 3
        && version.split('.').all(|part| {
            !part.is_empty()
                && (part.len() == 1 || !part.starts_with('0'))
                && part.bytes().all(|byte| byte.is_ascii_digit())
                && part.parse::<u64>().is_ok()
        })
}

fn is_companion_name(version: &str, name: &str) -> bool {
    [
        ".dmg",
        "-x86_64.AppImage",
        "-aarch64-apple-darwin.tar.gz",
        "-x86_64-unknown-linux-gnu.tar.gz",
    ]
    .iter()
    .any(|suffix| name == format!("upeg-v{version}{suffix}"))
}

fn is_macos(name: &str) -> bool {
    Path::new(name).extension() == Some(OsStr::new("dmg")) || name.ends_with("-apple-darwin.tar.gz")
}

pub(crate) fn valid_digest(digest: &str, length: usize) -> bool {
    digest.len() == length
        && digest
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

fn valid_checksum(text: &str, asset: &ReleaseAsset) -> bool {
    let line = text.strip_suffix('\n').unwrap_or(text);
    ["  ", " *"]
        .iter()
        .any(|separator| line == format!("{}{separator}{}", asset.sha256, asset.name))
}

pub(crate) fn sha256(path: &Path) -> Result<String, String> {
    sha256_reader(File::open(path).map_err(io_error)?)
}

pub(crate) fn sha256_reader(mut file: impl Read) -> Result<String, String> {
    let mut digest = Sha256::new();
    let mut bytes = vec![0; 128 * 1024];
    loop {
        let count = file.read(&mut bytes).map_err(io_error)?;
        if count == 0 {
            break;
        }
        digest.update(&bytes[..count]);
    }
    Ok(format!("{:x}", digest.finalize()))
}

fn fetch(
    version: &str,
    name: &str,
    output: &Path,
    limit: u64,
    cancelled: &AtomicBool,
) -> Result<(), String> {
    let mut url = format!("{REPOSITORY}/releases/download/v{version}/{name}");
    for _ in 0..3 {
        check_cancelled(cancelled)?;
        let response = tempfile::NamedTempFile::new().map_err(io_error)?;
        let stdout = response.reopen().map_err(io_error)?;
        let stderr = tempfile::NamedTempFile::new().map_err(io_error)?;
        let mut process = system_command("curl")
            .args([
                "--disable",
                "--silent",
                "--show-error",
                "--proto",
                "=https",
                "--connect-timeout",
                "15",
                "--max-time",
                "300",
                "--max-filesize",
            ])
            .arg(limit.to_string())
            .args(["--write-out", "%{http_code}\n%{redirect_url}\n", "--output"])
            .arg(output)
            .arg(&url)
            .stdin(Stdio::null())
            .stdout(stdout)
            .stderr(stderr.reopen().map_err(io_error)?)
            .spawn()
            .map_err(io_error)?;
        let status = loop {
            if cancelled.load(Ordering::Acquire) {
                let _ = process.kill();
                let _ = process.wait();
                return Err("installation cancelled".into());
            }
            if let Some(status) = process.try_wait().map_err(io_error)? {
                break status;
            }
            std::thread::sleep(Duration::from_millis(40));
        };
        if !status.success() {
            let reason = std::fs::read_to_string(stderr.path()).unwrap_or_default();
            return Err(format!("could not download {name}: {}", reason.trim()));
        }
        let result = std::fs::read_to_string(response.path()).map_err(io_error)?;
        let mut response = result.lines();
        match response.next() {
            Some("200") if std::fs::metadata(output).map_err(io_error)?.len() <= limit => {
                return Ok(());
            }
            Some("301" | "302" | "303" | "307" | "308") => {
                let redirect = response
                    .next()
                    .filter(|url| approved_redirect(url))
                    .ok_or_else(|| {
                        "the release redirected outside GitHub's asset host".to_owned()
                    })?;
                redirect.clone_into(&mut url);
            }
            Some(code) => {
                return Err(format!(
                    "could not download {name} for v{version} (HTTP {code})"
                ));
            }
            None => return Err(format!("no release response for {name}")),
        }
    }
    Err("too many release redirects".into())
}

fn approved_redirect(url: &str) -> bool {
    let Some(rest) = url.strip_prefix(
        "https://release-assets.githubusercontent.com/github-production-release-asset",
    ) else {
        return false;
    };
    let Some((route, query)) = rest.split_once('?') else {
        return false;
    };
    let Some((partition, _)) = route.split_once('/') else {
        return false;
    };
    (partition.is_empty()
        || partition.strip_prefix('-').is_some_and(|suffix| {
            !suffix.is_empty() && suffix.bytes().all(|byte| byte.is_ascii_hexdigit())
        }))
        && !url.contains(['\\', '#', '\r', '\n'])
        && query.split('&').any(|value| {
            value
                .strip_prefix("sig=")
                .is_some_and(|sig| !sig.is_empty())
        })
}

fn check_cancelled(cancelled: &AtomicBool) -> Result<(), String> {
    if cancelled.load(Ordering::Acquire) {
        return Err("installation cancelled".into());
    }
    Ok(())
}

fn io_error(error: io::Error) -> String {
    error.to_string()
}

pub(crate) fn official_macos_team() -> Option<&'static str> {
    option_env!("UPEG_COMPANION_MACOS_TEAM_ID").filter(|team| {
        team.len() == 10
            && team
                .bytes()
                .all(|byte| byte.is_ascii_uppercase() || byte.is_ascii_digit())
    })
}

/// Use operating-system tools, independently of the GUI's plugins and PATH.
pub(crate) fn system_command(program: &str) -> Command {
    let path = match program {
        "sh" => "/bin/sh",
        "spctl" => "/usr/sbin/spctl",
        "sysctl" => "/usr/sbin/sysctl",
        "rpm" => "/usr/bin/rpm",
        "dpkg-query" => "/usr/bin/dpkg-query",
        "codesign" => "/usr/bin/codesign",
        "curl" => "/usr/bin/curl",
        "ditto" => "/usr/bin/ditto",
        "hdiutil" => "/usr/bin/hdiutil",
        "ldconfig" => "/usr/sbin/ldconfig",
        "mdfind" => "/usr/bin/mdfind",
        "open" => "/usr/bin/open",
        "osascript" => "/usr/bin/osascript",
        "PlistBuddy" => "/usr/libexec/PlistBuddy",
        _ => "/dev/null",
    };
    let mut command = Command::new(path);
    command
        .env_clear()
        .env("PATH", "/usr/bin:/bin:/usr/sbin:/sbin")
        .env("LC_ALL", "C");
    for key in [
        "HOME",
        "TMPDIR",
        "USER",
        "LOGNAME",
        "DISPLAY",
        "WAYLAND_DISPLAY",
        "XAUTHORITY",
        "XDG_RUNTIME_DIR",
        "DBUS_SESSION_BUS_ADDRESS",
    ] {
        if let Some(value) = std::env::var_os(key).filter(|value| value != OsStr::new("")) {
            command.env(key, value);
        }
    }
    command
}

#[cfg(test)]
mod tests {
    use serde_json::{Value, json};

    use super::*;

    #[cfg(unix)]
    #[test]
    fn install_directory_lock_accepts_an_alias_and_contends_with_its_target() {
        let scratch = tempfile::tempdir().unwrap();
        let physical = scratch.path().join("physical");
        let alias = scratch.path().join("bin");
        std::fs::create_dir(&physical).unwrap();
        std::os::unix::fs::symlink(&physical, &alias).unwrap();

        let _lock = lock_install_directory(&alias).unwrap();
        assert_eq!(
            lock_install_directory(&physical).unwrap_err().kind(),
            io::ErrorKind::WouldBlock
        );
    }

    #[cfg(unix)]
    #[test]
    fn install_directory_lock_rejects_retargeting_and_replacement() {
        let scratch = tempfile::tempdir().unwrap();
        let physical = scratch.path().join("physical");
        let other = scratch.path().join("other");
        let alias = scratch.path().join("bin");
        std::fs::create_dir(&physical).unwrap();
        std::fs::create_dir(&other).unwrap();
        std::os::unix::fs::symlink(&physical, &alias).unwrap();

        let lock = lock_install_directory(&alias).unwrap();
        assert_eq!(lock.path(), physical.canonicalize().unwrap());
        lock.recheck(&alias).unwrap();

        std::fs::remove_file(&alias).unwrap();
        std::os::unix::fs::symlink(&other, &alias).unwrap();
        assert!(lock.recheck(&alias).is_err());

        std::fs::remove_file(&alias).unwrap();
        std::os::unix::fs::symlink(&physical, &alias).unwrap();
        std::fs::rename(&physical, scratch.path().join("moved")).unwrap();
        std::fs::create_dir(&physical).unwrap();
        assert!(lock.recheck(&alias).is_err());
    }

    const VERSION: &str = "0.7.18";
    const NAME: &str = "upeg-v0.7.18-x86_64.AppImage";

    fn manifest() -> Value {
        json!({
            "schema": SCHEMA,
            "tag": "v0.7.18",
            "version": VERSION,
            "profile": "public",
            "build_commit": "a".repeat(40),
            "files": [
                { "name": NAME, "bytes": 50, "sha256": "a".repeat(64) },
                { "name": format!("{NAME}.sha256"), "bytes": 99, "sha256": "b".repeat(64) }
            ],
        })
    }

    #[test]
    fn companion_requires_an_exact_release_asset_and_checksum() {
        let document = manifest();
        let body = serde_json::to_vec(&document).unwrap();
        let image = select_asset(&body, VERSION, NAME).unwrap();
        assert_eq!(
            (image.version.as_str(), image.name.as_str(), image.bytes),
            (VERSION, NAME, 50)
        );
        assert!(valid_checksum(
            &format!("{}  {NAME}\n", image.sha256),
            &image
        ));
        assert!(!valid_checksum(
            &format!("{}  other\n", image.sha256),
            &image
        ));
        assert!(select_asset(&body, "0.7.19", NAME).is_err());

        for (key, value) in [
            ("schema", json!("future")),
            ("tag", json!("v0.7.17")),
            ("profile", json!("unknown")),
            ("files", json!([document["files"][0], document["files"][0]])),
            ("files", json!([document["files"][0]])),
        ] {
            let mut invalid = document.clone();
            invalid[key] = value;
            let body = serde_json::to_vec(&invalid).unwrap();
            assert!(select_asset(&body, VERSION, NAME).is_err(), "{key}");
        }
    }

    #[test]
    fn remote_release_inputs_exclude_other_identity_and_suffixes() {
        assert!(stable_version(VERSION));
        for version in ["00.7.18", "0.7.18+1", "0.7.18-beta", "0.7/18", "0.7.18?x=1"] {
            assert!(!stable_version(version), "{version}");
        }
        assert!(!is_companion_name(
            VERSION,
            "upeg-v0.7.18-x86_64-apple-darwin.tar.gz"
        ));
        assert!(approved_redirect(
            "https://release-assets.githubusercontent.com/github-production-release-asset-2e65be/abc?sig=123"
        ));
        for redirect in [
            "https://release-assets.githubusercontent.com.evil.example/github-production-release-asset/abc?sig=1",
            "https://release-assets.githubusercontent.com@evil.example/github-production-release-asset/abc?sig=1",
            "https://release-assets.githubusercontent.com/github-production-release-asset.evil/abc?sig=1",
            "https://release-assets.githubusercontent.com/github-production-release-asset/abc?other=1",
            "https://release-assets.githubusercontent.com/github-production-release-asset/abc?sig=1#x",
        ] {
            assert!(!approved_redirect(redirect), "{redirect}");
        }
    }
}
