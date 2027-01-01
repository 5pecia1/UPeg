use std::fs;
use std::io::{self, Read, Seek, Write};
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::os::unix::process::CommandExt as _;
use std::process::{Command, Stdio};
use std::sync::atomic::AtomicBool;
use std::time::{Duration, Instant};

use serde::Deserialize;
use upeg_sources::project::{PROJECT_MANIFEST_PATH_ENV, ProjectManifestOverride};

use super::super::companion_release::{
    download_asset_cancellable, lock_install_directory, resolve_asset_cancellable, sha256_reader,
    stable_version, system_command, valid_digest, verify_asset_checksum,
};
use super::{DesktopStatus, Path, PathBuf, ReleaseAsset, check_cancelled, home, publish};

const APPIMAGE: &str = "upeg.AppImage";
const MANAGED_DIR: &str = "upeg-desktop";
const RECEIPT: &str = "installed.json";
const RECEIPT_SCHEMA: &str = "upeg-desktop-appimage/v1";
const MENU_FILE: &str = "io.github._5pecia1.upeg.desktop";
const MENU_TEMPLATE: &str =
    include_str!("../../../../packaging/linux/io.github._5pecia1.upeg.desktop");
const MENU_ICON: &[u8] = include_bytes!("../../../../flutter_app/web/icons/Icon-512.png");
const REQUIRE_NEW_INSTANCE: &str = "UPEG_REQUIRE_NEW_DESKTOP_INSTANCE";
const INSTANCE_BUSY_EXIT: i32 = 75;
const PROJECT_LAUNCH_TIMEOUT: Duration = Duration::from_secs(30);
const INSTANCE_BUSY: &str =
    "UPeg Desktop is already running. Quit it before opening the selected project";
const ACTIVATION_UNCONFIRMED: &str = "Could not confirm that UPeg Desktop opened the selected project. Check the current Desktop window to see which project is open";

#[derive(Deserialize, serde::Serialize, PartialEq, Eq)]
struct ManagedImage {
    schema: String,
    version: String,
    sha256: String,
}

fn xdg_data() -> Result<PathBuf, String> {
    match std::env::var_os("XDG_DATA_HOME").map(PathBuf::from) {
        Some(path) if path.is_absolute() => Ok(path),
        _ => Ok(home()?.join(".local/share")),
    }
}

pub(super) fn destination() -> Result<PathBuf, String> {
    Ok(xdg_data()?.join(MANAGED_DIR).join(APPIMAGE))
}

pub(super) fn asset_name(version: &str) -> String {
    format!("upeg-v{version}-x86_64.AppImage")
}

