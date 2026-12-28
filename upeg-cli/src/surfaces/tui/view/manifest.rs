use std::sync::Arc;

use upeg_core::{ToolMeta, prefs::Locale};
use upeg_runtime::ToolMetaRuntimeExt;

use crate::i18n::{t, t_args};

use super::super::tool_text::ToolText;
use super::input_kind_summary;

pub(super) fn selected_tool_manifest(
    tools: &[Arc<ToolMeta>],
    cursor: usize,
    locale: Locale,
) -> Option<String> {
    tools.get(cursor).map(|tool| {
        let text = ToolText::new(Some(tool), locale);
        format!(
            "{}\n{}\n\n{}\n\n{}",
            text.display_label(tool),
            tool.id,
            manifest_text(tool, &text, locale),
            t(locale, "tui.manifest.run_hint"),
        )
    })
}

fn manifest_text(tool: &ToolMeta, text: &ToolText, locale: Locale) -> String {
    let description = text.description(tool);
    let mut s = format!(
        "id            {}\ntoolkit       {}\ntags          {}\npin   {}\ninvoker       {}\nsurfaces      {}\nboards {}\n\n{}",
        tool.id,
        tool.toolkit,
        tool.tag_labels().join(", "),
        tool.pin.label(),
        tool.invoker.label(),
        tool.surfaces_label(),
        if tool.boards.is_empty() {
            t(locale, "tui.manifest.no_boards").to_string()
        } else {
            tool.boards.join(", ")
        },
        if description.is_empty() {
            t(locale, "tui.manifest.no_description")
        } else {
            description
        },
    );
    if let Some(url) = upeg_runtime::embed_url_for(&tool.id) {
        s.push_str(&t_args(locale, "tui.manifest.embed_url", &[("url", &url)]));
    }
    let fields = &tool.input_spec.fields;
    if fields.is_empty() {
        s.push_str(t(locale, "tui.manifest.inputs_none"));
    } else {
        let count_str = fields.len().to_string();
        s.push_str(&t_args(
            locale,
            "tui.manifest.inputs_header",
            &[("count", count_str.as_str())],
        ));
        for f in fields {
            let req = if f.required { ", required" } else { "" };
            let field_text = text
                .translation()
                .and_then(|text| text.inputs.get(f.name.as_str()));
            let label = field_text.and_then(|field| field.label.as_deref());
            let description = field_text
                .and_then(|field| field.description.as_deref())
                .or(f.description.as_deref());
            s.push_str(&format!(
                "\n  {:<12} ({}{})",
                f.name,
                input_kind_summary(&f.kind),
                req,
            ));
            for annotation in [label, description]
                .into_iter()
                .flatten()
                .filter(|text| !text.is_empty())
            {
                s.push_str(" - ");
                s.push_str(annotation);
            }
        }
    }
    let bindings = upeg_runtime::selector_bindings_for(&tool.id);
    if !bindings.is_empty() {
        let count_str = bindings.len().to_string();
        s.push_str(&t_args(
            locale,
            "tui.manifest.bindings_header",
            &[("count", count_str.as_str())],
        ));
        for b in &bindings {
            s.push_str(&format!("\n  {:<12} -> {}", b.field, b.selector));
        }
    }
    s
}
