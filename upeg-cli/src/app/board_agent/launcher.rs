//! Distinguish the CLI calling "board connect" from an embedded Desktop host.
//! Only the managed launcher can be probed without an explicit user selection.
use std::env;
#[cfg(unix)]
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

pub(crate) fn install_path() -> Option<PathBuf> {
    dirs::home_dir()
        .filter(|p| p.is_absolute())
        .map(|p| p.join(".local/bin/upeg"))
}

fn same_file(a: &Path, b: &Path) -> bool {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        matches!((a.metadata(), b.metadata()), (Ok(x), Ok(y)) if x.dev() == y.dev() && x.ino() == y.ino())
    }
    #[cfg(not(unix))]
    {
        matches!((a.canonicalize(), b.canonicalize()), (Ok(x), Ok(y)) if x == y)
    }
}

#[cfg(unix)]
fn managed_target(launcher: &Path) -> Option<PathBuf> {
    use std::os::unix::fs::MetadataExt;
    let link = fs::read_link(launcher).ok()?;
    let suffix = link
        .to_str()?
        .strip_prefix(".upeg-cli.")?
        .strip_suffix("/upeg")?;
    if suffix.is_empty() || !suffix.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return None;
    }
    let target = launcher.parent()?.join(link);
    let uid = rustix::process::geteuid().as_raw();
    let dir = target.parent()?.symlink_metadata().ok()?;
    let file = target.symlink_metadata().ok()?;
    (dir.is_dir()
        && dir.uid() == uid
        && dir.mode() & 0o022 == 0
        && file.is_file()
        && file.uid() == uid
        && file.nlink() == 1
        && file.mode() & 0o022 == 0
        && file.mode() & 0o100 != 0
        && launcher.symlink_metadata().ok()?.uid() == uid)
        .then_some(target)
}

#[cfg(not(unix))]
fn managed_target(_: &Path) -> Option<PathBuf> {
    None
}

pub(super) fn cli_command() -> Option<PathBuf> {
    let running = env::current_exe().ok()?;
    if let Some(link) = install_path()
        && let Some(target) = managed_target(&link)
    {
        #[cfg(target_os = "linux")]
        let identity = Path::new("/proc/self/exe");
        #[cfg(not(target_os = "linux"))]
        let identity = &running;
        if same_file(&target, identity) {
            return Some(link);
        }
        if running.parent().and_then(Path::parent) == link.parent()
            && running
                .parent()?
                .file_name()?
                .to_str()?
                .starts_with(".upeg-cli.")
        {
            eprintln!(
                "upeg: running an inactive release; run {} to generate an updatable connection",
                link.display()
            );
        }
    }
    Some(running)
}

#[derive(Debug, Default)]
pub(crate) struct Discovery {
    pub candidates: Vec<PathBuf>,
    pub verified: Option<(PathBuf, String)>,
    pub probe_failed: bool,
    pub selection: Option<Selection>,
}

pub(crate) fn discover(selected: Option<&Path>) -> Discovery {
    let Ok(gui) = env::current_exe() else {
        return Discovery {
            probe_failed: true,
            ..Default::default()
        };
    };
    let path = env::var_os("PATH").unwrap_or_default();
    let dirs = env::split_paths(&path).filter(|p| p.is_absolute());
    find_candidates(&gui, install_path().as_deref(), dirs, selected)
}

fn candidate(path: &Path, gui: &Path) -> Option<PathBuf> {
    if !path.is_absolute() || path.to_str().is_none() {
        return None;
    }
    let actual = path.canonicalize().ok()?;
    let metadata = actual.metadata().ok()?;
    if !metadata.is_file()
        || same_file(&actual, gui)
        || actual
            .extension()
            .is_some_and(|v| v.eq_ignore_ascii_case("AppImage"))
        || actual.starts_with("/opt/upeg")
        || actual.components().any(|c| {
            let name = c.as_os_str().to_string_lossy();
            name.ends_with(".app")
                || name.starts_with(".mount_")
                || name.starts_with("appimage_extracted_")
        })
    {
        return None;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        if metadata.permissions().mode() & 0o111 == 0 {
            return None;
        }
    }
    Some(actual)
}

