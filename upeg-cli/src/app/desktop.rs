//! Open or install the Desktop companion without booting UPeg storage or Tools.

use std::io::{self, IsTerminal, Write as _};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::AtomicBool;

use serde::Serialize;

use super::companion_release::{ReleaseAsset, resolve_asset};
use crate::CliError;
use crate::surfaces::cli::DesktopRequest;

#[cfg(all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"))]
mod linux;
#[cfg(all(target_os = "macos", target_arch = "aarch64"))]
mod macos;

#[cfg(all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"))]
use linux as platform;
#[cfg(all(target_os = "macos", target_arch = "aarch64"))]
use macos as platform;

#[cfg(not(any(
    all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"),
    all(target_os = "macos", target_arch = "aarch64")
)))]
use unsupported as platform;

const CURRENT: &str = env!("CARGO_PKG_VERSION");
const RELEASES: &str = "https://github.com/5pecia1/UPeg/releases/latest";

#[derive(Debug, Serialize)]
struct DesktopStatus {
    state: &'static str,
    path: Option<PathBuf>,
    version: Option<String>,
    source: Option<&'static str>,
    reason: Option<String>,
}

impl DesktopStatus {
    fn missing() -> Self {
        Self {
            state: "missing",
            path: None,
            version: None,
            source: None,
            reason: None,
        }
    }

    fn unavailable(state: &'static str, reason: impl Into<String>) -> Self {
        Self {
            state,
            reason: Some(reason.into()),
            ..Self::missing()
        }
    }

    #[cfg(any(
        all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"),
        all(target_os = "macos", target_arch = "aarch64"),
    ))]
    fn installed(path: PathBuf, source: &'static str, version: Option<String>) -> Self {
        Self {
            state: "installed",
            path: Some(path),
            version,
            source: Some(source),
            reason: None,
        }
    }

    fn render(&self, json: bool) -> Result<String, CliError> {
        if json {
            let mut status =
                serde_json::to_string(self).map_err(|error| desktop_error(error.to_string()))?;
            status.push('\n');
            return Ok(status);
        }
        let details = self.path.as_ref().map_or_else(String::new, |path| {
            let version = self
                .version
                .as_ref()
                .map_or_else(String::new, |v| format!(" {v}"));
            format!("{version} at {}", path.display())
        });
        let reason = self
            .reason
            .as_ref()
            .map_or_else(String::new, |reason| format!(" ({reason})"));
        Ok(format!("UPeg Desktop: {}{details}{reason}\n", self.state))
    }
}

pub(super) fn help(toolkit: Option<String>) -> String {
    let mut text = String::from(
        "UPeg Desktop companion
  upeg desktop                        Open or install Desktop
  upeg desktop --check [--json]       Report local installation status
  upeg desktop --appimage /path       Confirm and open an existing AppImage (Linux)
  upeg desktop --repair VERSION      Verify and re-register an updated AppImage (Linux)
",
    );
    if let Some(toolkit) = toolkit {
        text.push('\n');
        text.push_str(&toolkit);
    }
    text
}

