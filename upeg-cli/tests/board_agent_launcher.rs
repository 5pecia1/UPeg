#![cfg(unix)]
#![allow(
    clippy::expect_used,
    clippy::tests_outside_test_module,
    reason = "fixture setup should fail loudly"
)]

use std::os::unix::fs::{PermissionsExt, symlink};
use std::process::Command;

#[test]
fn mcp_configuration_keeps_the_active_launcher_across_link_swaps() {
    let temp = tempfile::tempdir().expect("home");
    let home = temp.path();
    let bin = home.join(".local/bin");
    let old = bin.join(".upeg-cli.old/upeg");
    let active = bin.join("upeg");
    std::fs::create_dir_all(old.parent().expect("bin")).expect("release");
    std::fs::copy(env!("CARGO_BIN_EXE_upeg"), &old).expect("copy CLI");
    std::fs::set_permissions(
        old.parent().expect("release"),
        std::fs::Permissions::from_mode(0o700),
    )
    .expect("private directory");
    std::fs::set_permissions(&old, std::fs::Permissions::from_mode(0o755)).expect("CLI mode");
    symlink(".upeg-cli.old/upeg", &active).expect("launcher");
    let output = Command::new(&active)
        .current_dir(home)
        .env("HOME", home)
        .env("UPEG_HOME", home.join(".upeg"))
        .args(["board", "on", "personal", "connect"])
        .output()
        .expect("board connect");
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let config: serde_json::Value = serde_json::from_slice(&output.stdout).expect("connection");
    let command = config["mcpServers"]["upeg-personal"]["command"]
        .as_str()
        .expect("command");
    assert_eq!(std::path::Path::new(command), active);
    let next = bin.join(".upeg-cli.next/upeg");
    std::fs::create_dir_all(next.parent().expect("next")).expect("next release");
    std::fs::write(&next, "new release").expect("updated CLI");
    symlink(".upeg-cli.next/upeg", bin.join("new")).expect("new launcher");
    std::fs::rename(bin.join("new"), &active).expect("activate new release");
    assert_eq!(
        std::fs::read_to_string(command).expect("active release"),
        "new release"
    );
}