fn find_candidates(
    gui: &Path,
    launcher: Option<&Path>,
    dirs: impl Iterator<Item = PathBuf>,
    selected: Option<&Path>,
) -> Discovery {
    let mut result = Discovery::default();
    let paths = dirs.map(|dir| dir.join(if cfg!(windows) { "upeg.exe" } else { "upeg" }));
    for path in launcher
        .map(Path::to_owned)
        .into_iter()
        .chain(paths)
        .chain(selected.map(Path::to_owned))
    {
        if candidate(&path, gui).is_some() && !result.candidates.iter().any(|p| same_file(p, &path))
        {
            result.candidates.push(path);
        }
    }
    let managed = launcher.filter(|link| managed_target(link).is_some());
    let chosen = selected.or_else(|| (result.candidates.len() == 1).then_some(managed).flatten());
    if let Some(path) = chosen {
        let selection = if Some(path) == managed {
            Some(Selection {
                path: path.to_owned(),
                external: None,
            })
        } else {
            identity(path, gui).map(|file| Selection {
                path: path.to_owned(),
                external: Some(file),
            })
        };
        result.verified = selection
            .as_ref()
            .and_then(|choice| choice.verify(gui, managed));
        result.probe_failed = result.verified.is_none();
        if !result.probe_failed && selected.is_some() {
            result.selection = selection;
        }
    }
    result
}

// A path from an earlier preview is never an authorization to run that file.
// Only the explicit status action records a selection for this Desktop session.
static SELECTED: Mutex<Option<Selection>> = Mutex::new(None);

pub(crate) fn select(path: Option<&Path>) -> Discovery {
    let mut result = discover(path);
    *SELECTED
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner) = result.selection.take();
    result
}