pub(super) fn run(request: DesktopRequest, project: Option<&Path>) -> Result<String, CliError> {
    match request {
        DesktopRequest::AppImage(path) => return open_appimage(&path, project),
        DesktopRequest::Repair(version) => return repair_appimage(&version),
        _ => {}
    }
    let installation = platform::inspect().map_err(desktop_error)?;
    if let DesktopRequest::Check { json } = request {
        return installation.render(json);
    }
    if installation.state == "unavailable" || installation.state == "unsupported" {
        return Err(desktop_error(installation.reason.unwrap_or_default()));
    }
    if !local_interactive_session() {
        return Err(desktop_error(format!(
            "{}Run upeg desktop in an interactive terminal on the local desktop, or download manually from {RELEASES}",
            installation.render(false)?
        )));
    }
    let project = desktop_project(project)?;
    if let Some(path) = installation.path.as_deref() {
        return open(path, installation.source, false, &project);
    }

    let destination = platform::destination().map_err(desktop_error)?;
    platform::preflight().map_err(desktop_error)?;
    let name = platform::asset_name(CURRENT);
    let asset = resolve_asset(CURRENT, &name).map_err(desktop_error)?;
    if !approve(&asset, &destination).map_err(|error| desktop_error(error.to_string()))? {
        return Err(desktop_error("installation cancelled"));
    }
    let cancelled = Cancellation::new().map_err(|error| desktop_error(error.to_string()))?;
    let installed =
        platform::install(&asset, &destination, &cancelled.flag).map_err(desktop_error)?;
    let mut result = open(&destination, installed.source, true, &project)?;
    if let Some(reason) = installed.reason {
        result.push_str(&format!("{reason}\n"));
    }
    Ok(result)
}

#[cfg(all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"))]
fn repair_appimage(version: &str) -> Result<String, CliError> {
    if !local_interactive_session() {
        return Err(desktop_error(
            "verify the updated AppImage in an interactive terminal on the local desktop",
        ));
    }
    let path = platform::repair_candidate().map_err(desktop_error)?;
    {
        let mut stderr = io::stderr().lock();
        write!(
            stderr,
            "Verify {} against the official UPeg Desktop v{version} release and restore its installation receipt? [y/N] ",
            path.display()
        )
        .and_then(|()| stderr.flush())
        .map_err(|error| desktop_error(error.to_string()))?;
    }
    if !confirm().map_err(|error| desktop_error(error.to_string()))? {
        return Err(desktop_error("repair cancelled"));
    }
    let cancelled = Cancellation::new().map_err(|error| desktop_error(error.to_string()))?;
    platform::repair(&path, version, &cancelled.flag).map_err(desktop_error)?;
    Ok(format!(
        "Restored the installation receipt for UPeg Desktop v{version} at {}. Run upeg desktop to open it.\n",
        path.display()
    ))
}

#[cfg(not(all(target_os = "linux", target_arch = "x86_64", target_env = "gnu")))]
fn repair_appimage(_: &str) -> Result<String, CliError> {
    Err(desktop_error("AppImage repair requires x86_64 GNU/Linux"))
}

fn desktop_project(
    project: Option<&Path>,
) -> Result<upeg_sources::project::ProjectManifestOverride, CliError> {
    use upeg_sources::project::{
        PROJECT_MANIFEST_PATH_ENV, ProjectManifestOverride, parse_project_manifest_override,
    };
    if let Some(project) = project {
        let root = upeg_core::ProjectRoot::new(project).ok_or_else(|| {
            desktop_error(format!(
                "--project: {} has no .upeg directory",
                project.display()
            ))
        })?;
        return std::path::absolute(root.marker_dir())
            .map(ProjectManifestOverride::Explicit)
            .map_err(|error| desktop_error(error.to_string()));
    }
    Ok(
        match parse_project_manifest_override(
            std::env::var(PROJECT_MANIFEST_PATH_ENV).ok().as_deref(),
        ) {
            ProjectManifestOverride::Explicit(path) => ProjectManifestOverride::Explicit(path),
            _ => ProjectManifestOverride::Disabled,
        },
    )
}

#[cfg(any(
    all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"),
    all(target_os = "macos", target_arch = "aarch64")
))]
fn project_value(project: &upeg_sources::project::ProjectManifestOverride) -> &std::ffi::OsStr {
    match project {
        upeg_sources::project::ProjectManifestOverride::Explicit(path) => path.as_os_str(),
        _ => std::ffi::OsStr::new(upeg_sources::project::PROJECT_MANIFEST_OVERRIDE_OFF),
    }
}