pub(super) fn inspect() -> Result<DesktopStatus, String> {
    let appimage = destination()?;
    let parent = appimage.parent().ok_or("missing AppImage directory")?;
    let installed = package_installation()?;
    let managed = match fs::symlink_metadata(parent) {
        Ok(metadata) => {
            if !metadata.is_dir() || metadata.uid() != user_id() {
                return Ok(conflict(parent));
            }
            match read_managed(parent, &appimage) {
                Ok(desktop) => Some(desktop),
                Err(_) if installed.is_none() && repairable(&appimage).is_ok() => {
                    return Ok(DesktopStatus::unavailable(
                        "unavailable",
                        format!(
                            "the managed AppImage at {} does not match its receipt. If Desktop updated it, run upeg desktop --repair VERSION with the version Desktop installed",
                            appimage.display()
                        ),
                    ));
                }
                Err(_) => return Ok(conflict(parent)),
            }
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => None,
        Err(error) => return Err(error.to_string()),
    };
    match (installed, managed) {
        (Some(package), Some(_)) => Ok(DesktopStatus::unavailable(
            "unavailable",
            format!(
                "found both the system installation at {} and the AppImage at {}",
                package
                    .path
                    .as_deref()
                    .map_or_else(String::new, |p| p.display().to_string()),
                appimage.display()
            ),
        )),
        (Some(desktop), None) | (None, Some(desktop)) => Ok(desktop),
        (None, None) => Ok(DesktopStatus::missing()),
    }
}

fn conflict(path: &Path) -> DesktopStatus {
    DesktopStatus::unavailable(
        "unavailable",
        format!(
            "could not verify the existing installation at {}; use its original installer",
            path.display()
        ),
    )
}

fn user_id() -> u32 {
    rustix::process::getuid().as_raw()
}

fn open_file(path: &Path) -> Result<fs::File, String> {
    use rustix::fs::{Mode, OFlags, open};
    open(
        path,
        OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
        Mode::empty(),
    )
    .map(fs::File::from)
    .map_err(|error| error.to_string())
}

fn image(path: &Path) -> Result<fs::File, String> {
    let mut file = open_file(path)?;
    let metadata = file.metadata().map_err(|error| error.to_string())?;
    if !metadata.is_file()
        || metadata.uid() != user_id()
        || metadata.nlink() != 1
        || metadata.permissions().mode() & 0o500 != 0o500
    {
        return Err("expected a user-owned, executable AppImage".into());
    }
    let mut header = [0; 11];
    file.read_exact(&mut header)
        .map_err(|error| error.to_string())?;
    if &header[..4] != b"\x7fELF" || &header[8..] != b"AI\x02" {
        return Err("expected a type 2 AppImage".into());
    }
    file.rewind().map_err(|error| error.to_string())?;
    Ok(file)
}

fn read_managed(parent: &Path, path: &Path) -> Result<DesktopStatus, String> {
    let anchor = read_receipt(&parent.join(RECEIPT))?;
    let digest = sha256_reader(image(path)?)?;
    let receipt = if anchor.sha256 == digest {
        anchor
    } else {
        read_receipt(&parent.join(format!("installed-{digest}.json")))?
    };
    if digest != receipt.sha256 {
        return Err("the AppImage does not match the installation receipt".into());
    }
    Ok(DesktopStatus::installed(
        path.to_path_buf(),
        "appimage",
        Some(receipt.version),
    ))
}

fn read_receipt(path: &Path) -> Result<ManagedImage, String> {
    let file = open_file(path)?;
    let meta = file.metadata().map_err(|error| error.to_string())?;
    if !meta.is_file() || meta.uid() != user_id() || meta.len() > 4096 {
        return Err("invalid AppImage installation receipt".into());
    }
    let mut bytes = Vec::new();
    file.take(4097)
        .read_to_end(&mut bytes)
        .map_err(|error| error.to_string())?;
    let receipt: ManagedImage =
        serde_json::from_slice(&bytes).map_err(|error| error.to_string())?;
    if bytes.len() > 4096
        || receipt.schema != RECEIPT_SCHEMA
        || !stable_version(&receipt.version)
        || !valid_digest(&receipt.sha256, 64)
    {
        return Err("invalid AppImage installation receipt".into());
    }
    Ok(receipt)
}

fn repairable(path: &Path) -> Result<(&Path, fs::File), String> {
    let parent = path.parent().ok_or("missing AppImage directory")?;
    let meta = fs::symlink_metadata(parent).map_err(|error| error.to_string())?;
    if !meta.is_dir() || meta.uid() != user_id() {
        return Err("expected a user-owned managed AppImage directory".into());
    }
    read_receipt(&parent.join(RECEIPT))?;
    Ok((parent, image(path)?))
}

pub(super) fn repair_candidate() -> Result<PathBuf, String> {
    if package_installation()?.is_some() {
        return Err("a system Desktop installation already exists".into());
    }
    let path = destination()?;
    repairable(&path)?;
    if let Ok(desktop) = read_managed(path.parent().ok_or("missing AppImage directory")?, &path) {
        return Err(format!(
            "the AppImage receipt is already valid. {}",
            desktop.render(false).unwrap_or_default().trim()
        ));
    }
    Ok(path)
}

pub(super) fn repair(path: &Path, version: &str, cancelled: &AtomicBool) -> Result<(), String> {
    let asset = resolve_asset_cancellable(version, &asset_name(version), cancelled)?;
    verify_asset_checksum(&asset, cancelled)?;
    if repair_candidate()? != path {
        return Err("the managed AppImage path changed".into());
    }
    restore_receipt(path, &asset, cancelled)
}

fn restore_receipt(
    path: &Path,
    asset: &ReleaseAsset,
    cancelled: &AtomicBool,
) -> Result<(), String> {
    let (parent, file) = repairable(path)?;
    let metadata = file.metadata().map_err(|error| error.to_string())?;
    if asset.name != asset_name(&asset.version)
        || metadata.len() != asset.bytes
        || sha256_reader(file)? != asset.sha256
    {
        return Err(format!(
            "the installed AppImage does not match official v{}. Check the version in Desktop, or use the original installer",
            asset.version
        ));
    }
    let receipt = receipt_for(asset);
    let target = parent.join(format!("installed-{}.json", asset.sha256));
    let mut temp = tempfile::NamedTempFile::new_in(parent).map_err(|error| error.to_string())?;
    serde_json::to_writer(&mut temp, &receipt).map_err(|error| error.to_string())?;
    temp.flush()
        .and_then(|()| temp.as_file().sync_all())
        .map_err(|error| error.to_string())?;
    check_cancelled(cancelled)?;
    let (_, current) = repairable(path)?;
    let current = current.metadata().map_err(|error| error.to_string())?;
    if (
        metadata.dev(),
        metadata.ino(),
        metadata.ctime(),
        metadata.ctime_nsec(),
    ) != (
        current.dev(),
        current.ino(),
        current.ctime(),
        current.ctime_nsec(),
    ) {
        return Err("the managed AppImage changed during verification".into());
    }
    match temp.persist_noclobber(&target) {
        Ok(_) => Ok(()),
        Err(error)
            if error.error.kind() == io::ErrorKind::AlreadyExists
                && read_receipt(&target).is_ok_and(|existing| existing == receipt) =>
        {
            Ok(())
        }
        Err(error) => Err(format!(
            "could not restore the installation receipt: {}",
            error.error
        )),
    }
}

fn receipt_for(asset: &ReleaseAsset) -> ManagedImage {
    ManagedImage {
        schema: RECEIPT_SCHEMA.into(),
        version: asset.version.clone(),
        sha256: asset.sha256.clone(),
    }
}

fn package_installation() -> Result<Option<DesktopStatus>, String> {
    let binary = PathBuf::from("/opt/upeg/upeg");
    let launcher = Path::new("/usr/bin/upeg-app");
    match fs::symlink_metadata(&binary) {
        Ok(metadata)
            if metadata.is_file()
                && metadata.uid() == 0
                && metadata.permissions().mode() & 0o022 == 0
                && metadata.permissions().mode() & 0o111 != 0 => {}
        Ok(_) => return Ok(Some(conflict(&binary))),
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            return Ok(fs::symlink_metadata(launcher)
                .is_ok()
                .then(|| conflict(launcher)));
        }
        Err(error) => return Err(error.to_string()),
    }
    let format = if tool_output("dpkg-query", &["-S", "/opt/upeg/upeg"]).as_deref()
        == Some("upeg: /opt/upeg/upeg")
    {
        Some((
            "deb",
            tool_output("dpkg-query", &["-W", "-f=${Version}", "upeg"]),
        ))
    } else if tool_output("rpm", &["-qf", "--qf", "%{NAME}", "/opt/upeg/upeg"]).as_deref()
        == Some("upeg")
    {
        Some((
            "rpm",
            tool_output("rpm", &["-qf", "--qf", "%{VERSION}", "/opt/upeg/upeg"]),
        ))
    } else {
        None
    };
    Ok(Some(match format {
        Some((source, version)) => DesktopStatus::installed(binary, source, version),
        None => conflict(&binary),
    }))
}

