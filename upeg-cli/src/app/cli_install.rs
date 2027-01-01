//! An explicit Desktop-to-CLI install. Never replace an existing entry.
use std::path::Path;
use std::sync::{
    Mutex,
    atomic::{AtomicBool, Ordering},
};

use super::board_agent::launcher;
use super::companion_release::{
    ReleaseAsset, download_asset_cancellable, official_macos_team, resolve_asset, system_command,
};

const VERSION: &str = env!("CARGO_PKG_VERSION");

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum CliInstallPhase {
    #[default]
    Idle,
    Downloading,
    Installing,
    Verifying,
}

#[derive(Debug)]
pub struct CliStatus {
    pub candidates: Vec<String>,
    pub path: Option<String>,
    pub version: Option<String>,
    pub install_path: String,
    pub can_install: bool,
    pub reason: Option<CliStatusReason>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CliStatusReason {
    Unsupported,
    Occupied,
    SelectCandidate,
    InvalidCandidate,
}

/// Only stable, actionable categories cross the UI boundary. In particular,
/// never pass shell output, user file contents or redirect URLs to the UI.
#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum CliInstallError {
    #[error("could not find a compatible official CLI release")]
    Prepare,
    #[error("could not download and verify the CLI archive")]
    Download,
    #[error("installation cancelled")]
    Cancelled,
    #[error("could not install the CLI package")]
    Install,
    #[error("could not verify the installed CLI")]
    Verify,
    #[error("the installation changed; refresh the CLI status")]
    Changed,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CliInstallPlan {
    pub version: String,
    pub path: String,
    pub bytes: u32,
    pub sha256: String,
}

fn target() -> Option<&'static str> {
    if cfg!(all(
        target_os = "linux",
        target_env = "gnu",
        target_arch = "x86_64"
    )) {
        return Some("x86_64-unknown-linux-gnu");
    }
    if cfg!(target_os = "macos") && official_macos_team().is_some() {
        let supported = cfg!(target_arch = "aarch64")
            || system_command("sysctl")
                .args(["-n", "sysctl.proc_translated"])
                .output()
                .is_ok_and(|out| out.status.success() && out.stdout == b"1\n");
        return supported.then_some("aarch64-apple-darwin");
    }
    None
}

fn destination() -> Result<String, CliStatusReason> {
    let path = launcher::install_path().ok_or(CliStatusReason::Unsupported)?;
    if !matches!(path.symlink_metadata(),Err(e) if e.kind() == std::io::ErrorKind::NotFound) {
        return Err(CliStatusReason::Occupied);
    }
    path.into_os_string()
        .into_string()
        .map_err(|_| CliStatusReason::Unsupported)
}

pub fn status(selected: Option<&str>) -> CliStatus {
    let result = launcher::select(selected.map(Path::new));
    let install_path =
        launcher::install_path().map_or_else(String::new, |p| p.display().to_string());
    let (path, version) = result
        .verified
        .map(|(p, v)| (p.display().to_string(), v))
        .unzip();
    let has_candidates = !result.candidates.is_empty();
    let problem = if has_candidates {
        None
    } else {
        destination()
            .err()
            .or_else(|| target().is_none().then_some(CliStatusReason::Unsupported))
    };
    CliStatus {
        can_install: !has_candidates && problem.is_none(),
        candidates: result
            .candidates
            .into_iter()
            .map(|p| p.display().to_string())
            .collect(),
        reason: if path.is_some() {
            None
        } else if result.probe_failed {
            Some(CliStatusReason::InvalidCandidate)
        } else if has_candidates {
            Some(CliStatusReason::SelectCandidate)
        } else {
            problem
        },
        path,
        version,
        install_path,
    }
}

#[derive(Default)]
struct Installer {
    plan: Option<(CliInstallPlan, ReleaseAsset)>,
    phase: CliInstallPhase,
}

static INSTALLER: Mutex<Installer> = Mutex::new(Installer {
    plan: None,
    phase: CliInstallPhase::Idle,
});
static CANCELLED: AtomicBool = AtomicBool::new(false);

fn lock() -> std::sync::MutexGuard<'static, Installer> {
    INSTALLER
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

pub fn phase() -> CliInstallPhase {
    lock().phase
}

pub fn cancel() -> bool {
    let state = lock();
    state.phase == CliInstallPhase::Downloading && !CANCELLED.swap(true, Ordering::SeqCst)
}

fn available_destination() -> Result<String, CliInstallError> {
    let path = destination().map_err(|_| CliInstallError::Changed)?;
    if !launcher::discover(None).candidates.is_empty() {
        return Err(CliInstallError::Changed);
    }
    Ok(path)
}