#[cfg(any(
    all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"),
    all(target_os = "macos", target_arch = "aarch64")
))]
fn desktop_lock_owner() -> Option<u32> {
    use rustix::fs::{Mode, OFlags, open};
    use std::io::Read as _;
    use std::os::unix::fs::MetadataExt as _;

    let path = upeg_core::paths::desktop_lock_path()?;
    let file = open(
        &path,
        OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
        Mode::empty(),
    )
    .ok()
    .map(std::fs::File::from)?;
    let metadata = file.metadata().ok()?;
    if !metadata.is_file() || metadata.uid() != rustix::process::getuid().as_raw() {
        return None;
    }
    let mut contents = String::new();
    file.take(32).read_to_string(&mut contents).ok()?;
    contents.trim().parse().ok()
}

fn open(
    path: &Path,
    source: Option<&str>,
    just_installed: bool,
    project: &upeg_sources::project::ProjectManifestOverride,
) -> Result<String, CliError> {
    platform::open(path, source, project).map_err(|reason| {
        let state = if just_installed { "installed" } else { "found" };
        desktop_error(format!(
            "Desktop {state} at {} but could not be opened: {reason}. Run upeg desktop to retry",
            path.display()
        ))
    })?;
    let prefix = if just_installed {
        "Installed UPeg Desktop. "
    } else {
        ""
    };
    Ok(format!(
        "{prefix}Requested opening UPeg Desktop at {}.\n",
        path.display()
    ))
}

#[cfg(all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"))]
fn open_appimage(path: &Path, project: Option<&Path>) -> Result<String, CliError> {
    if !local_interactive_session() {
        return Err(desktop_error(
            "select an AppImage in an interactive terminal on the local desktop",
        ));
    }
    if !path.is_absolute() {
        return Err(desktop_error(
            "specify the absolute path of an AppImage you trust",
        ));
    }
    platform::validate_external(path).map_err(desktop_error)?;
    let project = desktop_project(project)?;
    {
        let mut stderr = io::stderr().lock();
        write!(
            stderr,
            "UPeg did not verify the publisher of {}. Open the AppImage you selected? [y/N] ",
            path.display()
        )
        .and_then(|()| stderr.flush())
        .map_err(|error| desktop_error(error.to_string()))?;
    }
    if !confirm().map_err(|error| desktop_error(error.to_string()))? {
        return Err(desktop_error("opening cancelled"));
    }
    platform::open_external(path, &project).map_err(desktop_error)?;
    Ok(format!("Requested opening {}.\n", path.display()))
}

#[cfg(not(all(target_os = "linux", target_arch = "x86_64", target_env = "gnu")))]
fn open_appimage(_: &Path, _: Option<&Path>) -> Result<String, CliError> {
    Err(desktop_error(
        "AppImage selection requires x86_64 GNU/Linux",
    ))
}

fn approve(asset: &ReleaseAsset, destination: &Path) -> io::Result<bool> {
    let mut stderr = io::stderr().lock();
    write!(
        stderr,
        "Install and open UPeg Desktop {} ({:.1} MiB) at {}? [y/N] ",
        asset.version,
        asset.bytes as f64 / (1024.0 * 1024.0),
        destination.display()
    )?;
    stderr.flush()?;
    drop(stderr);
    confirm()
}

fn confirm() -> io::Result<bool> {
    let mut answer = String::new();
    io::stdin().read_line(&mut answer)?;
    Ok(matches!(
        answer.trim().to_ascii_lowercase().as_str(),
        "y" | "yes"
    ))
}

struct Cancellation {
    flag: Arc<AtomicBool>,
    #[cfg(unix)]
    handlers: Vec<signal_hook::SigId>,
}

impl Cancellation {
    #[cfg(unix)]
    fn new() -> io::Result<Self> {
        let mut result = Self {
            flag: Arc::default(),
            handlers: Vec::new(),
        };
        for signal in [signal_hook::consts::SIGINT, signal_hook::consts::SIGTERM] {
            result.handlers.push(signal_hook::flag::register(
                signal,
                Arc::clone(&result.flag),
            )?);
        }
        Ok(result)
    }

