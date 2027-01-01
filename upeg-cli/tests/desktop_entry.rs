#![allow(
    clippy::expect_used,
    clippy::tests_outside_test_module,
    reason = "integration fixture failures require context"
)]

use std::process::Command;

#[test]
fn desktop_check_reports_local_state_without_booting_the_toolbox() {
    let home = tempfile::tempdir().expect("temporary home");
    let output = Command::new(env!("CARGO_BIN_EXE_upeg"))
        .args(["desktop", "--check", "--json"])
        .env("HOME", home.path())
        .env("XDG_DATA_HOME", home.path().join("data"))
        .env("UPEG_HOME", home.path().join("unopened-store"))
        .output()
        .expect("run desktop check");
    assert!(output.status.success(), "{output:?}");
    let status: serde_json::Value =
        serde_json::from_slice(&output.stdout).expect("desktop status JSON");
    assert!(status["state"].is_string(), "{status}");
    assert!(status.get("path").is_some(), "{status}");
    assert!(!home.path().join("unopened-store").exists());
}

#[test]
fn noninteractive_desktop_never_installs_or_launches() {
    let home = tempfile::tempdir().expect("temporary home");
    let data = home.path().join("data");
    let output = Command::new(env!("CARGO_BIN_EXE_upeg"))
        .arg("desktop")
        .env("HOME", home.path())
        .env("XDG_DATA_HOME", &data)
        .env("SSH_CONNECTION", "test")
        .output()
        .expect("run desktop in a pipe");
    assert!(!output.status.success(), "{output:?}");
    assert!(!data.join("upeg-desktop").exists());
    assert!(
        String::from_utf8_lossy(&output.stderr).contains("desktop"),
        "{output:?}"
    );
}

#[test]
fn desktop_help_on_clean_home_does_not_create_a_store() {
    let home = tempfile::tempdir().expect("temporary home");
    let output = Command::new(env!("CARGO_BIN_EXE_upeg"))
        .args(["desktop", "--help"])
        .current_dir(home.path())
        .env("HOME", home.path())
        .env("UPEG_HOME", home.path().join("unopened-store"))
        .output()
        .expect("desktop help");
    assert!(output.status.success(), "{output:?}");
    assert!(String::from_utf8_lossy(&output.stdout).contains("upeg desktop --check"));
    assert!(!home.path().join("unopened-store").exists());
}

#[test]
fn desktop_options_are_validated_before_loading_tools() {
    let home = tempfile::tempdir().expect("temporary home");
    let missing = home.path().join("missing-directory");
    let missing = missing.to_str().expect("UTF-8 path");
    for (args, code, diagnostic) in [
        (&["desktop", "--check", "--junk"][..], 2, "--junk"),
        (&["desktop", "--json"][..], 2, "--check"),
        (&["desktop", "--repair", "latest"][..], 2, "stable version"),
        (
            &["--working-directory", missing, "desktop", "--check"][..],
            1,
            "--working-directory",
        ),
        (
            &["desktop", "--check", "--working-directory", missing][..],
            1,
            "--working-directory",
        ),
    ] {
        let store = home.path().join("unopened-store");
        let output = Command::new(env!("CARGO_BIN_EXE_upeg"))
            .args(args)
            .current_dir(home.path())
            .env("HOME", home.path())
            .env("UPEG_HOME", &store)
            .output()
            .expect("invalid desktop arguments");
        assert_eq!(output.status.code(), Some(code), "{args:?}: {output:?}");
        assert!(
            String::from_utf8_lossy(&output.stderr).contains(diagnostic),
            "{args:?}: {output:?}"
        );
        assert!(!store.exists(), "{args:?} opened the store");
    }
}

#[test]
fn desktop_check_accepts_json_before_check() {
    let home = tempfile::tempdir().expect("temporary home");
    let output = Command::new(env!("CARGO_BIN_EXE_upeg"))
        .args(["desktop", "--json", "--check"])
        .env("HOME", home.path())
        .env("XDG_DATA_HOME", home.path())
        .env("UPEG_HOME", home.path().join("unopened-store"))
        .output()
        .expect("desktop check");
    assert!(output.status.success(), "{output:?}");
    assert!(serde_json::from_slice::<serde_json::Value>(&output.stdout).is_ok());
    assert!(!home.path().join("unopened-store").exists());
}