pub fn prepare() -> Result<CliInstallPlan, CliInstallError> {
    let path = available_destination()?;
    let supported = target().ok_or(CliInstallError::Prepare)?;
    let asset = resolve_asset(VERSION, &format!("upeg-v{VERSION}-{supported}.tar.gz"))
        .map_err(|_| CliInstallError::Prepare)?;
    let plan = CliInstallPlan {
        version: asset.version.clone(),
        path,
        bytes: u32::try_from(asset.bytes).map_err(|_| CliInstallError::Prepare)?,
        sha256: asset.sha256.clone(),
    };
    let mut state = lock();
    if state.phase != CliInstallPhase::Idle {
        return Err(CliInstallError::Changed);
    }
    state.plan = Some((plan.clone(), asset));
    Ok(plan)
}

pub fn install(plan: CliInstallPlan) -> Result<CliStatus, CliInstallError> {
    let asset = {
        let mut state = lock();
        if state.phase != CliInstallPhase::Idle {
            return Err(CliInstallError::Changed);
        }
        let (_, asset) = state
            .plan
            .take()
            .filter(|(prepared, _)| prepared == &plan)
            .ok_or(CliInstallError::Changed)?;
        CANCELLED.store(false, Ordering::SeqCst);
        state.phase = CliInstallPhase::Downloading;
        asset
    };
    let result = install_approved(&plan, &asset);
    lock().phase = CliInstallPhase::Idle;
    result
}

fn install_approved(
    plan: &CliInstallPlan,
    asset: &ReleaseAsset,
) -> Result<CliStatus, CliInstallError> {
    if available_destination()? != plan.path {
        return Err(CliInstallError::Changed);
    }
    let path = Path::new(&plan.path);
    let bin = path.parent().ok_or(CliInstallError::Install)?;
    #[cfg(unix)]
    let install_lock = super::companion_release::lock_install_directory(bin).map_err(|error| {
        if error.kind() == std::io::ErrorKind::WouldBlock {
            CliInstallError::Changed
        } else {
            CliInstallError::Install
        }
    })?;
    if available_destination()? != plan.path {
        return Err(CliInstallError::Changed);
    }
    let work = tempfile::tempdir().map_err(|_| CliInstallError::Install)?;
    let archive = work.path().join(&asset.name);
    let downloaded = download_asset_cancellable(asset, &archive, &CANCELLED);
    {
        let mut state = lock();
        if CANCELLED.load(Ordering::SeqCst) {
            return Err(CliInstallError::Cancelled);
        }
        downloaded.map_err(|_| CliInstallError::Download)?;
        state.phase = CliInstallPhase::Installing;
    }
    #[cfg(not(unix))]
    std::fs::create_dir_all(bin).map_err(|_| CliInstallError::Install)?;
    let mut builder = tempfile::Builder::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        builder.permissions(std::fs::Permissions::from_mode(0o700));
    }
    #[cfg(unix)]
    let physical_bin = {
        install_lock
            .recheck(bin)
            .map_err(|_| CliInstallError::Changed)?;
        install_lock.path()
    };
    #[cfg(not(unix))]
    let physical_bin = bin;
    let release = builder
        .prefix(".upeg-cli.")
        .tempdir_in(physical_bin)
        .map_err(|_| CliInstallError::Install)?;
    stage(&archive, release.path(), asset)?;
    lock().phase = CliInstallPhase::Verifying;
    let staged_path = release.path().join("upeg");
    let verified = launcher::discover(Some(&staged_path));
    if verified.verified.as_ref().map(|(_, v)| v) != Some(&plan.version) {
        return Err(CliInstallError::Verify);
    }
    if available_destination()? != plan.path {
        return Err(CliInstallError::Changed);
    }
    #[cfg(unix)]
    install_lock
        .recheck(bin)
        .map_err(|_| CliInstallError::Changed)?;
    let name = path.file_name().ok_or(CliInstallError::Install)?;
    publish(&physical_bin.join(name), release)?;
    let installed = status(None);
    if installed.path.as_deref() != Some(&plan.path)
        || installed.version.as_deref() != Some(&plan.version)
    {
        return Err(CliInstallError::Verify);
    }
    Ok(installed)
}

fn stage(archive: &Path, release: &Path, asset: &ReleaseAsset) -> Result<(), CliInstallError> {
    let mut command = system_command("sh");
    command
        .arg("-c")
        .arg(include_str!("../../../install.sh"))
        .args(["install.sh", "--prepare-install"])
        .arg(format!("v{}", asset.version))
        .arg(archive)
        .arg(&asset.sha256)
        .arg(asset.bytes.to_string())
        .arg(release)
        .arg(official_macos_team().unwrap_or_default())
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null());
    launcher::run_bounded(&mut command, std::time::Duration::from_secs(90))
        .map_err(|_| CliInstallError::Install)
}