fn tool_output(tool: &str, args: &[&str]) -> Option<String> {
    let output = system_command(tool).args(args).output().ok()?;
    output
        .status
        .success()
        .then(|| String::from_utf8_lossy(&output.stdout).trim().to_owned())
}

pub(super) fn preflight() -> Result<(), String> {
    if !Path::new("/dev/fuse").exists() {
        return Err(format!(
            "AppImage needs FUSE on this system. Install the official DEB or RPM, or follow the AppImage extraction instructions: {}",
            super::RELEASES
        ));
    }
    if user_id() == 0 {
        return Err("install the user AppImage from your regular desktop account".into());
    }
    if let Some(cache) = tool_output("ldconfig", &["-p"])
        && ["libgtk-3.so.0", "libwebkit2gtk-4.1.so.0"]
            .iter()
            .any(|library| {
                !cache
                    .lines()
                    .any(|line| line.split_whitespace().next() == Some(*library))
            })
    {
        return Err(format!(
            "install GTK 3 and WebKitGTK 4.1, or use the official DEB or RPM to resolve dependencies: {}",
            super::RELEASES
        ));
    }
    Ok(())
}

pub(super) fn install(
    asset: &ReleaseAsset,
    target: &Path,
    cancelled: &AtomicBool,
) -> Result<DesktopStatus, String> {
    let installation = target.parent().ok_or("missing AppImage directory")?;
    let data = installation.parent().ok_or("missing XDG data directory")?;
    check_cancelled(cancelled)?;
    let lock = lock_install_directory(data)
        .map_err(|error| format!("could not lock {}: {error}", data.display()))?;
    if inspect()?.state != "missing" {
        return Err("an existing Desktop installation appeared before downloading".into());
    }
    let stage = tempfile::Builder::new()
        .prefix(".upeg-desktop.")
        .tempdir_in(lock.path())
        .map_err(|error| error.to_string())?;
    let appimage = stage.path().join(APPIMAGE);
    download_asset_cancellable(asset, &appimage, cancelled)?;
    fs::set_permissions(&appimage, fs::Permissions::from_mode(0o700))
        .map_err(|error| error.to_string())?;
    image(&appimage)?;
    let receipt = serde_json::to_vec(&receipt_for(asset)).map_err(|error| error.to_string())?;
    fs::write(stage.path().join(RECEIPT), receipt).map_err(|error| error.to_string())?;
    check_cancelled(cancelled)?;
    if inspect()?.state != "missing" {
        return Err("an existing Desktop installation appeared while downloading".into());
    }
    // Publish the image and its receipt as one directory, without clobbering
    // an installation created by another process after the check.
    let name = installation
        .file_name()
        .ok_or("missing AppImage directory")?;
    lock.recheck(data).map_err(|error| error.to_string())?;
    publish(stage.path(), &lock.path().join(name))?;
    Ok(DesktopStatus::installed(
        target.to_path_buf(),
        "appimage",
        Some(asset.version.clone()),
    ))
}

