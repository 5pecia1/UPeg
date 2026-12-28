#![cfg(test)]
#![cfg(all(
    any(target_os = "linux", target_os = "macos"),
    any(target_arch = "x86_64", target_arch = "aarch64"),
))]
#![allow(clippy::unwrap_used, reason = "test fixture setup must succeed")]

use std::fs;
use std::os::unix::fs::{PermissionsExt, symlink};
use std::path::{Path, PathBuf};
use std::process::{Command, Output};

use tempfile::TempDir;

const BIN: &str = env!("CARGO_BIN_EXE_upeg");
const VERSION: &str = env!("CARGO_PKG_VERSION");
const LATEST: &str = "https://github.com/5pecia1/UPeg/releases/latest";
const TAG_URL: &str = "https://github.com/5pecia1/UPeg/releases/tag/";
const NEXT_TAG: &str = "v9999.0.0";
const ARCHIVE_TARGET: &str = "x86_64-unknown-linux-gnu";

struct Fixture {
    root: TempDir,
    home: PathBuf,
    bin: PathBuf,
}

impl Fixture {
    fn new() -> Self {
        let root = tempfile::tempdir().unwrap();
        let home = root.path().join("home");
        let bin = root.path().join("bin");
        fs::create_dir(&home).unwrap();
        fs::create_dir(&bin).unwrap();
        script(
            &bin.join("curl"),
            r#"#!/bin/sh
set -eu
[ "$1" = -q ]
for url do :; done
printf '%s
' "$url" >> "$FIXTURE/requests"
case "$url" in
    https://github.com/5pecia1/UPeg/releases/latest)
        printf '%s' "$RELEASE_URL"
        exit "${RELEASE_STATUS:-0}"
        ;;
    https://github.com/5pecia1/UPeg/releases/download/v9999.0.0/*)
        if [ -n "${BEFORE_DOWNLOAD:-}" ] && [ -f "$BEFORE_DOWNLOAD" ]; then
            mv -f "$BEFORE_DOWNLOAD" "$HOME/.local/bin/upeg"
        fi
        while [ "$1" != --output ]; do shift; done
        cp "$FIXTURE/${url##*/}" "$2"
        ;;
    *) exit 2 ;;
esac
"#,
        );
        script(
            &bin.join("uname"),
            "#!/bin/sh\ncase \"$1\" in -s) echo Linux ;; -m) echo x86_64 ;; *) exit 2 ;; esac\n",
        );
        script(&bin.join("upeg"), "#!/bin/sh\nexit 77\n");
        Self { root, home, bin }
    }

    fn destination(&self) -> PathBuf {
        self.home.join(".local/bin/upeg")
    }

    fn fake_release(&self) -> PathBuf {
        let root = self.root.path();
        let prefix = format!("upeg-{NEXT_TAG}-{ARCHIVE_TARGET}");
        let archive = format!("{prefix}.tar.gz");
        let bundle = root.join(&prefix).join("exiftool");
        fs::create_dir_all(&bundle).unwrap();
        script(
            &root.join(&prefix).join("upeg"),
            &format!("#!/bin/sh\nprintf 'upeg {}\\n'\n", &NEXT_TAG[1..]),
        );
        script(&bundle.join("exiftool"), "#!/bin/sh\nprintf '13.64\\n'\n");
        assert!(
            Command::new("tar")
                .current_dir(root)
                .args(["-czf", &archive, &prefix])
                .status()
                .unwrap()
                .success()
        );
        let checksum = Command::new("/bin/sh")
            .current_dir(root)
            .args([
                "-c",
                "if command -v sha256sum >/dev/null; then sha256sum \"$1\"; else shasum -a 256 \"$1\"; fi",
                "checksum",
                &archive,
            ])
            .output()
            .unwrap();
        assert_success(&checksum);
        let checksum_path = root.join(format!("{archive}.sha256"));
        fs::write(&checksum_path, checksum.stdout).unwrap();
        checksum_path
    }

    fn command(&self, executable: impl AsRef<Path>, release_url: &str) -> Command {
        let paths = std::env::var_os("PATH").unwrap();
        let path = std::env::join_paths(
            std::iter::once(self.bin.clone()).chain(std::env::split_paths(&paths)),
        )
        .unwrap();
        let mut command = Command::new(executable.as_ref());
        command
            .arg("self-update")
            .env("HOME", &self.home)
            .env("PATH", path)
            .env("FIXTURE", self.root.path())
            .env("RELEASE_URL", release_url);
        command
    }

    fn requests(&self) -> Vec<String> {
        fs::read_to_string(self.root.path().join("requests"))
            .unwrap()
            .lines()
            .map(str::to_owned)
            .collect()
    }
}

fn script(path: &Path, content: &str) {
    fs::write(path, content).unwrap();
    fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
}