#[cfg(unix)]
fn publish(destination: &Path, release: tempfile::TempDir) -> Result<(), CliInstallError> {
    fn publication_error(error: std::io::Error) -> CliInstallError {
        if error.kind() == std::io::ErrorKind::AlreadyExists {
            CliInstallError::Changed
        } else {
            CliInstallError::Install
        }
    }
    let bin = destination.parent().ok_or(CliInstallError::Install)?;
    let link = release
        .path()
        .strip_prefix(bin)
        .map_err(|_| CliInstallError::Install)?
        .join("upeg");
    let lock = bin.join(".upeg-install.lock");
    std::fs::create_dir(&lock).map_err(publication_error)?;
    // symlink(2) creates exactly this entry and never replaces an intervening
    // file, dangling symlink or directory, even outside our installer lock.
    let published = std::os::unix::fs::symlink(link, destination).map_err(publication_error);
    if published.is_ok() {
        let _ = release.keep();
    }
    let _ = std::fs::remove_dir(lock);
    published
}

#[cfg(not(unix))]
fn publish(_: &Path, _: tempfile::TempDir) -> Result<(), CliInstallError> {
    Err(CliInstallError::Install)
}

#[cfg(all(test, unix))]
pub(super) mod tests {
    use super::*;
    use std::fs;

    #[cfg(all(target_os = "macos", target_arch = "aarch64"))]
    pub(in crate::app) fn signed_companion_fixture(
        install_dir: &str,
    ) -> (std::path::PathBuf, String) {
        assert_eq!(
            std::env::var("UPEG_DISPOSABLE_MACOS_VM").as_deref(),
            Ok("1"),
            "this test requires a disposable macOS VM"
        );
        let home = std::path::PathBuf::from(
            std::env::var_os("UPEG_COMPANION_SMOKE_HOME")
                .expect("set the isolated smoke-test HOME"),
        );
        assert_eq!(std::env::var_os("HOME").as_deref(), Some(home.as_os_str()));
        assert!(home.is_absolute() && home.is_dir());
        assert_eq!(home.canonicalize().unwrap(), home);
        assert!(
            home.file_name()
                .and_then(|name| name.to_str())
                .is_some_and(|name| name.starts_with("UPegCompanion.")),
            "HOME must be a dedicated UPegCompanion temporary directory"
        );
        assert!(
            matches!(home.join(install_dir).symlink_metadata(), Err(error) if error.kind() == std::io::ErrorKind::NotFound),
            "the installation directory must be absent"
        );
        let version =
            std::env::var("UPEG_COMPANION_SMOKE_VERSION").expect("set the public version");
        assert!(crate::app::companion_release::stable_version(&version));
        (home, version)
    }

    #[cfg(all(target_os = "macos", target_arch = "aarch64"))]
    #[test]
    #[ignore = "downloads and installs the official CLI on a disposable Apple Silicon VM"]
    fn signed_companion_smoke_installs_cli_archive() {
        let (home, version) = signed_companion_fixture(".local");
        let path = home.join(".local/bin/upeg");
        assert_eq!(launcher::install_path().as_deref(), Some(path.as_path()));
        let initial = status(None);
        assert!(
            initial.can_install && initial.candidates.is_empty(),
            "{initial:?}"
        );

        let target = target().expect("build with the official macOS signing team");
        let asset = resolve_asset(&version, &format!("upeg-v{version}-{target}.tar.gz")).unwrap();
        let plan = CliInstallPlan {
            path: path.to_str().unwrap().to_owned(),
            version: version.clone(),
            bytes: u32::try_from(asset.bytes).unwrap(),
            sha256: asset.sha256.clone(),
        };
        let result = install_approved(&plan, &asset);
        lock().phase = CliInstallPhase::Idle;
        let installed = result.unwrap();
        assert_eq!(installed.path.as_deref(), Some(plan.path.as_str()));
        assert_eq!(installed.version.as_deref(), Some(version.as_str()));
        assert!(!installed.can_install);

        let link = fs::read_link(&path).unwrap();
        assert!(link.is_relative());
        let output = std::process::Command::new(&path)
            .arg("--version")
            .output()
            .unwrap();
        assert!(output.status.success(), "{output:?}");
        assert_eq!(
            String::from_utf8(output.stdout).unwrap().trim(),
            format!("upeg {version}")
        );

        assert_eq!(
            install_approved(&plan, &asset).unwrap_err(),
            CliInstallError::Changed
        );
        assert_eq!(fs::read_link(&path).unwrap(), link);
        let detected = status(None);
        assert_eq!(detected.path, installed.path);
        assert_eq!(detected.version, installed.version);
    }

