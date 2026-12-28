#![allow(
    clippy::expect_used,
    clippy::tests_outside_test_module,
    reason = "integration test fails loudly when workspace files cannot be inspected"
)]

use std::ffi::OsStr;
use std::fs;
use std::path::{Path, PathBuf};

const RETIRED_IDENTIFIERS: &[&str] = &[
    "parse_schema_fields",
    "args_from_form_fields",
    "validate_args_against_input_schema",
    "__from_static_tool_schema",
    "InputSchema",
    "OwnedInputSchema",
    "FormField",
];

#[test]
fn production_sources_do_not_use_retired_schema_form_apis() {
    let workspace = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .expect("upeg-core has a workspace parent")
        .to_path_buf();
    let mut offenders = Vec::new();
    visit_rust_sources(&workspace, &workspace, &mut |path| {
        if !is_production_source(path) {
            return;
        }
        let source = fs::read_to_string(path).expect("test should read source file");
        for identifier in RETIRED_IDENTIFIERS {
            if contains_identifier(&source, identifier) {
                offenders.push(format!("{} uses `{identifier}`", path.display()));
            }
        }
    });

    assert!(
        offenders.is_empty(),
        "retired JSON-schema form APIs must stay out of production paths:\n{}",
        offenders.join("\n")
    );
}

fn visit_rust_sources(dir: &Path, workspace: &Path, visitor: &mut impl FnMut(&Path)) {
    let entries = fs::read_dir(dir).expect("test should read workspace directories");
    for entry in entries {
        let entry = entry.expect("test should read workspace entry");
        let path = entry.path();
        let file_type = entry
            .file_type()
            .expect("test should read workspace entry type");
        if file_type.is_symlink() {
            continue;
        }
        if file_type.is_dir() {
            if should_skip_dir(workspace, &path) {
                continue;
            }
            visit_rust_sources(&path, workspace, visitor);
        } else if path.extension().is_some_and(|extension| extension == "rs") {
            visitor(&path);
        }
    }
}

fn should_skip_dir(workspace: &Path, path: &Path) -> bool {
    let Some(name) = path.file_name().and_then(|name| name.to_str()) else {
        return false;
    };
    if matches!(
        name,
        ".git" | ".sisyphus" | "target" | "tests" | "fixture-src" | "vendor"
    ) {
        return true;
    }

    let Ok(relative) = path.strip_prefix(workspace) else {
        return false;
    };
    if relative == Path::new("tmp") {
        return true;
    }
    relative.starts_with("flutter_app/build")
        || relative.starts_with("flutter_app/.dart_tool")
        || (relative.starts_with("flutter_app") && name == ".plugin_symlinks")
}

#[test]
fn source_scan_skips_flutter_outputs_but_keeps_rust_build_modules() {
    let workspace = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .expect("upeg-core has a workspace parent")
        .to_path_buf();
    assert!(should_skip_dir(
        &workspace,
        &workspace.join("flutter_app/build/linux/x64/cargokit_build")
    ));
    assert!(should_skip_dir(
        &workspace,
        &workspace.join("flutter_app/.dart_tool")
    ));
    assert!(should_skip_dir(
        &workspace,
        &workspace.join("flutter_app/linux/flutter/ephemeral/.plugin_symlinks")
    ));
    assert!(should_skip_dir(&workspace, &workspace.join("tmp")));
    assert!(!should_skip_dir(
        &workspace,
        &workspace.join("upeg-runtime/src/build")
    ));
}

fn is_production_source(path: &Path) -> bool {
    let Some(file_name) = path.file_name().and_then(|name| name.to_str()) else {
        return false;
    };
    if file_name.contains("test") {
        return false;
    }
    path.components()
        .any(|component| component.as_os_str() == OsStr::new("src"))
}

fn contains_identifier(source: &str, identifier: &str) -> bool {
    source.match_indices(identifier).any(|(start, _)| {
        let before = source[..start].chars().next_back();
        let after = source[start + identifier.len()..].chars().next();
        before.is_none_or(|c| !is_identifier_char(c))
            && after.is_none_or(|c| !is_identifier_char(c))
    })
}

fn is_identifier_char(c: char) -> bool {
    c == '_' || c.is_ascii_alphanumeric()
}