pub(super) fn preview_path(path: Option<&Path>) -> Option<PathBuf> {
    let Some(path) = path else {
        return discover(None).verified.map(|(path, _)| path);
    };
    let selected = SELECTED
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .clone()?;
    if selected.path != path {
        return None;
    }
    let gui = env::current_exe().ok()?;
    let result = selected.verify(&gui, install_path().as_deref());
    let mut active = SELECTED
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    if active.as_ref() != Some(&selected) {
        return None;
    }
    if result.is_none() {
        *active = None;
    }
    result.map(|(path, _)| path)
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Identity {
    target: PathBuf,
    modified: std::time::SystemTime,
    size: u64,
    #[cfg(unix)]
    unix: (u64, u64, i64, i64),
}

fn identity(path: &Path, gui: &Path) -> Option<Identity> {
    #[cfg(unix)]
    use std::os::unix::fs::MetadataExt;
    let target = candidate(path, gui)?;
    let file = target.metadata().ok()?;
    Some(Identity {
        target,
        modified: file.modified().ok()?,
        size: file.len(),
        #[cfg(unix)]
        unix: (file.dev(), file.ino(), file.ctime(), file.ctime_nsec()),
    })
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Selection {
    path: PathBuf,
    // Managed launchers can follow an update. External paths must still
    // resolve to the exact file confirmed by the user.
    external: Option<Identity>,
}

impl Selection {
    fn verify(&self, gui: &Path, launcher: Option<&Path>) -> Option<(PathBuf, String)> {
        let path = self.path.as_path();
        let file = identity(path, gui)?;
        let current = || {
            identity(path, gui).as_ref() == Some(&file)
                && match &self.external {
                    None => {
                        launcher == Some(path)
                            && managed_target(path)
                                .and_then(|p| p.canonicalize().ok())
                                .as_ref()
                                == Some(&file.target)
                    }
                    Some(approved) => approved == &file,
                }
        };
        if !current() {
            return None;
        }
        let version_text = probe(&file.target, &["--version"]).ok()?;
        let version = parse_version(&version_text)?;
        if !current() {
            return None;
        }
        let help = probe(&file.target, &["mcp", "--help"]).ok()?;
        if !help.contains("--board") || !help.contains("--working-directory") || !current() {
            return None;
        }
        let command = launcher
            .filter(|link| {
                managed_target(link).is_some_and(|target| same_file(&target, &file.target))
            })
            .unwrap_or(path);
        Some((command.to_owned(), version.to_owned()))
    }
}

fn parse_version(version_text: &str) -> Option<&str> {
    version_text.trim().strip_prefix("upeg ").filter(|v| {
        !v.is_empty()
            && v.len() <= 100
            && v.bytes()
                .all(|b| b.is_ascii_alphanumeric() || b".+-".contains(&b))
            && v.starts_with(|c: char| c.is_ascii_digit())
    })
}

fn probe(path: &Path, args: &[&str]) -> Result<String, String> {
    use std::io::{Read as _, Seek as _};
    use std::process::{Command, Stdio};

    let mut output = tempfile::tempfile().map_err(|e| e.to_string())?;
    let mut command = Command::new(path);
    command
        .args(args)
        .env_clear()
        .env("PATH", "/usr/bin:/bin")
        .env("UPEG_PROJECT_MANIFEST_PATH", "off")
        .stdin(Stdio::null())
        .stdout(output.try_clone().map_err(|e| e.to_string())?)
        .stderr(Stdio::null());
    run_bounded(&mut command, Duration::from_secs(4)).map_err(|e| e.to_string())?;
    output.rewind().map_err(|e| e.to_string())?;
    let mut text = String::new();
    output
        .take(16 * 1024)
        .read_to_string(&mut text)
        .map_err(|e| e.to_string())?;
    Ok(text)
}

/// Give the shell and its children a common deadline, including codesign and ExifTool.
pub(crate) fn run_bounded(
    command: &mut std::process::Command,
    timeout: Duration,
) -> std::io::Result<()> {
    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        command.process_group(0);
    }
    let mut child = command.spawn()?;
    let start = std::time::Instant::now();
    let error = loop {
        match child.try_wait() {
            Ok(Some(status)) if status.success() => return Ok(()),
            Ok(Some(status)) => return Err(std::io::Error::other(status.to_string())),
            Ok(None) if start.elapsed() < timeout => std::thread::sleep(Duration::from_millis(20)),
            Ok(None) => break std::io::ErrorKind::TimedOut.into(),
            Err(error) => break error,
        }
    };
    #[cfg(unix)]
    {
        use rustix::process::{Pid, Signal, kill_process_group};
        let _ = kill_process_group(Pid::from_child(&child), Signal::KILL);
    }
    let _ = child.kill();
    let _ = child.wait();
    Err(error)
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::os::unix::fs::{PermissionsExt, symlink};

    fn executable(path: &Path, body: &str) {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, format!("#!/bin/sh\n{body}\n")).unwrap();
        fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
    }

    const CLI: &str = r#"
        case "$*" in
          --version) echo 'upeg 1.2.3' ;;
          'mcp --help') echo 'Usage: upeg mcp --board --working-directory' ;;
          *) exit 1 ;;
        esac
    "#;

    #[test]
    fn gui_aliases_bundles_and_temporary_appimage_are_not_cli_candidates() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path();
        let gui = root.join("desktop/upeg");
        executable(&gui, CLI);
        let alias = root.join("upeg");
        fs::hard_link(&gui, &alias).unwrap();
        let bundle = root.join("upeg.app/Contents/MacOS/upeg");
        let image = root.join("appimage_extracted_123/upeg");
        executable(&bundle, CLI);
        executable(&image, CLI);
        for candidate in [gui.as_path(), &alias, &bundle, &image, Path::new("upeg")] {
            let info = find_candidates(&gui, Some(candidate), std::iter::empty(), Some(candidate));
            assert!(info.candidates.is_empty());
            assert!(info.verified.is_none());
        }
    }

    #[test]
    fn path_candidates_do_not_run_automatically_and_aliases_are_deduplicated() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path();
        let gui = root.join("desktop/upeg");
        executable(&gui, CLI);
        let marker = root.join("probed");
        let external = root.join("other/upeg");
        executable(&external, &format!("touch '{}'\n{CLI}", marker.display()));
        let alias = root.join("upeg");
        symlink(&external, &alias).unwrap();
        let dirs = [external.parent().unwrap().to_owned(), root.to_owned()];
        let info = find_candidates(&gui, None, dirs.clone().into_iter(), None);
        assert_eq!(info.candidates, std::slice::from_ref(&external));
        assert!(info.verified.is_none());
        assert!(!marker.exists());
        let selected = find_candidates(&gui, None, dirs.into_iter(), Some(&external));
        assert_eq!(selected.verified, Some((external, "1.2.3".into())));
        assert!(marker.exists());
    }

    #[test]
    fn managed_release_requires_a_choice_if_another_install_is_present() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path();
        let gui = root.join("desktop/upeg");
        executable(&gui, CLI);
        let release = root.join(".upeg-cli.ABC123/upeg");
        executable(&release, CLI);
        fs::set_permissions(release.parent().unwrap(), fs::Permissions::from_mode(0o700)).unwrap();
        let launcher = root.join("upeg");
        symlink(".upeg-cli.ABC123/upeg", &launcher).unwrap();
        let auto = find_candidates(&gui, Some(&launcher), std::iter::empty(), None);
        assert_eq!(auto.verified, Some((launcher.clone(), "1.2.3".into())));
        let other = root.join("external");
        executable(&other.join("upeg"), CLI);
        let both = find_candidates(&gui, Some(&launcher), std::iter::once(other.clone()), None);
        assert_eq!(both.candidates.len(), 2);
        assert!(both.verified.is_none());
        let explicit = find_candidates(
            &gui,
            Some(&launcher),
            std::iter::once(other),
            Some(&release),
        );
        assert_eq!(explicit.verified, Some((launcher, "1.2.3".into())));
    }

    #[test]
    fn managed_selection_allows_release_updates_but_never_becomes_external() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path();
        let gui = root.join("gui");
        let launcher = root.join("upeg");
        let link = Some(launcher.as_path());
        for name in [".upeg-cli.old", ".upeg-cli.new"] {
            std::fs::create_dir(root.join(name)).unwrap();
            fs::set_permissions(root.join(name), fs::Permissions::from_mode(0o700)).unwrap();
        }
        executable(&root.join(".upeg-cli.old/upeg"), CLI);
        symlink(".upeg-cli.old/upeg", &launcher).unwrap();
        let auto = find_candidates(&gui, link, std::iter::empty(), None);
        assert!(auto.verified.is_some());
        assert!(auto.selection.is_none());
        let chosen = find_candidates(&gui, link, std::iter::empty(), link)
            .selection
            .unwrap();
        executable(
            &root.join(".upeg-cli.new/upeg"),
            &CLI.replace("1.2.3", "1.2.4"),
        );
        symlink(".upeg-cli.new/upeg", root.join("next")).unwrap();
        fs::rename(root.join("next"), &launcher).unwrap();
        assert_eq!(
            chosen.verify(&gui, link),
            Some((launcher.clone(), "1.2.4".into()))
        );
        fs::remove_file(&launcher).unwrap();
        assert!(chosen.verify(&gui, link).is_none());
        let marker = root.join("unexpected");
        executable(&launcher, &format!("touch '{}'\n{CLI}", marker.display()));
        assert!(chosen.verify(&gui, link).is_none());
        assert!(
            find_candidates(&gui, link, std::iter::empty(), None)
                .verified
                .is_none()
        );
        assert!(!marker.exists());
    }

    #[test]
    fn changed_executable_is_not_probed_again_for_help() {
        let temp = tempfile::tempdir().unwrap();
        let cli = temp.path().join("upeg");
        let replacement = temp.path().join("other");
        let marker = temp.path().join("probed");
        executable(
            &replacement,
            &format!("touch '{}'\n{CLI}", marker.display()),
        );
        executable(
            &cli,
            &format!("mv '{}' '{}'\n{CLI}", replacement.display(), cli.display()),
        );
        let info = find_candidates(
            &temp.path().join("gui"),
            None,
            std::iter::empty(),
            Some(&cli),
        );
        assert!(info.verified.is_none());
        assert!(!marker.exists());
    }

    #[test]
    fn selected_outdated_or_invalid_cli_is_unavailable() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("upeg");
        for body in ["echo 'upeg 0.1.0'", "echo 'unknown'", "exit 1"] {
            executable(&path, body);
            let info = find_candidates(
                &temp.path().join("gui"),
                None,
                std::iter::empty(),
                Some(&path),
            );
            assert!(info.verified.is_none());
            assert!(info.probe_failed);
        }
    }
}
