//! Discover and register upstream MCP declarations.

use std::path::{Path, PathBuf};

use tokio::sync::watch;

use crate::McpImportRegistrations;

use super::{
    DECLARATION_EXTENSION, ImportError, ImportOutcome, McpReexport, UpstreamConfig,
    register_server_until_shutdown, wire::stopping,
};

const FALLBACK_SERVER_NAME: &str = "server";

/// Every `*.toml` declaration under `dir`, as `(server name, path)`
/// pairs — the file stem is the namespace prefix for that server's tool
/// ids. An unreadable directory yields no declarations.
///
/// Shared by [`register_dir`] (which spawns each declared server) and
/// [`scan_dir_reexport_policy`] (which only reads the files), so "what
/// counts as a declaration file" is decided in exactly one place.
fn declaration_files(dir: &Path) -> Vec<(String, PathBuf)> {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    entries
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| {
            path.extension()
                .is_some_and(|ext| ext == DECLARATION_EXTENSION)
        })
        .map(|path| {
            let name = path
                .file_stem()
                .and_then(|stem| stem.to_str())
                .unwrap_or(FALLBACK_SERVER_NAME)
                .to_string();
            (name, path)
        })
        .collect()
}

/// Walk every `*.toml` under `dir`, spawn + register each declared
/// server. Per-file failures are surfaced inline via `Err` entries; the
/// caller decides whether to abort or continue.
pub fn register_dir(dir: &Path) -> McpImportRegistrations {
    register_dir_until_shutdown(dir, None)
}

pub(crate) fn register_dir_until_shutdown(
    dir: &Path,
    shutdown: Option<&watch::Receiver<bool>>,
) -> McpImportRegistrations {
    declaration_files(dir)
        .into_iter()
        .take_while(|_| !stopping(shutdown))
        .map(|(name, path)| {
            let result = (|| -> Result<ImportOutcome, ImportError> {
                let raw = std::fs::read_to_string(&path).map_err(ImportError::Io)?;
                let cfg: UpstreamConfig = toml::from_str(&raw).map_err(ImportError::Toml)?;
                register_server_until_shutdown(&name, &cfg, shutdown)
            })();
            (name, result)
        })
        .collect()
}

/// Cheap pre-scan: does ANY declaration under `dir` opt into
/// `reexport = true`?
///
/// Reads and parses the declaration files and nothing else — no
/// subprocess is spawned and no upstream handshake happens, so this
/// costs one `read_dir` plus a few small file reads even when the real
/// load would take tens of seconds. The in-process `upeg mcp` lane uses
/// it to skip eager import loading entirely when none of the imported
/// tools could appear on its own surface anyway
/// (this module's docs, "Load contract").
///
/// An unreadable or unparseable declaration counts as `Blocked`: the
/// real load reports it as a per-server failure, and a broken file must
/// not buy a load whose result this surface cannot use.
pub fn scan_dir_reexport_policy(dir: &Path) -> McpReexport {
    for (_, path) in declaration_files(dir) {
        let Ok(raw) = std::fs::read_to_string(&path) else {
            continue;
        };
        let Ok(config) = toml::from_str::<UpstreamConfig>(&raw) else {
            continue;
        };
        if config.reexport_policy() == McpReexport::OptedIn {
            return McpReexport::OptedIn;
        }
    }
    McpReexport::Blocked
}