fn assert_success(output: &Output) {
    assert!(
        output.status.success(),
        "stdout: {}\nstderr: {}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}

#[test]
fn check_mode_reports_a_new_release_without_installing_and_rejects_invalid_metadata() {
    let fixture = Fixture::new();
    let next = format!("{TAG_URL}{NEXT_TAG}");
    let output = fixture.command(BIN, &next).arg("--check").output().unwrap();
    assert_success(&output);
    assert!(String::from_utf8_lossy(&output.stdout).contains("9999.0.0 is available"));

    for unexpected in [
        format!("{TAG_URL}v9999.0.0-rc.1"),
        format!("{TAG_URL}v9999.0.0?download=1"),
        "https://example.org/5pecia1/UPeg/releases/tag/v9999.0.0".to_string(),
        format!("{TAG_URL}v09999.0.0"),
    ] {
        let output = fixture
            .command(BIN, &unexpected)
            .arg("--check")
            .output()
            .unwrap();
        assert!(!output.status.success());
        assert!(
            String::from_utf8_lossy(&output.stderr).contains("invalid public stable release URL")
        );
    }
    let failed = fixture
        .command(BIN, &next)
        .arg("--check")
        .env("RELEASE_STATUS", "22")
        .output()
        .unwrap();
    assert!(!failed.status.success());
    assert!(String::from_utf8_lossy(&failed.stderr).contains("could not check for updates"));
    assert!(!fixture.home.join(".local").exists());
    assert_eq!(fixture.requests(), [LATEST; 6]);
}

#[test]
fn current_and_older_releases_do_not_attempt_installation() {
    let fixture = Fixture::new();
    let current = VERSION.split('+').next().filter(|v| !v.contains('-'));
    for version in current.into_iter().chain(["0.0.0"]) {
        let url = format!("{TAG_URL}v{version}");
        let output = fixture.command(BIN, &url).output().unwrap();
        assert_success(&output);
        assert!(String::from_utf8_lossy(&output.stdout).contains("up to date"));
    }
    assert!(!fixture.home.join(".local").exists());
    assert_eq!(
        fixture.requests(),
        vec![LATEST; 1 + usize::from(current.is_some())]
    );
}

#[test]
fn self_update_checks_the_active_cli_and_verifies_the_download_before_publishing() {
    let fixture = Fixture::new();
    let checksum = fixture.fake_release();
    let valid_checksum = fs::read(&checksum).unwrap();
    let url = format!("{TAG_URL}{NEXT_TAG}");
    let destination = fixture.destination();
    let bindir = destination.parent().unwrap();
    let old_release = bindir.join(".upeg-cli.old/upeg");
    fs::create_dir_all(old_release.parent().unwrap()).unwrap();
    fs::copy(BIN, &old_release).unwrap();
    symlink(".upeg-cli.old/upeg", &destination).unwrap();

    let output = fixture.command(BIN, &url).output().unwrap();
    assert!(!output.status.success());
    assert!(String::from_utf8_lossy(&output.stderr).contains("running CLI"));
    assert_eq!(fixture.requests(), [LATEST]);

    fs::write(&checksum, b"invalid checksum").unwrap();
    let output = fixture.command(&destination, &url).output().unwrap();
    assert!(!output.status.success());
    assert!(String::from_utf8_lossy(&output.stderr).contains("Invalid release checksum"));
    assert_eq!(
        fs::read_link(&destination).unwrap(),
        Path::new(".upeg-cli.old/upeg")
    );

    fs::write(checksum, valid_checksum).unwrap();
    let output = fixture.command(&destination, &url).output().unwrap();
    assert_success(&output);
    assert!(String::from_utf8_lossy(&output.stdout).contains("Installed UPeg v9999.0.0"));
    let new_release = fs::canonicalize(&destination).unwrap();
    assert_ne!(new_release, fs::canonicalize(&old_release).unwrap());
    assert!(old_release.is_file());
    assert!(
        new_release
            .parent()
            .unwrap()
            .join("exiftool/exiftool")
            .is_file()
    );

    let output = fixture.command(&old_release, &url).output().unwrap();
    assert!(!output.status.success());
    assert!(String::from_utf8_lossy(&output.stderr).contains("running CLI"));
    assert_eq!(fs::canonicalize(&destination).unwrap(), new_release);
    assert_eq!(
        fixture
            .requests()
            .iter()
            .filter(|url| url.contains("/download/"))
            .count(),
        4
    );
    assert!(!bindir.join(".upeg-install.lock").exists());
}

#[test]
fn replacing_the_installation_during_download_prevents_overwrite() {
    let fixture = Fixture::new();
    fixture.fake_release();
    let destination = fixture.destination();
    fs::create_dir_all(destination.parent().unwrap()).unwrap();
    fs::copy(BIN, &destination).unwrap();
    let replacement = fixture.root.path().join("newer-upeg");
    let replacement_bytes = "#!/bin/sh\nprintf 'upeg 10000.0.0\\n'\n";
    script(&replacement, replacement_bytes);

    let output = fixture
        .command(&destination, &format!("{TAG_URL}{NEXT_TAG}"))
        .env("BEFORE_DOWNLOAD", replacement)
        .output()
        .unwrap();
    assert!(!output.status.success());
    assert_eq!(fs::read_to_string(&destination).unwrap(), replacement_bytes);
    assert!(
        !destination
            .parent()
            .unwrap()
            .join(".upeg-install.lock")
            .exists()
    );
}
