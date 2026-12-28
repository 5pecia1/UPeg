use std::collections::HashSet;
use std::path::Path;

use upeg_runtime::project_scope::ProjectToolSnapshot;
use upeg_runtime::{ToolMetaRuntimeExt, toolbox_tool, toolbox_tool_translations};

const TOOL_ID: &str = "manifest.i18n.echo.text";
const BASE: &str = r#"
id = "manifest.i18n"

[[tools]]
id = "echo.text"
display_label = "Echo"
description = "Returns provided text."
pegboard_units = "U1"
invoker = "Http"
url = "mock://echo"
body = "{{input}}"
primary_output_id = "result.value"

[[tools.inputs]]
name = "body.text"
type = "string"
required = true
label = "Text"
description = "Text to return."

[[tools.outputs]]
name = "result.value"
type = "string"
label = "Result"
description = "The returned text."
"#;

const TRANSLATIONS: &str = r#"
[tools.i18n.ko]
display_label = "입력 돌려주기"
description = ""

[tools.i18n.ko.inputs."body.text"]
label = "입력"
description = ""

[tools.i18n.ko.outputs."result.value"]
label = ""
description = "입력한 텍스트"
"#;

fn load_global(dir: &Path, manifest: &str) {
    std::fs::write(dir.join("toolkit.toml"), manifest).unwrap();
    let outcome = crate::load_and_register_dir_verbose(dir);
    assert!(outcome.failed.is_empty(), "{:?}", outcome.failed);
    assert_eq!(outcome.loaded, [TOOL_ID]);
}

fn load_project(dir: &Path, manifest: &str) {
    let path = dir.join("toolkit.toml");
    std::fs::write(&path, manifest).unwrap();
    let ids = HashSet::from([TOOL_ID.to_string()]);
    let outcome = crate::load_project_toolkit_file_verbose(&path, dir, &ids);
    assert!(outcome.failed.is_empty(), "{:?}", outcome.failed);
    assert_eq!(outcome.loaded, [TOOL_ID]);
}

