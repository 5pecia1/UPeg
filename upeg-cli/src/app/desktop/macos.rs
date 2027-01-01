use std::collections::BTreeMap;
use std::ffi::{OsStr, OsString};
use std::fs;
use std::io;
use std::os::unix::ffi::OsStrExt as _;
use std::os::unix::fs::MetadataExt as _;
use std::process::Stdio;
use std::sync::atomic::AtomicBool;

use upeg_sources::project::{PROJECT_MANIFEST_PATH_ENV, ProjectManifestOverride};

use super::super::companion_release::{
    download_asset_cancellable, lock_install_directory, official_macos_team, system_command,
};
use super::{DesktopStatus, Path, PathBuf, ReleaseAsset, check_cancelled, home, publish};

const APP_NAME: &str = "upeg.app";
const BUNDLE_ID: &str = "io.github.5pecia1.upeg";

pub(super) fn destination() -> Result<PathBuf, String> {
    Ok(home()?.join("Applications").join(APP_NAME))
}

pub(super) fn asset_name(version: &str) -> String {
    format!("upeg-v{version}.dmg")
}

pub(super) fn preflight() -> Result<(), String> {
    if rustix::process::getuid().is_root() {
        return Err("install Desktop from your regular macOS account".into());
    }
    team().map(|_| ())
}

fn team() -> Result<&'static str, String> {
    official_macos_team().ok_or_else(|| format!(
        "this CLI does not contain an official macOS signing identity; download the official DMG from {}",
        super::RELEASES
    ))
}

