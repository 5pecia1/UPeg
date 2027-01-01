//! Portable stdio launch configuration. The CLI itself binds its directory, so
//! clients do not need a vendor-specific `cwd` setting.

use std::path::PathBuf;

use serde_json::{Map, Value, json};
use upeg_core::BoardKey;

use super::{
    BoardAgentError, BoardConnectionPreview, BoardToolReadiness, BoardToolReadinessStatus,
    board_context,
};

const PROJECT_MANIFEST_ENV: &str = "UPEG_PROJECT_MANIFEST_PATH";
const PROJECT_MANIFEST_OFF: &str = "off";
pub fn board_connection_preview(
    board: &BoardKey,
) -> Result<BoardConnectionPreview, BoardAgentError> {
    preview(board, super::launcher::cli_command())
}

/// Build a Desktop connection only for a CLI verified independently of the GUI process.
pub fn desktop_connection_preview(
    board: &BoardKey,
    selected_path: Option<&std::path::Path>,
) -> Result<BoardConnectionPreview, BoardAgentError> {
    let command = super::launcher::preview_path(selected_path);
    // Probing a selected executable must not block a project switch.
    let _catalog_read = upeg_runtime::project_scope::catalog_read_guard();
    preview(board, command)
}

fn preview(
    board: &BoardKey,
    binary: Option<PathBuf>,
) -> Result<BoardConnectionPreview, BoardAgentError> {
    let context = board_context(board)?;
    let mut readiness = BoardToolReadiness {
        status: if binary.is_some() {
            BoardToolReadinessStatus::Ready
        } else {
            BoardToolReadinessStatus::Unavailable
        },
        // Desktop renders the localized unavailable state and its recovery action.
        reasons: Vec::new(),
    };
    if !context.unresolved_pins.is_empty() {
        if readiness.status == BoardToolReadinessStatus::Ready {
            readiness.status = BoardToolReadinessStatus::Unchecked;
        }
        readiness.reasons.push(format!(
            "Preview is incomplete: these pinned tools are not loaded in this process: {}. Check their sources; MCP imports may become available after connecting.",
            context.unresolved_pins.join(", "),
        ));
    }
    let mut env = Map::new();
    env.insert(
        PROJECT_MANIFEST_ENV.into(),
        context.project_manifest.as_ref().map_or_else(
            || PROJECT_MANIFEST_OFF.into(),
            |path| {
                let marker = if path.is_dir() {
                    path.as_path()
                } else {
                    path.parent().unwrap_or(path)
                };
                let root = marker.parent().unwrap_or(marker);
                Value::String(root.to_string_lossy().into_owned())
            },
        ),
    );
    if let Some(root) = upeg_core::paths::storage_root() {
        env.insert(
            "UPEG_HOME".into(),
            root.to_string_lossy().into_owned().into(),
        );
    }
    for name in ["UPEG_TOOLKITS_DIR", "UPEG_WASM_DIR", "UPEG_MCP_IMPORTS_DIR"] {
        if let Some(value) = std::env::var_os(name) {
            let path = PathBuf::from(value);
            let path = if path.is_absolute() {
                path
            } else {
                context.working_directory.join(path)
            };
            env.insert(name.into(), path.to_string_lossy().into_owned().into());
        }
    }
    let config = binary.map_or(Value::Null, |path| json!({"mcpServers": {
        format!("upeg-{}", board): {
            "command": path,
            "args": ["--working-directory", context.working_directory, "mcp", "--board", board.as_str()],
            "env": env,
        }
    }}));
    Ok(BoardConnectionPreview {
        context,
        config,
        readiness,
    })
}