    #[cfg(not(unix))]
    fn new() -> io::Result<Self> {
        Ok(Self {
            flag: Arc::default(),
        })
    }
}

#[cfg(unix)]
impl Drop for Cancellation {
    fn drop(&mut self) {
        for handler in self.handlers.drain(..) {
            signal_hook::low_level::unregister(handler);
        }
    }
}

#[cfg(any(
    all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"),
    all(target_os = "macos", target_arch = "aarch64")
))]
fn check_cancelled(flag: &AtomicBool) -> Result<(), String> {
    if flag.load(std::sync::atomic::Ordering::Acquire) {
        return Err("installation cancelled".into());
    }
    Ok(())
}

fn local_interactive_session() -> bool {
    if !io::stdin().is_terminal()
        || !io::stdout().is_terminal()
        || ["SSH_CONNECTION", "SSH_CLIENT", "SSH_TTY", "container"]
            .iter()
            .any(|name| std::env::var_os(name).is_some())
        || Path::new("/.dockerenv").exists()
        || Path::new("/run/.containerenv").exists()
    {
        return false;
    }
    #[cfg(target_os = "linux")]
    {
        std::env::var_os("DISPLAY").is_some_and(|display| !display.is_empty())
            || std::env::var_os("WAYLAND_DISPLAY").is_some_and(|display| !display.is_empty())
    }
    #[cfg(target_os = "macos")]
    {
        use std::os::unix::fs::MetadataExt as _;
        std::fs::metadata("/dev/console")
            .is_ok_and(|console| console.uid() == rustix::process::getuid().as_raw())
    }
    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    {
        false
    }
}

#[cfg(any(
    all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"),
    all(target_os = "macos", target_arch = "aarch64")
))]
fn publish(source: &Path, destination: &Path) -> Result<(), String> {
    use rustix::fs::{CWD, RenameFlags, renameat_with};
    renameat_with(CWD, source, CWD, destination, RenameFlags::NOREPLACE)
        .map_err(|error| format!("could not publish {}: {error}", destination.display()))
}

#[cfg(any(
    all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"),
    all(target_os = "macos", target_arch = "aarch64")
))]
fn home() -> Result<PathBuf, String> {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .filter(|path| path.is_absolute() && path.is_dir())
        .ok_or_else(|| "an absolute, existing HOME is required".into())
}

fn desktop_error(reason: impl Into<String>) -> CliError {
    CliError::tool_failed(format!("desktop: {}", reason.into()))
}

#[cfg(not(any(
    all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"),
    all(target_os = "macos", target_arch = "aarch64")
)))]
mod unsupported {
    use std::path::{Path, PathBuf};
    use std::sync::atomic::AtomicBool;

    use super::{DesktopStatus, RELEASES, ReleaseAsset};

    pub(super) fn inspect() -> Result<DesktopStatus, String> {
        Ok(DesktopStatus::unavailable(
            "unsupported",
            format!(
                "automatic Desktop installation is unavailable on this platform; see {RELEASES}"
            ),
        ))
    }
    pub(super) fn destination() -> Result<PathBuf, String> {
        Err("automatic Desktop installation is unavailable on this platform".into())
    }
    pub(super) fn preflight() -> Result<(), String> {
        destination().map(|_| ())
    }
    pub(super) fn asset_name(_: &str) -> String {
        String::new()
    }
    pub(super) fn install(
        _: &ReleaseAsset,
        _: &Path,
        _: &AtomicBool,
    ) -> Result<DesktopStatus, String> {
        destination().map(|_| DesktopStatus::missing())
    }
    pub(super) fn open(
        _: &Path,
        _: Option<&str>,
        _: &upeg_sources::project::ProjectManifestOverride,
    ) -> Result<(), String> {
        preflight()
    }
}
