use std::process::Command;

use crate::CliError;

const REPOSITORY: &str = "https://github.com/5pecia1/UPeg";
const LATEST_URL: &str = "https://github.com/5pecia1/UPeg/releases/latest";
const CURRENT: &str = env!("CARGO_PKG_VERSION");

pub(crate) fn run(check: bool) -> Result<String, CliError> {
    let release_url = latest_release_url()?;
    let (version, latest) = stable_release(&release_url)
        .ok_or_else(|| update_error("GitHub returned an invalid public stable release URL"))?;
    let current_base = CURRENT.split(['-', '+']).next().and_then(version_core);
    let current =
        current_base.ok_or_else(|| update_error("cannot compare the running CLI version"))?;
    let prerelease = CURRENT.split('+').next().is_some_and(|v| v.contains('-'));

    if latest < current || (latest == current && !prerelease) {
        return Ok(format!(
            "UPeg {CURRENT} is up to date (latest stable release: {version}).\n"
        ));
    }
    if check {
        return Ok(format!(
            "UPeg {version} is available (installed: {CURRENT}).\n"
        ));
    }

    install_release(version)
}

fn latest_release_url() -> Result<String, CliError> {
    let output = curl()
        .args([
            "-q",
            "--head",
            "--fail",
            "--location",
            "--silent",
            "--show-error",
            "--proto",
            "=https",
            "--proto-redir",
            "=https",
            "--max-redirs",
            "5",
            "--connect-timeout",
            "15",
            "--max-time",
            "30",
            "--output",
            if cfg!(windows) { "NUL" } else { "/dev/null" },
            "--write-out",
            "%{url_effective}",
            LATEST_URL,
        ])
        .output()
        .map_err(|error| {
            update_error(format!("could not run curl to check for updates: {error}"))
        })?;
    if !output.status.success() {
        let error = String::from_utf8_lossy(&output.stderr);
        return Err(update_error(format!(
            "could not check for updates: {}",
            error.trim()
        )));
    }
    String::from_utf8(output.stdout)
        .map_err(|_| update_error("GitHub returned an invalid public stable release URL"))
}

#[cfg(windows)]
fn curl() -> Command {
    use std::path::PathBuf;

    let system_root = std::env::var_os("SystemRoot")
        .map(PathBuf::from)
        .filter(|path| path.is_absolute())
        .unwrap_or_else(|| PathBuf::from(r"C:\Windows"));
    Command::new(system_root.join("System32").join("curl.exe"))
}

#[cfg(not(windows))]
fn curl() -> Command {
    Command::new("curl")
}

fn stable_release(url: &str) -> Option<(&str, [u64; 3])> {
    let version = url
        .strip_prefix(REPOSITORY)?
        .strip_prefix("/releases/tag/v")?;
    let base = if let Some((base, metadata)) = version.split_once('+') {
        // Match the installer tag grammar and reject URL delimiters or whitespace.
        if !metadata.split(['.', '-']).all(|segment| {
            !segment.is_empty() && segment.bytes().all(|byte| byte.is_ascii_alphanumeric())
        }) {
            return None;
        }
        base
    } else {
        version
    };
    Some((version, version_core(base)?))
}

fn version_core(version: &str) -> Option<[u64; 3]> {
    let mut parts = version.split('.');
    let mut version = [0; 3];
    for number in &mut version {
        let part = parts.next()?;
        if part.is_empty()
            || (part.len() > 1 && part.starts_with('0'))
            || !part.bytes().all(|byte| byte.is_ascii_digit())
        {
            return None;
        }
        *number = part.parse().ok()?;
    }
    parts.next().is_none().then_some(version)
}

#[cfg(any(
    all(
        target_os = "linux",
        any(target_arch = "x86_64", target_arch = "aarch64")
    ),
    all(
        target_os = "macos",
        any(target_arch = "x86_64", target_arch = "aarch64")
    ),
))]
fn install_release(version: &str) -> Result<String, CliError> {
    let executable = std::env::current_exe()
        .map_err(|error| update_error(format!("could not locate the running CLI: {error}")))?;

    // The process stays alive while the installer runs. On Linux this pins the
    // comparison to its actual inode even if a concurrent update changed its name.
    #[cfg(target_os = "linux")]
    let executable = {
        let proc_path = std::path::PathBuf::from(format!("/proc/{}/exe", std::process::id()));
        if proc_path.exists() {
            proc_path
        } else {
            executable
        }
    };

    let output = Command::new("/bin/sh")
        .arg("-c")
        .arg(include_str!("../../../../install.sh"))
        .args(["install.sh", "--self-update"])
        .arg(format!("v{version}"))
        .arg(executable)
        .arg(CURRENT)
        .env_remove("ENV")
        .env_remove("BASH_ENV")
        .env_remove("TAR_OPTIONS")
        .output()
        .map_err(|error| update_error(format!("could not start the bundled installer: {error}")))?;
    if !output.status.success() {
        let error = String::from_utf8_lossy(&output.stderr);
        return Err(update_error(format!("installer failed: {}", error.trim())));
    }
    Ok(String::from_utf8_lossy(&output.stdout).into_owned())
}

#[cfg(not(any(
    all(
        target_os = "linux",
        any(target_arch = "x86_64", target_arch = "aarch64")
    ),
    all(
        target_os = "macos",
        any(target_arch = "x86_64", target_arch = "aarch64")
    ),
)))]
fn install_release(_version: &str) -> Result<String, CliError> {
    Err(update_error(
        "automatic CLI installation is unavailable on this platform",
    ))
}

fn update_error(message: impl std::fmt::Display) -> CliError {
    CliError::tool_failed(format!(
        "self-update: {message}. For other installations use your package manager or download manually from {LATEST_URL}"
    ))
}