    #[test]
    fn publish_remains_visible_through_a_linked_bin_directory() {
        let temp = tempfile::tempdir().unwrap();
        let physical = temp.path().join("physical");
        let bin = temp.path().join("bin");
        fs::create_dir(&physical).unwrap();
        std::os::unix::fs::symlink(&physical, &bin).unwrap();
        let directory = super::super::companion_release::lock_install_directory(&bin).unwrap();
        let release = tempfile::Builder::new()
            .prefix(".upeg-cli.")
            .tempdir_in(directory.path())
            .unwrap();
        fs::write(release.path().join("upeg"), b"verified CLI").unwrap();

        directory.recheck(&bin).unwrap();
        publish(&directory.path().join("upeg"), release).unwrap();
        assert_eq!(fs::read(bin.join("upeg")).unwrap(), b"verified CLI");
        assert!(fs::read_link(bin.join("upeg")).unwrap().is_relative());
    }

    #[test]
    fn timeout_stops_the_shell_and_its_verification_child() {
        use std::time::Duration;
        let temp = tempfile::tempdir().unwrap();
        let mut command = system_command("sh");
        command
            .current_dir(temp.path())
            .args(["-c", "touch started; (sleep 1; touch survived) & wait"]);
        let error = launcher::run_bounded(&mut command, Duration::from_millis(300)).unwrap_err();
        assert_eq!(error.kind(), std::io::ErrorKind::TimedOut);
        assert!(temp.path().join("started").exists());
        std::thread::sleep(Duration::from_secs(1));
        assert!(!temp.path().join("survived").exists());
    }

    #[test]
    fn publish_never_clobbers_concurrent_installations_or_leaves_staging() {
        let temp = tempfile::tempdir().unwrap();
        let target = temp.path().join("upeg");
        let release = tempfile::tempdir_in(temp.path()).unwrap();
        let staged = release.path().to_owned();
        fs::write(&target, "competitor").unwrap();
        assert!(publish(&target, release).is_err());
        assert_eq!(fs::read_to_string(&target).unwrap(), "competitor");
        assert!(!staged.exists());
        assert!(!temp.path().join(".upeg-install.lock").exists());
        fs::remove_file(&target).unwrap();
        std::os::unix::fs::symlink("missing", &target).unwrap();
        assert!(publish(&target, tempfile::tempdir_in(temp.path()).unwrap()).is_err());
        assert_eq!(fs::read_link(target).unwrap(), Path::new("missing"));
    }

    #[test]
    fn publish_respects_the_installer_lock_and_uses_a_relative_launcher() {
        let temp = tempfile::tempdir().unwrap();
        let target = temp.path().join("upeg");
        let guard = temp.path().join(".upeg-install.lock");
        fs::create_dir(&guard).unwrap();
        assert!(publish(&target, tempfile::tempdir_in(temp.path()).unwrap()).is_err());
        assert!(guard.is_dir());
        fs::remove_dir(guard).unwrap();
        let release = tempfile::tempdir_in(temp.path()).unwrap();
        fs::write(release.path().join("upeg"), "fixture").unwrap();
        publish(&target, release).unwrap();
        assert!(fs::read_link(&target).unwrap().is_relative());
        assert_eq!(fs::read_to_string(&target).unwrap(), "fixture");
    }

    #[test]
    fn stale_plans_and_duplicate_installs_are_rejected_before_any_io() {
        let asset = ReleaseAsset {
            name: "upeg.tar.gz".into(),
            version: "1.0.0".into(),
            bytes: 1,
            sha256: "a".repeat(64),
        };
        let plan = CliInstallPlan {
            path: "/fixture/upeg".into(),
            version: asset.version.clone(),
            bytes: 1,
            sha256: asset.sha256.clone(),
        };
        lock().plan = Some((plan.clone(), asset));
        let mut changed = plan.clone();
        changed.bytes += 1;
        assert!(install(changed).is_err());
        assert!(install(plan.clone()).is_err());
        assert!(!cancel());
        lock().phase = CliInstallPhase::Downloading;
        assert!(install(plan).is_err());
        assert!(cancel());
        assert!(!cancel());
        lock().phase = CliInstallPhase::Installing;
        CANCELLED.store(false, Ordering::SeqCst);
        assert!(!cancel());
        lock().phase = CliInstallPhase::Idle;
    }
}