pub(super) fn inspect() -> Result<DesktopStatus, String> {
    let user = destination()?;
    let mut candidates = BTreeMap::new();
    for path in [Path::new("/Applications").join(APP_NAME), user] {
        match fs::symlink_metadata(&path) {
            Ok(_) => {
                if !add_candidate(&mut candidates, &path) {
                    return Ok(unverified(&path));
                }
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(error.to_string()),
        }
    }
    if let Some(path) = registered_application() {
        add_candidate(&mut candidates, &path);
    }
    // Spotlight can also find a renamed application in either install root.
    // Only trust an application's signature after discovery.
    if let Ok(output) = system_command("mdfind")
        .args(["-onlyin", "/Applications", "-onlyin"])
        .arg(home()?.join("Applications"))
        .args([
            "-0",
            "kMDItemCFBundleIdentifier == 'io.github.5pecia1.upeg'",
        ])
        .output()
        && output.status.success()
    {
        for name in output
            .stdout
            .split(|byte| *byte == 0)
            .filter(|name| !name.is_empty())
        {
            add_candidate(&mut candidates, Path::new(OsStr::from_bytes(name)));
        }
    }
    if candidates.len() > 1 {
        let paths = candidates
            .values()
            .map(|path| path.display().to_string())
            .collect::<Vec<_>>();
        return Ok(DesktopStatus::unavailable(
            "unavailable",
            format!(
                "multiple Desktop candidates: {}; open the intended app manually",
                paths.join(", ")
            ),
        ));
    }
    let Some(path) = candidates.into_values().next() else {
        return Ok(DesktopStatus::missing());
    };
    let Ok(version) = verify_installed(&path) else {
        return Ok(unverified(&path));
    };
    Ok(DesktopStatus::installed(path, "application", Some(version)))
}

fn unverified(path: &Path) -> DesktopStatus {
    DesktopStatus::unavailable(
        "unavailable",
        format!(
            "the application at {} could not be verified",
            path.display()
        ),
    )
}

fn add_candidate(candidates: &mut BTreeMap<(u64, u64), PathBuf>, path: &Path) -> bool {
    add_candidate_with(candidates, path, installation_path)
}

fn add_candidate_with(
    candidates: &mut BTreeMap<(u64, u64), PathBuf>,
    path: &Path,
    allowed: impl Fn(&Path) -> bool,
) -> bool {
    if !allowed(path) {
        return false;
    }
    let Ok(physical) = fs::canonicalize(path) else {
        return false;
    };
    if !allowed(&physical) {
        return false;
    }
    let Ok(meta) = fs::metadata(&physical) else {
        return false;
    };
    if !meta.is_dir() {
        return false;
    }
    candidates
        .entry((meta.dev(), meta.ino()))
        .or_insert(physical);
    true
}

fn installation_path(path: &Path) -> bool {
    path.is_absolute()
        && !path.components().any(|component| {
            matches!(component, std::path::Component::Normal(name) if name.as_bytes().starts_with(b"."))
        })
        && ![
            "/Volumes", "/tmp", "/private/tmp", "/var/tmp", "/private/var/tmp",
            "/var/folders", "/private/var/folders",
        ].iter().any(|root| path.starts_with(root))
}

fn registered_application() -> Option<PathBuf> {
    // NSWorkspace queries Launch Services without launching a matching app.
    let script = format!(
        "ObjC.import('AppKit');
const url = $.NSWorkspace.sharedWorkspace.URLForApplicationWithBundleIdentifier('{BUNDLE_ID}');
url.isNil() ? '' : ObjC.unwrap(url.path);"
    );
    let bytes = appkit(&script).ok()?;
    let path = bytes.strip_suffix(b"\n").unwrap_or(&bytes);
    Some(PathBuf::from(OsStr::from_bytes(path)))
}

fn appkit(script: &str) -> Result<Vec<u8>, String> {
    let output = system_command("osascript")
        .args(["-l", "JavaScript", "-e", script])
        .stdin(Stdio::null())
        .output()
        .map_err(|error| format!("could not query macOS application state: {error}"))?;
    if !output.status.success() {
        return Err(format!(
            "could not query macOS application state: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        ));
    }
    Ok(output.stdout)
}

enum PlistKey {
    Identifier,
    Version,
}

fn plist(app: &Path, key: PlistKey) -> Option<String> {
    let command = match key {
        PlistKey::Identifier => "Print :CFBundleIdentifier",
        PlistKey::Version => "Print :CFBundleShortVersionString",
    };
    let output = system_command("PlistBuddy")
        .args(["-c", command])
        .arg(app.join("Contents/Info.plist"))
        .stdin(Stdio::null())
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let value = String::from_utf8(output.stdout).ok()?;
    let value = value.trim();
    (!value.is_empty()).then(|| value.to_owned())
}

fn verify_installed(app: &Path) -> Result<String, String> {
    if !fs::symlink_metadata(app).is_ok_and(|meta| meta.is_dir())
        || plist(app, PlistKey::Identifier).as_deref() != Some(BUNDLE_ID)
    {
        return Err("unexpected macOS application bundle".into());
    }
    let version = plist(app, PlistKey::Version)
        .ok_or_else(|| "unexpected macOS application bundle".to_owned())?;
    let team = team()?;
    let requirement = format!(
        "=anchor apple generic and identifier \"{BUNDLE_ID}\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"{team}\""
    );
    verify_signature(app, &requirement, true, false)?;
    Ok(version)
}

fn verify_signature(
    path: &Path,
    requirement: &str,
    deep: bool,
    notarized: bool,
) -> Result<(), String> {
    let mut command = system_command("codesign");
    command.args(["--verify", "--strict"]);
    if deep {
        command.arg("--deep");
    }
    if notarized {
        command.arg("--check-notarization");
    }
    run(
        command.arg(format!("-R{requirement}")).arg(path),
        "macOS signature verification",
    )
}

pub(super) fn install(
    asset: &ReleaseAsset,
    target: &Path,
    cancelled: &AtomicBool,
) -> Result<DesktopStatus, String> {
    let team = team()?;
    let parent = target.parent().ok_or("missing Applications directory")?;
    check_cancelled(cancelled)?;
    let lock = lock_install_directory(parent)
        .map_err(|error| format!("could not lock {}: {error}", parent.display()))?;
    let physical_target = lock.path().join(APP_NAME);
    if !installation_path(target) || !installation_path(&physical_target) {
        return Err(format!(
            "unsupported Applications directory: {}",
            parent.display()
        ));
    }
    if inspect()?.state != "missing" {
        return Err("an existing Desktop installation appeared before downloading".into());
    }
    let stage = tempfile::Builder::new()
        .prefix(".upeg-desktop.")
        .tempdir_in(lock.path())
        .map_err(|error| error.to_string())?;
    let staged_app = stage.path().join(APP_NAME);
    stage_image(asset, team, &staged_app, cancelled)?;
    check_cancelled(cancelled)?;
    if inspect()?.state != "missing" {
        return Err("an existing Desktop installation appeared while downloading".into());
    }
    lock.recheck(parent).map_err(|error| error.to_string())?;
    publish(&staged_app, &physical_target)?;
    Ok(DesktopStatus::installed(
        target.to_path_buf(),
        "application",
        Some(asset.version.clone()),
    ))
}

fn stage_image(
    asset: &ReleaseAsset,
    team: &str,
    staged_app: &Path,
    cancelled: &AtomicBool,
) -> Result<(), String> {
    let scratch = tempfile::tempdir().map_err(|error| error.to_string())?;
    let disk = scratch.path().join("UPeg.dmg");
    let mount = scratch.path().join("volume");
    download_asset_cancellable(asset, &disk, cancelled)?;
    let requirement = format!(
        "=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"{team}\" and notarized"
    );
    verify_signature(&disk, &requirement, false, true)?;
    run(
        system_command("spctl")
            .args([
                "--assess",
                "--type",
                "open",
                "--context",
                "context:primary-signature",
            ])
            .arg(&disk),
        "disk image assessment",
    )?;

    fs::create_dir(&mount).map_err(|error| error.to_string())?;
    run(
        system_command("hdiutil")
            .args([
                "attach",
                "-readonly",
                "-nobrowse",
                "-noautoopen",
                "-mountpoint",
            ])
            .arg(&mount)
            .arg(&disk),
        "disk image mount",
    )?;
    let source = mount.join(APP_NAME);
    let copy = if fs::symlink_metadata(&source).is_ok_and(|metadata| metadata.is_dir()) {
        run(
            system_command("ditto").arg(&source).arg(staged_app),
            "copying UPeg",
        )
    } else {
        Err("the disk image does not contain an ordinary UPeg app bundle".into())
    };
    if let Err(detach) = run(
        system_command("hdiutil").arg("detach").arg(&mount),
        "disk image detachment",
    ) {
        // Do not recurse into a volume that remains mounted.
        let scratch = scratch.keep();
        return Err(format!(
            "{detach}; temporary mount left at {}",
            scratch.display()
        ));
    }
    copy?;

    let version = verify_installed(staged_app)?;
    verify_signature(staged_app, "=notarized", true, true)?;
    run(
        system_command("spctl")
            .args(["--assess", "--type", "execute"])
            .arg(staged_app),
        "application assessment",
    )?;
    if version != asset.version {
        return Err("the copied Desktop reports an unexpected version".into());
    }
    Ok(())
}

pub(super) fn open(
    path: &Path,
    _: Option<&str>,
    project: &ProjectManifestOverride,
) -> Result<(), String> {
    verify_installed(path)?;
    let running = running_applications()?;
    if !running.is_empty() {
        if !matches!(project, ProjectManifestOverride::Explicit(_))
            && let Some(pid) = super::desktop_lock_owner()
            && let Some((_, running_path)) =
                running.iter().find(|(running_pid, _)| *running_pid == pid)
            && let (Ok(running), Ok(requested)) =
                (fs::canonicalize(running_path), fs::canonicalize(path))
            && running == requested
        {
            return activate(pid, running_path);
        }
        return Err("UPeg Desktop is already running. Quit it before opening Desktop with the requested settings".into());
    }
    let mut command = system_command("open");
    let mut declaration = OsString::from(format!("{PROJECT_MANIFEST_PATH_ENV}="));
    declaration.push(super::project_value(project));
    command.arg("--env").arg(declaration);
    if let Some(value) = std::env::var_os("HOME") {
        let mut argument = OsString::from("HOME=");
        argument.push(value);
        command.arg("--env").arg(argument);
    }
    if let Some(value) = std::env::var_os("UPEG_HOME") {
        let mut argument = OsString::from("UPEG_HOME=");
        let cwd = std::env::current_dir().map_err(|error| error.to_string())?;
        argument.push(cwd.join(value));
        command.arg("--env").arg(argument);
    }
    run(command.arg(path), "opening UPeg Desktop")
}

fn running_applications() -> Result<Vec<(u32, PathBuf)>, String> {
    let script = format!(
        "ObjC.import('AppKit');
const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier('{BUNDLE_ID}');
const result = [];
for (let i = 0; i < apps.count; ++i) {{
    const app = apps.objectAtIndex(i);
    result.push([app.processIdentifier, app.bundleURL.isNil() ? '' : ObjC.unwrap(app.bundleURL.path)]);
}}
JSON.stringify(result);"
    );
    serde_json::from_slice(&appkit(&script)?)
        .map_err(|error| format!("invalid macOS application state: {error}"))
}

fn activate(pid: u32, path: &Path) -> Result<(), String> {
    let path = path
        .to_str()
        .ok_or("cannot recognize the running bundle path")?;
    let path = serde_json::to_string(path).map_err(|error| error.to_string())?;
    let script = format!(
        "ObjC.import('AppKit');
const app = $.NSRunningApplication.runningApplicationWithProcessIdentifier({pid});
if (app.isNil() || app.bundleURL.isNil() || ObjC.unwrap(app.bundleIdentifier) !== '{BUNDLE_ID}' ||
    ObjC.unwrap(app.bundleURL.path) !== {path}) throw Error('the running Desktop changed');
if (app.hidden) app.unhide;
if (!app.activateWithOptions(2)) throw Error('could not activate the running Desktop');"
    );
    appkit(&script).map(|_| ())
}

fn run(command: &mut std::process::Command, operation: &str) -> Result<(), String> {
    let output = command
        .stdin(Stdio::null())
        .output()
        .map_err(|error| format!("{operation}: {error}"))?;
    if !output.status.success() {
        let details = String::from_utf8_lossy(&output.stderr);
        return Err(format!("{operation} failed: {}", details.trim()));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(all(target_os = "macos", target_arch = "aarch64"))]
    #[test]
    #[ignore = "downloads and installs the official Desktop DMG on a disposable Apple Silicon VM"]
    fn signed_companion_smoke_installs_desktop_dmg() {
        use crate::app::cli_install::tests::signed_companion_fixture;
        use crate::app::companion_release::resolve_asset;

        let (home, version) = signed_companion_fixture("Applications");
        let target = destination().unwrap();
        assert_eq!(target, home.join("Applications").join(APP_NAME));
        preflight().unwrap();
        let initial = inspect().unwrap();
        assert_eq!(initial.state, "missing", "{initial:?}");

        let asset = resolve_asset(&version, &asset_name(&version)).unwrap();
        let cancelled = AtomicBool::new(false);
        let installed = install(&asset, &target, &cancelled).unwrap();
        assert_eq!(installed.state, "installed");
        assert_eq!(installed.path.as_deref(), Some(target.as_path()));
        assert_eq!(installed.version.as_deref(), Some(version.as_str()));

        let original = fs::symlink_metadata(&target).unwrap();
        let duplicate = install(&asset, &target, &cancelled).unwrap_err();
        assert!(
            duplicate.contains("existing Desktop installation"),
            "{duplicate}"
        );
        let unchanged = fs::symlink_metadata(&target).unwrap();
        assert_eq!(
            (unchanged.dev(), unchanged.ino()),
            (original.dev(), original.ino())
        );

        let detected = inspect().unwrap();
        assert_eq!(detected.state, "installed");
        assert_eq!(detected.path, installed.path);
        assert_eq!(detected.version, installed.version);
    }

    #[test]
    fn plist_reads_bundle_identity_and_version_and_rejects_missing_keys() {
        let root = tempfile::tempdir().unwrap();
        let app = root.path().join("공백 있는 앱.app");
        let contents = app.join("Contents");
        fs::create_dir_all(&contents).unwrap();
        let info = contents.join("Info.plist");
        fs::write(
            &info,
            r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.5pecia1.upeg</string>
<key>CFBundleShortVersionString</key><string>0.7.18</string>
</dict></plist>"#,
        ).unwrap();
        assert_eq!(
            plist(&app, PlistKey::Identifier).as_deref(),
            Some(BUNDLE_ID)
        );
        assert_eq!(plist(&app, PlistKey::Version).as_deref(), Some("0.7.18"));
        fs::write(
            &info,
            r#"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict></dict></plist>"#,
        )
        .unwrap();
        assert_eq!(plist(&app, PlistKey::Identifier), None);
        assert_eq!(plist(&app, PlistKey::Version), None);
    }

    #[test]
    fn discovery_resolves_leaf_symlinks_and_deduplicates_targets() {
        use std::os::unix::fs::symlink;

        let root = tempfile::tempdir().unwrap();
        let bundle = root.path().join("Renamed.app");
        let alias = root.path().join("upeg.app");
        fs::create_dir(&bundle).unwrap();
        symlink(&bundle, &alias).unwrap();
        let mut candidates = BTreeMap::new();
        assert!(add_candidate_with(&mut candidates, &alias, |_| true));
        assert!(add_candidate_with(&mut candidates, &bundle, |_| true));
        assert_eq!(candidates.len(), 1);
        assert_eq!(
            candidates.into_values().next().unwrap(),
            fs::canonicalize(&bundle).unwrap()
        );

        assert!(!add_candidate_with(
            &mut BTreeMap::new(),
            &alias,
            |path| path == alias
        ));
        fs::remove_dir(&bundle).unwrap();
        assert!(!add_candidate_with(&mut BTreeMap::new(), &alias, |_| true));
        fs::write(&bundle, b"not a bundle").unwrap();
        assert!(!add_candidate_with(&mut BTreeMap::new(), &alias, |_| true));
        assert!(!add_candidate_with(
            &mut BTreeMap::new(),
            &alias,
            |path| path == alias
        ));
    }

    #[test]
    fn discovery_excludes_hidden_staging_and_temporary_bundles() {
        for path in [
            "/Users/demo/Applications/.upeg-desktop.Abc/upeg.app",
            "/Volumes/UPeg/upeg.app",
            "/private/tmp/upeg.app",
            "/private/var/folders/aa/AppTranslocation/upeg.app",
        ] {
            assert!(!installation_path(Path::new(path)));
        }
        assert!(installation_path(Path::new("/Users/demo/Tools/upeg.app")));
        assert!(installation_path(Path::new("/Applications/Renamed.app")));
    }
}