fn menu_entry(path: &Path) -> Result<String, String> {
    let path = path
        .to_str()
        .filter(|path| !path.chars().any(char::is_control))
        .ok_or("the application path cannot be represented in the desktop menu")?;
    let mut exec = String::new();
    for character in path.chars() {
        match character {
            '\\' => exec.push_str("\\\\\\\\"),
            '"' | '`' | '$' => {
                exec.push_str("\\\\");
                exec.push(character);
            }
            '%' => exec.push_str("%%"),
            other => exec.push(other),
        }
    }
    // GLib checks that the first word is executable before expanding %%.
    // Pass paths containing % as arguments to a fixed shell command.
    let command = if path.contains('%') {
        format!(r#"Exec=/bin/sh -c "exec \\"\\$@\\"" upeg "{exec}" %u"#)
    } else {
        format!("Exec=\"{exec}\" %u")
    };
    Ok(MENU_TEMPLATE.replacen("Exec=upeg %u", &command, 1))
}

fn install_menu(data: &Path, path: &Path) -> Result<(), String> {
    let content = menu_entry(path)?;
    let applications = data.join("applications");
    fs::create_dir_all(&applications).map_err(|error| error.to_string())?;
    let menu_path = applications.join(MENU_FILE);
    match fs::symlink_metadata(&menu_path) {
        Ok(meta)
            if meta.is_file()
                && meta.uid() == user_id()
                && meta.len() == content.len() as u64
                && fs::read_to_string(&menu_path).is_ok_and(|current| current == content) =>
        {
            return install_icon(data);
        }
        Ok(_) => {
            return Err(format!(
                "an application menu entry already exists at {}",
                menu_path.display()
            ));
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => {}
        Err(error) => return Err(error.to_string()),
    }
    install_icon(data)?;
    publish_menu_file(&applications, &menu_path, content.as_bytes())
}

fn install_icon(data: &Path) -> Result<(), String> {
    let icons = data.join("icons/hicolor/512x512/apps");
    let path = icons.join("upeg.png");
    match fs::symlink_metadata(&path) {
        Ok(_) => Ok(()),
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            fs::create_dir_all(&icons).map_err(|error| error.to_string())?;
            publish_menu_file(&icons, &path, MENU_ICON)
        }
        Err(error) => Err(error.to_string()),
    }
}

fn publish_menu_file(directory: &Path, destination: &Path, bytes: &[u8]) -> Result<(), String> {
    let mut temp = tempfile::NamedTempFile::new_in(directory).map_err(|error| error.to_string())?;
    temp.write_all(bytes).map_err(|error| error.to_string())?;
    publish(temp.path(), destination)
}

pub(super) fn open(
    path: &Path,
    kind: Option<&str>,
    project: &ProjectManifestOverride,
) -> Result<(), String> {
    // Recheck identity after any interactive step, before starting a process.
    let desktop = inspect()?;
    if desktop.path.as_deref() != Some(path) || desktop.source != kind {
        return Err("the Desktop installation changed".into());
    }
    if kind == Some("appimage")
        && let Err(reason) = xdg_data().and_then(|data| install_menu(&data, path))
    {
        use std::io::Write as _;
        let _ = writeln!(
            io::stderr().lock(),
            "UPeg Desktop is installed; could not add it to the application menu: {reason}"
        );
    }
    start(path, project)
}

pub(super) fn validate_external(path: &Path) -> Result<(), String> {
    image(path).map(drop)
}

pub(super) fn open_external(path: &Path, project: &ProjectManifestOverride) -> Result<(), String> {
    image(path)?;
    start(path, project)
}

fn start(path: &Path, project: &ProjectManifestOverride) -> Result<(), String> {
    launch(
        &mut Command::new(path),
        project,
        super::desktop_lock_owner,
        PROJECT_LAUNCH_TIMEOUT,
    )
}

fn launch(
    command: &mut Command,
    project: &ProjectManifestOverride,
    lock_owner: impl Fn() -> Option<u32>,
    project_timeout: Duration,
) -> Result<(), String> {
    let require_new_instance = matches!(project, ProjectManifestOverride::Explicit(_));
    let previous_lock_owner = require_new_instance.then(&lock_owner).flatten();
    if previous_lock_owner.is_some_and(crate::pid_alive) {
        return Err(INSTANCE_BUSY.into());
    }

    if require_new_instance {
        command.env(REQUIRE_NEW_INSTANCE, "1");
    } else {
        command.env_remove(REQUIRE_NEW_INSTANCE);
    }
    let mut child = command
        // Keep Desktop alive if the terminal that requested it closes.
        .process_group(0)
        .env(PROJECT_MANIFEST_PATH_ENV, super::project_value(project))
        .env_remove("LD_PRELOAD")
        .env_remove("LD_LIBRARY_PATH")
        .env_remove("APPIMAGE")
        .env_remove("APPDIR")
        .env_remove("ARGV0")
        .env_remove("OWD")
        .env_remove("UPEG_APPIMAGE_LAUNCH")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|error| error.to_string())?;
    let timeout = if require_new_instance {
        project_timeout
    } else {
        Duration::from_millis(150)
    };
    let deadline = Instant::now() + timeout;
    loop {
        let status = child.try_wait().map_err(|error| error.to_string())?;
        if let Some(status) = status
            && !status.success()
        {
            if require_new_instance && status.code() == Some(INSTANCE_BUSY_EXIT) {
                return Err(INSTANCE_BUSY.into());
            }
            return Err(format!("the desktop executable exited with {status}"));
        }
        if require_new_instance
            && status.is_none()
            && let Some(pid) = lock_owner()
            && Some(pid) != previous_lock_owner
            && (pid == child.id() || is_appimage_child(pid, child.id()))
        {
            return Ok(());
        }
        if status.is_some() || Instant::now() >= deadline {
            return if require_new_instance {
                Err(ACTIVATION_UNCONFIRMED.into())
            } else {
                Ok(())
            };
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

fn is_appimage_child(pid: u32, appimage_pid: u32) -> bool {
    // The mount/extract runtime may wait for the runner as a direct child.
    // Check parent and process group together, using one procfs snapshot.
    let Ok(stat) = fs::read_to_string(format!("/proc/{pid}/stat")) else {
        return false;
    };
    // The command name in parentheses may contain spaces and parentheses.
    let Some((_, fields)) = stat.rsplit_once(") ") else {
        return false;
    };
    let mut fields = fields.split_ascii_whitespace();
    let state = fields.next();
    let parent = fields.next().and_then(|field| field.parse().ok());
    let group = fields.next().and_then(|field| field.parse().ok());
    !matches!(state, None | Some("Z" | "X"))
        && parent == Some(appimage_pid)
        && group == Some(appimage_pid)
}

#[cfg(test)]
mod tests {
    use super::*;

    const TEST_PROJECT_TIMEOUT: Duration = Duration::from_secs(2);

    fn shell_script(path: &Path) -> Command {
        let mut command = Command::new("/bin/sh");
        command.arg(path);
        command
    }

    #[test]
    fn launch_reports_delayed_project_refusal_and_allows_reactivation() {
        let data = tempfile::tempdir().unwrap();
        let image = data.path().join(APPIMAGE);
        fs::write(
            &image,
            r#"#!/bin/sh
if [ "$UPEG_REQUIRE_NEW_DESKTOP_INSTANCE" = 1 ]; then
    sleep 0.4
    exit 75
fi
exit 0
"#,
        )
        .unwrap();
        let project = ProjectManifestOverride::Explicit(data.path().join("project.toml"));
        assert_eq!(
            launch(
                &mut shell_script(&image),
                &project,
                || None,
                TEST_PROJECT_TIMEOUT
            ),
            Err(INSTANCE_BUSY.into())
        );
        launch(
            &mut shell_script(&image),
            &ProjectManifestOverride::Detect,
            || None,
            TEST_PROJECT_TIMEOUT,
        )
        .unwrap();
    }

    #[test]
    fn project_launch_accepts_a_lock_from_the_runner_or_its_appimage_child() {
        for wrapped in [false, true] {
            let data = tempfile::tempdir().unwrap();
            let runner = data.path().join("runner");
            let image = data.path().join(APPIMAGE);
            let lock = data.path().join("desktop.lock");
            fs::write(
                &runner,
                r#"#!/bin/sh
printf '%s\n' "$$" > "$UPEG_PROJECT_MANIFEST_PATH"
sleep 0.5
"#,
            )
            .unwrap();
            fs::write(
                &image,
                if wrapped {
                    "#!/bin/sh\n/bin/sh \"$(dirname \"$0\")/runner\" &\nwait\n"
                } else {
                    "#!/bin/sh\nexec /bin/sh \"$(dirname \"$0\")/runner\"\n"
                },
            )
            .unwrap();

            let project = ProjectManifestOverride::Explicit(lock.clone());
            launch(
                &mut shell_script(&image),
                &project,
                || fs::read_to_string(&lock).ok()?.trim().parse().ok(),
                TEST_PROJECT_TIMEOUT,
            )
            .unwrap();
        }
    }

    #[test]
    fn project_launch_requires_confirmation_even_if_the_executable_exits_cleanly() {
        let data = tempfile::tempdir().unwrap();
        let image = data.path().join(APPIMAGE);
        fs::write(&image, "#!/bin/sh\nexit 0\n").unwrap();
        let project = ProjectManifestOverride::Explicit(data.path().join("project.toml"));

        assert_eq!(
            launch(
                &mut shell_script(&image),
                &project,
                || None,
                TEST_PROJECT_TIMEOUT
            ),
            Err(ACTIVATION_UNCONFIRMED.into())
        );
    }

    #[test]
    fn project_launch_times_out_with_an_unrelated_lock() {
        let data = tempfile::tempdir().unwrap();
        let image = data.path().join(APPIMAGE);
        let lock = data.path().join("desktop.lock");
        fs::write(
            &image,
            r#"#!/bin/sh
printf '%s\n' "$PPID" > "$UPEG_PROJECT_MANIFEST_PATH"
sleep 0.5
exit 75
"#,
        )
        .unwrap();
        let project = ProjectManifestOverride::Explicit(lock.clone());

        assert_eq!(
            launch(
                &mut shell_script(&image),
                &project,
                || fs::read_to_string(&lock).ok()?.trim().parse().ok(),
                Duration::from_millis(100),
            ),
            Err(ACTIVATION_UNCONFIRMED.into())
        );
    }

    #[test]
    fn application_menu_uses_package_metadata_and_quotes_its_executable() {
        let path = Path::new(r#"/tmp/UPeg path %u "quotes" \backslash $HOME `tick`/upeg.AppImage"#);
        let menu = menu_entry(path).expect("desktop entry");
        assert!(menu.lines().any(|line| line == concat!(
            r#"Exec=/bin/sh -c "exec \\"\\$@\\"" upeg "#,
            r#""/tmp/UPeg path %%u \\"quotes\\" \\\\backslash \\$HOME \\`tick\\`/upeg.AppImage" %u"#
        )));
        let direct = menu_entry(Path::new("/tmp/UPeg path/upeg.AppImage")).unwrap();
        assert!(direct.contains("Exec=\"/tmp/UPeg path/upeg.AppImage\" %u\n"));
        assert!(menu.contains("StartupWMClass=io.github._5pecia1.upeg\n"));
        assert!(menu.contains("StartupNotify=true\n"));
        assert!(menu.contains("MimeType=x-scheme-handler/upeg;\n"));
        assert!(menu.contains("Icon=upeg\n"));
        assert!(menu.contains("Name=upeg\n"));
    }

    #[test]
    fn application_menu_preserves_user_entries_and_recovers_after_a_conflict() {
        let data = tempfile::tempdir().unwrap();
        let image = data.path().join(MANAGED_DIR).join(APPIMAGE);
        let applications = data.path().join("applications");
        let installed_menu = applications.join(MENU_FILE);
        let external_menu = data.path().join("custom.desktop");
        let icon = data.path().join("icons/hicolor/512x512/apps/upeg.png");
        fs::create_dir(&applications).unwrap();
        fs::write(&external_menu, "user menu").unwrap();
        std::os::unix::fs::symlink(&external_menu, &installed_menu).unwrap();

        assert!(install_menu(data.path(), &image).is_err());
        assert_eq!(fs::read_link(&installed_menu).unwrap(), external_menu);
        assert_eq!(fs::read_to_string(&external_menu).unwrap(), "user menu");
        assert!(!icon.exists());

        fs::remove_file(&installed_menu).unwrap();
        install_menu(data.path(), &image).unwrap();
        assert_eq!(fs::read(&icon).unwrap(), MENU_ICON);
        assert_eq!(
            fs::read_to_string(&installed_menu).unwrap(),
            menu_entry(&image).unwrap()
        );

        fs::write(&icon, "user icon").unwrap();
        install_menu(data.path(), &image).unwrap();
        assert_eq!(fs::read_to_string(&icon).unwrap(), "user icon");
    }

    #[test]
    fn another_approved_install_stops_before_the_asset_download() {
        let data = tempfile::tempdir().unwrap();
        let target = data.path().join(MANAGED_DIR).join(APPIMAGE);
        let competing_install = fs::File::open(data.path()).unwrap();
        competing_install.try_lock().unwrap();
        let asset = ReleaseAsset {
            version: "invalid".into(),
            name: String::new(),
            bytes: 0,
            sha256: String::new(),
        };
        let error = install(&asset, &target, &AtomicBool::new(false)).unwrap_err();
        assert!(error.contains("another companion installation"), "{error}");
        assert_eq!(fs::read_dir(data.path()).unwrap().count(), 0);
    }

    #[test]
    fn legacy_update_can_restore_a_receipt_without_changing_either_image() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join(APPIMAGE);
        let old = b"\x7fELF\x02\x01\x01\x00AI\x02old";
        let new = b"\x7fELF\x02\x01\x01\x00AI\x02new";
        fs::write(&path, old).unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o700)).unwrap();
        let anchor = serde_json::to_vec(&ManagedImage {
            schema: RECEIPT_SCHEMA.into(),
            version: "0.7.18".into(),
            sha256: sha256_reader(&old[..]).unwrap(),
        })
        .unwrap();
        let anchor_path = dir.path().join(RECEIPT);
        fs::write(&anchor_path, &anchor).unwrap();
        fs::write(&path, new).unwrap();
        let asset = ReleaseAsset {
            version: "0.7.19".into(),
            name: asset_name("0.7.19"),
            bytes: new.len() as u64,
            sha256: sha256_reader(&new[..]).unwrap(),
        };
        let target = dir.path().join(format!("installed-{}.json", asset.sha256));
        assert!(read_managed(dir.path(), &path).is_err());

        for bad_asset in [
            ReleaseAsset {
                bytes: asset.bytes + 1,
                ..asset.clone()
            },
            ReleaseAsset {
                name: asset_name("0.7.18"),
                ..asset.clone()
            },
            ReleaseAsset {
                sha256: sha256_reader(&old[..]).unwrap(),
                ..asset.clone()
            },
        ] {
            assert!(restore_receipt(&path, &bad_asset, &AtomicBool::new(false)).is_err());
            assert!(!target.exists());
        }
        assert!(restore_receipt(&path, &asset, &AtomicBool::new(true)).is_err());
        assert!(!target.exists());
        fs::remove_file(&anchor_path).unwrap();
        assert!(restore_receipt(&path, &asset, &AtomicBool::new(false)).is_err());
        assert!(!target.exists());
        fs::write(&anchor_path, &anchor).unwrap();

        restore_receipt(&path, &asset, &AtomicBool::new(false)).unwrap();
        assert_eq!(fs::read(&path).unwrap(), new);
        assert_eq!(fs::read(&anchor_path).unwrap(), anchor);
        assert_eq!(
            read_managed(dir.path(), &path).unwrap().version.as_deref(),
            Some("0.7.19")
        );
        fs::write(&path, old).unwrap();
        assert_eq!(
            read_managed(dir.path(), &path).unwrap().version.as_deref(),
            Some("0.7.18")
        );
    }
}
