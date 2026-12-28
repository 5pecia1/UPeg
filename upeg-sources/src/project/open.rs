use std::collections::{BTreeMap, HashSet};
use std::path::Path;

use upeg_core::ProjectToolChoice;

use super::prepare::{PreparedProject, prepare_project, project_conflicts};
use super::{
    ProjectActivation, ProjectDefinition, ProjectError, activate_project_under_transition,
    active_global_sources, active_project,
};

#[derive(Debug)]
pub enum ProjectOpenResult {
    NeedsChoices(ProjectDefinition),
    Activated {
        activation: ProjectActivation,
        definition: Option<ProjectDefinition>,
    },
}

/// Prepare one project and activate it if every current conflict has a choice.
pub fn open_project(
    root: &Path,
    choices: &[(String, ProjectToolChoice)],
) -> Result<ProjectOpenResult, ProjectError> {
    let mut prepared = prepare_project(root, true)?;
    let _transition = upeg_runtime::project_scope::begin_project_transition()
        .map_err(ProjectError::Transition)?;
    let changed = apply_choices(&mut prepared.definition, choices)?;
    if prepared
        .definition
        .conflicts
        .iter()
        .any(|conflict| conflict.choice.is_none())
    {
        return Ok(ProjectOpenResult::NeedsChoices(prepared.definition));
    }
    let activation = activate_with_choices(prepared, changed)?;
    let definition = super::current_project_definition();
    Ok(ProjectOpenResult::Activated {
        activation,
        definition,
    })
}

/// The legacy single-choice entry point still permits other conflicts to remain
/// blocked. Desktop opening waits until all of them are resolved.
pub fn set_project_tool_choice(
    root: &Path,
    id: &str,
    choice: ProjectToolChoice,
) -> Result<ProjectActivation, ProjectError> {
    let mut prepared = prepare_project(root, true)?;
    let _transition = upeg_runtime::project_scope::begin_project_transition()
        .map_err(ProjectError::Transition)?;
    let changed = apply_choices(&mut prepared.definition, &[(id.to_owned(), choice)])?;
    activate_with_choices(prepared, changed)
}

fn apply_choices(
    definition: &mut ProjectDefinition,
    choices: &[(String, ProjectToolChoice)],
) -> Result<bool, ProjectError> {
    let global_sources = active_project()
        .lock()
        .map_err(|_| ProjectError::Transition("project context poisoned"))?
        .as_ref()
        .map(active_global_sources)
        .unwrap_or_default();
    definition.conflicts = project_conflicts(
        &definition.toolkits,
        &definition.tool_choices,
        &global_sources,
    );
    let mut seen = HashSet::with_capacity(choices.len());
    let mut changed = false;
    for (id, choice) in choices {
        if !seen.insert(id) {
            return Err(ProjectError::DuplicateChoice(id.clone()));
        }
        let index = conflict_index(definition, id)?;
        let conflict = &mut definition.conflicts[index];
        if conflict.choice != Some(*choice) {
            changed = true;
            conflict.choice = Some(*choice);
            definition.tool_choices.insert(id.clone(), *choice);
        }
    }
    Ok(changed)
}

fn conflict_index(definition: &ProjectDefinition, id: &str) -> Result<usize, ProjectError> {
    if let Some(index) = definition
        .conflicts
        .iter()
        .position(|conflict| conflict.tool_id == id)
    {
        return Ok(index);
    }
    if definition
        .toolkits
        .iter()
        .any(|toolkit| toolkit.tool_ids.iter().any(|tool| tool == id))
    {
        return Err(ProjectError::NotAConflict(id.to_owned()));
    }
    Err(ProjectError::UnknownChoice(id.to_owned()))
}

