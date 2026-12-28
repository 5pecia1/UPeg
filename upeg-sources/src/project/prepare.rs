use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::{Path, PathBuf};

use upeg_core::{ProjectRoot, ProjectToolChoice};

use super::{
    ProjectConflict, ProjectDefinition, ProjectError, ProjectToolkitDefinition, active_project,
};

pub(super) struct PreparedProject {
    pub(super) definition: ProjectDefinition,
    pub(super) config_path: PathBuf,
    pub(super) config_content: Option<String>,
    pub(super) toolkits: Vec<PreparedToolkit>,
    pub(super) toolkit_fingerprints: Vec<(PathBuf, u64)>,
}

pub(super) struct PreparedToolkit {
    pub(super) parsed: upeg_loader::ToolkitParse,
    metadata: std::fs::Metadata,
}

impl PreparedToolkit {
    pub(super) fn source_is_current(&self, path: &Path) -> bool {
        std::fs::metadata(path).is_ok_and(|now| {
            now.is_file()
                && self.metadata.len() == now.len()
                && self.metadata.modified().ok() == now.modified().ok()
        })
    }
}

pub fn validate_project_root(root: &Path) -> Result<ProjectDefinition, ProjectError> {
    prepare_project(root, false).map(|prepared| prepared.definition)
}

pub(super) fn prepare_project(
    root: &Path,
    retain_registration: bool,
) -> Result<PreparedProject, ProjectError> {
    let project =
        ProjectRoot::new(root).ok_or_else(|| ProjectError::MissingMarker(root.to_path_buf()))?;
    let config_path = project.config_path();
    let config_content = if config_path.exists() {
        Some(
            std::fs::read_to_string(&config_path).map_err(|source| ProjectError::Io {
                path: config_path.clone(),
                source,
            })?,
        )
    } else {
        None
    };
    let config = match &config_content {
        Some(content) => {
            upeg_loader::parse_project_config(content).map_err(|error| ProjectError::Config {
                path: config_path.clone(),
                reason: error.to_string(),
            })?
        }
        None => upeg_loader::ProjectConfig::default(),
    };
    let mut files = Vec::new();
    let toolkits_dir = project.toolkits_dir();
    if toolkits_dir.exists() {
        let entries = std::fs::read_dir(&toolkits_dir).map_err(|source| ProjectError::Io {
            path: toolkits_dir.clone(),
            source,
        })?;
        for entry in entries {
            let entry = entry.map_err(|source| ProjectError::Io {
                path: toolkits_dir.clone(),
                source,
            })?;
            let path = entry.path();
            if path
                .extension()
                .is_some_and(|extension| extension == "toml")
            {
                files.push(path);
            }
        }
    }
    files.sort();
    let mut toolkits = Vec::new();
    let mut toolkit_ids = HashSet::new();
    let mut tool_ids = HashSet::new();
    let mut parsed_toolkits = Vec::new();
    let mut toolkit_fingerprints = Vec::new();
    for path in files {
        let toolkit_error = |error: upeg_loader::LoadError| ProjectError::Toolkit {
            path: path.clone(),
            reason: error.to_string(),
        };
        use std::io::Read as _;
        let io_error = |error| toolkit_error(upeg_loader::LoadError::Io(error));
        let mut file = std::fs::File::open(&path).map_err(io_error)?;
        let metadata = retain_registration
            .then(|| file.metadata())
            .transpose()
            .map_err(io_error)?;
        let mut content = String::new();
        file.read_to_string(&mut content).map_err(io_error)?;
        let parsed = upeg_loader::parse_toolkit_with_skips(&content).map_err(toolkit_error)?;
        if !toolkit_ids.insert(parsed.toolkit.id.clone()) {
            return Err(ProjectError::DuplicateToolkit(parsed.toolkit.id));
        }
        let mut parsed_ids = Vec::with_capacity(parsed.tools.len());
        for (meta, _) in &parsed.tools {
            let id = &meta.id;
            if !tool_ids.insert(id.clone()) {
                return Err(ProjectError::DuplicateTool(id.clone()));
            }
            if upeg_runtime::toolbox_is_builtin(id) {
                return Err(ProjectError::BuiltinTool(id.clone()));
            }
            parsed_ids.push(id.clone());
        }
        if retain_registration {
            toolkit_fingerprints.push((
                path.clone(),
                crate::source_freshness::fingerprint(content.as_bytes()),
            ));
        }
        toolkits.push(ProjectToolkitDefinition {
            path,
            id: parsed.toolkit.id.clone(),
            tool_ids: parsed_ids,
            skipped: parsed
                .skipped
                .iter()
                .map(|entry| format!("{}: {}", entry.id, entry.reason))
                .collect(),
        });
        if let Some(metadata) = metadata {
            parsed_toolkits.push(PreparedToolkit { parsed, metadata });
        }
    }
    for id in config.tool_choices.keys() {
        if !tool_ids.contains(id) {
            return Err(ProjectError::UnknownChoice(id.clone()));
        }
    }
    let active_global_sources = active_project()
        .lock()
        .ok()
        .and_then(|guard| guard.as_ref().map(super::active_global_sources))
        .unwrap_or_default();
    let conflicts = project_conflicts(&toolkits, &config.tool_choices, &active_global_sources);
    let name = config.name.unwrap_or_else(|| {
        project
            .as_path()
            .file_name()
            .map(|part| part.to_string_lossy().into_owned())
            .unwrap_or_else(|| project.as_path().display().to_string())
    });
    Ok(PreparedProject {
        definition: ProjectDefinition {
            root: project.as_path().to_path_buf(),
            name,
            boards: config.boards,
            toolkits,
            conflicts,
            tool_choices: config.tool_choices,
        },
        config_path,
        config_content,
        toolkits: parsed_toolkits,
        toolkit_fingerprints,
    })
}

pub(super) fn project_conflicts(
    toolkits: &[ProjectToolkitDefinition],
    choices: &BTreeMap<String, ProjectToolChoice>,
    active_global_sources: &HashMap<String, String>,
) -> Vec<ProjectConflict> {
    let mut conflicts = Vec::new();
    for toolkit in toolkits {
        for id in &toolkit.tool_ids {
            let provenance = upeg_runtime::tool_provenance(id);
            let global_source = active_global_sources.get(id).cloned().or_else(|| {
                (upeg_runtime::toolbox_registered_tool(id).is_some()
                    && !provenance.is_project_manifest())
                .then(|| provenance.label())
            });
            if let Some(global_source) = global_source {
                conflicts.push(ProjectConflict {
                    tool_id: id.clone(),
                    global_source,
                    project_source: toolkit.path.clone(),
                    choice: choices.get(id).copied(),
                });
            }
        }
    }
    conflicts
}