#[cfg(not(any(
    all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"),
    all(target_os = "macos", target_arch = "aarch64")
)))]
#[test]
fn desktop_commands_report_unsupported_platform_without_booting_tools() {
    let home = tempfile::tempdir().expect("temporary home");
    let cli = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_upeg"))
            .args(args)
            .env("HOME", home.path())
            .env("UPEG_HOME", home.path().join("unopened-store"))
            .output()
            .expect("desktop command")
    };
    let output = cli(&["desktop", "--check", "--json"]);
    assert!(output.status.success(), "{output:?}");
    let status: serde_json::Value = serde_json::from_slice(&output.stdout).expect("status JSON");
    assert_eq!(status["state"], "unsupported");
    let output = cli(&["desktop"]);
    assert_eq!(output.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&output.stderr).contains("unavailable on this platform"));
    assert!(!home.path().join("unopened-store").exists());
}

#[cfg(all(target_os = "linux", target_arch = "x86_64", target_env = "gnu"))]
#[test]
fn managed_image_must_match_an_installer_or_update_receipt() {
    use sha2::{Digest as _, Sha256};
    use std::fs;
    use std::os::unix::fs::PermissionsExt as _;

    let home = tempfile::tempdir().expect("temporary home");
    let dir = home.path().join("upeg-desktop");
    fs::create_dir(&dir).expect("desktop directory");
    let old = b"\x7fELF\x02\x01\x01\x00AI\x02\x00old";
    let new = b"\x7fELF\x02\x01\x01\x00AI\x02\x00new";
    let digest = |bytes: &[u8]| format!("{:x}", Sha256::digest(bytes));
    let receipt = |file, version, bytes| {
        fs::write(
            dir.join(file),
            serde_json::to_vec(&serde_json::json!({
                "schema": "upeg-desktop-appimage/v1", "version": version, "sha256": digest(bytes)
            }))
            .expect("receipt"),
        )
        .expect("write receipt");
    };
    let image = dir.join("upeg.AppImage");
    fs::write(&image, old).expect("old image");
    fs::set_permissions(&image, fs::Permissions::from_mode(0o700)).expect("make image executable");
    receipt("installed.json".to_string(), "0.7.17", old);
    let status = || {
        let output = Command::new(env!("CARGO_BIN_EXE_upeg"))
            .args(["desktop", "--check", "--json"])
            .env("HOME", home.path())
            .env("XDG_DATA_HOME", home.path())
            .output()
            .expect("desktop status");
        assert!(output.status.success(), "{output:?}");
        serde_json::from_slice::<serde_json::Value>(&output.stdout).expect("status JSON")
    };
    assert_eq!(status()["version"], "0.7.17");
    fs::write(&image, new).expect("modified image");
    assert_eq!(status()["state"], "unavailable");
    receipt(format!("installed-{}.json", digest(new)), "0.7.18", new);
    assert_eq!(status()["version"], "0.7.18");
    fs::write(&image, old).expect("restored image");
    assert_eq!(status()["version"], "0.7.17");
}

#[test]
fn desktop_companion_keeps_dynamic_tool_and_toolkit_help() {
    let home = tempfile::tempdir().expect("temporary home");
    let toolkits = home.path().join("toolkits");
    std::fs::create_dir(&toolkits).expect("fixture folder");
    std::fs::write(
        toolkits.join("desktop.toml"),
        r#"
id = "desktop"
[[tools]]
id = "install"
display_label = "Fixture desktop tool"
description = "Compatibility fixture"
pegboard_units = "U1"
invoker = "External"
command = "true"
args_template = []
surfaces = ["cli"]
"#,
    )
    .expect("fixture toolkit");

    for (args, expected) in [
        (&["desktop", "--help"][..], "upeg desktop --check"),
        (&["desktop", "--help"][..], "Compatibility fixture"),
        (
            &["desktop", "install", "--help"][..],
            "Fixture desktop tool",
        ),
    ] {
        let output = Command::new(env!("CARGO_BIN_EXE_upeg"))
            .args(args)
            .current_dir(home.path())
            .env("HOME", home.path())
            .env("UPEG_HOME", home.path().join("isolated-store"))
            .env("UPEG_TOOLKITS_DIR", &toolkits)
            .output()
            .expect("desktop/toolkit help");
        assert!(output.status.success(), "{output:?}");
        assert!(
            String::from_utf8_lossy(&output.stdout).contains(expected),
            "{args:?}: {output:?}"
        );
    }
}