fn activate_with_choices(
    mut prepared: PreparedProject,
    changed: bool,
) -> Result<ProjectActivation, ProjectError> {
    if !changed {
        return activate_project_under_transition(prepared);
    }

    let path = prepared.config_path.clone();
    let original = prepared.config_content.as_deref();
    if read_config(&path)?.as_deref() != original {
        return Err(ProjectError::Config {
            path,
            reason: "project configuration changed while opening the project".into(),
        });
    }
    let updated = serialize_choices(&path, original, &prepared.definition.tool_choices)?;
    replace_config(&path, &updated)?;
    let previous_content = prepared.config_content.replace(updated.clone());
    let result = activate_project_under_transition(prepared);
    if result.is_err() {
        // A concurrent external edit after our write belongs to the editor.
        if read_config(&path)?.as_deref() == Some(updated.as_str()) {
            if let Some(original) = previous_content {
                replace_config(&path, &original)?;
            } else {
                std::fs::remove_file(&path).map_err(|source| io_error(&path, source))?;
            }
        }
    }
    result
}

fn read_config(path: &Path) -> Result<Option<String>, ProjectError> {
    match std::fs::read_to_string(path) {
        Ok(content) => Ok(Some(content)),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(io_error(path, error)),
    }
}

fn serialize_choices(
    path: &Path,
    content: Option<&str>,
    tool_choices: &BTreeMap<String, ProjectToolChoice>,
) -> Result<String, ProjectError> {
    let config_error = |reason: String| ProjectError::Config {
        path: path.to_path_buf(),
        reason,
    };
    let mut value: toml::Value = match content {
        Some(content) => {
            toml::from_str(content).map_err(|error| config_error(error.to_string()))?
        }
        None => toml::Value::Table(toml::map::Map::new()),
    };
    let table = value
        .as_table_mut()
        .ok_or_else(|| config_error("expected a TOML table".into()))?;
    table.insert("schema_version".into(), toml::Value::Integer(1));
    let choices =
        toml::Value::try_from(tool_choices).map_err(|error| config_error(error.to_string()))?;
    table.insert("tool_choices".into(), choices);
    toml::to_string_pretty(&value).map_err(|error| config_error(error.to_string()))
}

fn replace_config(path: &Path, content: &str) -> Result<(), ProjectError> {
    let temporary = path.with_extension(format!("toml.{}.tmp", std::process::id()));
    std::fs::write(&temporary, content).map_err(|source| io_error(&temporary, source))?;
    if let Err(error) = std::fs::rename(&temporary, path) {
        let _ = std::fs::remove_file(&temporary);
        return Err(io_error(path, error));
    }
    Ok(())
}

fn io_error(path: &Path, source: std::io::Error) -> ProjectError {
    ProjectError::Io {
        path: path.to_path_buf(),
        source,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::project::{
        activate_project, close_project, current_project_root, project_test_guard,
    };

    #[test]
    fn failed_activation_restores_the_project_configuration_and_previous_project() {
        let _serial = project_test_guard();
        let fixtures =
            std::env::temp_dir().join(format!("upeg-open-rollback-{}", std::process::id()));
        let active_root = fixtures.join("active");
        let next_root = fixtures.join("next");
        let tools = next_root.join(".upeg/toolkits");
        let config_path = next_root.join(".upeg/project.toml");
        let original = "# keep this comment\nschema_version = 1\nname = 'Before'\n";
        std::fs::create_dir_all(active_root.join(".upeg")).unwrap();
        std::fs::create_dir_all(&tools).unwrap();
        std::fs::write(&config_path, original).unwrap();
        let declaration = tools.join("rollback.toml");
        std::fs::write(&declaration, "id = 'open-rollback'\n[[tools]]\nid = 'one'\npegboard_units = 'U1'\ninvoker = 'External'\ncommand = 'echo'\n").unwrap();
        activate_project(&active_root).unwrap();

        let mut prepared = prepare_project(&next_root, true).unwrap();
        prepared
            .definition
            .tool_choices
            .insert("open-rollback.one".into(), ProjectToolChoice::Project);
        std::fs::remove_file(declaration).unwrap();
        let transition = upeg_runtime::project_scope::begin_project_transition().unwrap();
        assert!(matches!(
            activate_with_choices(prepared, true),
            Err(ProjectError::Activation(_))
        ));
        drop(transition);
        assert_eq!(std::fs::read_to_string(config_path).unwrap(), original);
        assert_eq!(
            current_project_root(),
            Some(active_root.canonicalize().unwrap())
        );
        close_project().unwrap();
        std::fs::remove_dir_all(fixtures).unwrap();
    }
}