#[test]
fn toml_translations_follow_the_active_registration_without_changing_tool_metadata() {
    let global_dir = tempfile::tempdir().unwrap();
    let project_dir = tempfile::tempdir().unwrap();
    let next_project_dir = tempfile::tempdir().unwrap();
    let original = ProjectToolSnapshot::take(TOOL_ID);

    load_global(global_dir.path(), BASE);
    let legacy_meta = toolbox_tool(TOOL_ID).unwrap();
    assert!(toolbox_tool_translations(&legacy_meta).is_none());
    let legacy_wire = legacy_meta.to_json_object("id");
    let args = serde_json::json!({"body.text": "echo contents"});
    let legacy_result = upeg_runtime::try_runtime_dispatch(TOOL_ID, &args).unwrap();
    assert_eq!(
        upeg_runtime::tool_result_text(legacy_result.clone()).unwrap(),
        r#"{"body.text":"echo contents"}"#
    );
    assert_eq!(legacy_meta.local_id, "echo.text");
    assert_eq!(legacy_meta.toolkit, "manifest.i18n");

    let translated = format!("{BASE}{TRANSLATIONS}");
    load_global(global_dir.path(), &translated);
    let global_meta = toolbox_tool(TOOL_ID).unwrap();
    let global_translations = toolbox_tool_translations(&global_meta).unwrap();
    assert_eq!(global_meta.to_json_object("id"), legacy_wire);
    let translated_result = upeg_runtime::try_runtime_dispatch(TOOL_ID, &args).unwrap();
    assert_eq!(
        serde_json::to_value(translated_result).unwrap(),
        serde_json::to_value(legacy_result).unwrap()
    );
    assert_eq!(global_meta.input_spec, legacy_meta.input_spec);
    assert_eq!(global_meta.output_spec, legacy_meta.output_spec);
    assert_eq!(
        global_meta.primary_output_id,
        Some("result.value".to_owned())
    );
    assert!(global_translations.en.is_none());
    let korean = global_translations.ko.as_ref().unwrap();
    assert_eq!(korean.display_label.as_deref(), Some("입력 돌려주기"));
    assert!(korean.description.is_none());
    assert_eq!(korean.inputs["body.text"].label.as_deref(), Some("입력"));
    assert!(korean.inputs["body.text"].description.is_none());
    assert!(korean.outputs["result.value"].label.is_none());
    assert_eq!(
        korean.outputs["result.value"].description.as_deref(),
        Some("입력한 텍스트")
    );

    let global = ProjectToolSnapshot::take(TOOL_ID);
    load_project(
        project_dir.path(),
        &format!(
            "{BASE}{}\n[tools.i18n.en]\ndisplay_label = \"Project echo\"",
            TRANSLATIONS.replace("입력 돌려주기", "프로젝트 도구")
        ),
    );
    let project_meta = toolbox_tool(TOOL_ID).unwrap();
    assert!(toolbox_tool_translations(&global_meta).is_none());
    assert_eq!(
        toolbox_tool_translations(&project_meta)
            .unwrap()
            .en
            .as_ref()
            .unwrap()
            .display_label
            .as_deref(),
        Some("Project echo")
    );

    let project = ProjectToolSnapshot::take(TOOL_ID);
    global.clone().restore();
    assert_eq!(
        toolbox_tool_translations(&toolbox_tool(TOOL_ID).unwrap()).unwrap(),
        global_translations
    );
    let next_global = ProjectToolSnapshot::take(TOOL_ID);
    load_project(next_project_dir.path(), BASE);
    assert!(toolbox_tool_translations(&toolbox_tool(TOOL_ID).unwrap()).is_none());
    assert!(toolbox_tool_translations(&project_meta).is_none());

    next_global.restore();
    project.restore();
    assert_eq!(
        toolbox_tool_translations(&toolbox_tool(TOOL_ID).unwrap())
            .unwrap()
            .ko
            .as_ref()
            .unwrap()
            .display_label
            .as_deref(),
        Some("프로젝트 도구")
    );

    global.restore();
    assert_eq!(
        toolbox_tool_translations(&toolbox_tool(TOOL_ID).unwrap()).unwrap(),
        global_translations
    );
    load_global(global_dir.path(), BASE);
    assert!(toolbox_tool_translations(&toolbox_tool(TOOL_ID).unwrap()).is_none());
    original.restore();
    assert!(toolbox_tool(TOOL_ID).is_none());
}

#[test]
fn toml_translations_report_unknown_locale_properties_and_field_names() {
    for (translation, expected) in [
        (
            "[tools.i18n.kr]\ndisplay_label = \"이름\"",
            "unknown field `kr`",
        ),
        (
            "[tools.i18n.ko]\ndisplay_lable = \"이름\"",
            "unknown field `display_lable`",
        ),
        (
            "[tools.i18n.ko.inputs.\"body.text\"]\nlable = \"입력\"",
            "unknown field `lable`",
        ),
        (
            "[tools.i18n.ko.inputs.\"result.value\"]\nlabel = \"입력\"",
            "undeclared field \"result.value\" in `i18n.ko.inputs`",
        ),
        (
            "[tools.i18n.en.outputs.\"body.text\"]\nlabel = \"Output\"",
            "undeclared field \"body.text\" in `i18n.en.outputs`",
        ),
    ] {
        let error = crate::parse_toolkit_full(&format!("{BASE}\n{translation}")).unwrap_err();
        assert!(error.to_string().contains(expected), "{error}");
    }
}

#[test]
fn tool_author_guide_translation_example_parses() {
    let guide = include_str!("../../../docs/guides/tool-author.md");
    let (_, example) = guide.split_once("```toml\n").unwrap();
    let (manifest, _) = example.split_once("\n```").unwrap();
    let (_, tools) = crate::parse_toolkit_full(manifest).unwrap();
    let (meta, parsed) = &tools[0];
    assert_eq!(meta.id, "demo.text.echo");
    assert!(parsed.i18n.as_ref().unwrap().ko.is_some());
}
