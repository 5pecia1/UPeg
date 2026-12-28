use std::sync::Arc;

use ratatui::{Terminal, backend::TestBackend};
use upeg_core::prefs::Locale;
use upeg_core::{Placement, ToolMeta, ToolResult};
use upeg_runtime::project_scope::ProjectToolSnapshot;

use crate::surfaces::tui::model::{ToolPickerMode, ToolPickerReturn};
use crate::surfaces::tui::update::tool_picker_results;
use crate::surfaces::tui::{Effect, FocusArea, Key, State, View, handle_key, render};

use super::fresh;

const ID: &str = "tui_authored.echo.text";
const OTHER_ID: &str = "tui_authored.other";

fn render_text(state: &State, tools: &[Arc<ToolMeta>]) -> String {
    let mut terminal = Terminal::new(TestBackend::new(160, 45)).unwrap();
    terminal.draw(|frame| render(frame, state, tools)).unwrap();
    format!("{:?}", terminal.backend().buffer())
}

#[test]
fn authored_translations_render_and_search_without_changing_selection_or_dispatch_keys() {
    let manifest = r#"
id = "tui_authored"

[[tools]]
id = "echo.text"
display_label = "Echo source"
description = "Original description"
invoker = "Http"
pegboard_units = "U2T"
url = "mock://echo"
body = "{{input}}"
surfaces = ["tui"]
primary_output_id = "result.text"

[[tools.inputs]]
name = "input.text"
type = "string"
label = "Input source"
description = "Original input hint"
required = true

[[tools.outputs]]
name = "result.text"
type = "string"
label = "Output source"

[tools.i18n.ko]
display_label = "에코 도구"
description = "입력을 돌려줍니다"

[tools.i18n.ko.inputs."input.text"]
label = "보낼 텍스트"
description = "입력 도움말"

[tools.i18n.ko.outputs."result.text"]
label = "반환 텍스트"

[[tools]]
id = "other"
invoker = "Http"
pegboard_units = "U1"
url = "mock://echo"
surfaces = ["tui"]

[tools.i18n.ko]
display_label = "다른 에코 도구"

[[tools]]
id = "cli"
invoker = "Http"
pegboard_units = "U1"
url = "mock://echo"
surfaces = ["cli"]

[tools.i18n.ko]
display_label = "에코 도구"
"#;
    let dir = tempfile::tempdir().unwrap();
    std::fs::write(dir.path().join("authored.toml"), manifest).unwrap();
    let outcome = upeg_loader::load_and_register_dir_verbose(dir.path());
    assert!(outcome.failed.is_empty(), "{:?}", outcome.failed);
    let tool = upeg_runtime::toolbox_tool(ID).unwrap();
    let tools = [tool];

    let mut state = fresh();
    state.filters.select_board("dev");
    state
        .layouts
        .insert("dev".into(), vec![Placement::new(OTHER_ID, 0, 0)]);
    state.tweaks.locale = Locale::Ko;

    let ids = |mode, query| {
        tool_picker_results(&state, mode, query, &tools)
            .into_iter()
            .map(|tool| tool.id.clone())
            .collect::<Vec<_>>()
    };
    assert_eq!(
        ids(ToolPickerMode::Pin, "에코 도구"),
        vec![OTHER_ID, ID],
        "pinned result keeps its rank, CLI-only tool is excluded"
    );
    assert_eq!(ids(ToolPickerMode::Search, "에코 도구"), vec![ID]);
    assert_eq!(ids(ToolPickerMode::Search, "Echo source"), vec![ID]);

    state.layouts.remove("dev");
    state.view = View::ToolPicker {
        mode: ToolPickerMode::Search,
        return_to: ToolPickerReturn::list(FocusArea::Grid),
        query: "에코 도구".to_string(),
        cursor: 0,
    };
    let picker = render_text(&state, &tools);
    assert!(picker.contains(ID), "{picker}");
    assert!(
        picker
            .lines()
            .any(|line| line.contains(ID) && line.contains("에코 도구"))
    );
    assert_eq!(handle_key(&mut state, Key::Enter, &tools), Effect::None);
    assert!(matches!(state.view, View::Detail));

    let detail = render_text(&state, &tools);
    assert!(detail.contains("에코 도구"), "{detail}");
    assert!(detail.contains("입력을 돌려줍니다"), "{detail}");
    assert!(detail.contains("input.text"), "{detail}");
    assert!(detail.contains("입력 도움말"), "{detail}");

    assert_eq!(handle_key(&mut state, Key::Enter, &tools), Effect::None);
    let form = render_text(&state, &tools);
    assert!(form.contains("보낼 텍스트"), "{form}");
    assert!(form.contains("입력 도움말"), "{form}");
    assert_eq!(handle_key(&mut state, Key::Char('x'), &tools), Effect::None);
    let Effect::Dispatch { tool_id, args, .. } = handle_key(&mut state, Key::Enter, &tools) else {
        panic!("form did not dispatch: {:?}", state.view);
    };
    assert_eq!(tool_id, ID);
    assert_eq!(args, serde_json::json!({"input.text": "x"}));
    let ToolResult::Success(result) = upeg_runtime::try_runtime_dispatch(&tool_id, &args).unwrap()
    else {
        panic!("echo dispatcher failed");
    };
    assert_eq!(result.outputs[0].id, "result.text");
    assert_eq!(result.outputs[0].label.as_deref(), Some("Output source"));
    state.view = View::Result {
        tool_id: ID.to_owned(),
        outputs: result.outputs,
        text: String::new(),
        is_error: false,
    };
    let output_ko = render_text(&state, &tools);
    assert!(output_ko.contains("반환 텍스트"), "{output_ko}");

    state.tweaks.locale = Locale::En;
    let output_en = render_text(&state, &tools);
    assert!(output_en.contains("Output source"), "{output_en}");
    assert!(tool_picker_results(&state, ToolPickerMode::Search, "에코 도구", &tools).is_empty());

    for id in [ID, OTHER_ID, "tui_authored.cli"] {
        ProjectToolSnapshot::take(id);
    }
}
