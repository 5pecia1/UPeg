#![cfg(not(target_arch = "wasm32"))]

#[cfg(test)]
mod tests {
    #[test]
    fn loaded_manifest_translations_reach_tool_dto() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        std::fs::write(
            dir.path().join("toolkit.toml"),
            r#"
id = "bridge_i18n"
[[tools]]
id = "echo"
display_label = "Original"
description = "Original description"
pegboard_units = "U1"
invoker = "Http"
url = "mock://echo"
body = "{{input}}"
primary_output_id = "result.value"
[[tools.inputs]]
name = "body.text"
type = "string"
label = "Text"
[[tools.outputs]]
name = "result.value"
type = "string"
label = "Result"
[tools.i18n.ko]
display_label = "번역"
[tools.i18n.ko.inputs."body.text"]
label = "입력"
[tools.i18n.ko.outputs."result.value"]
description = "결과"
"#,
        )?;
        let outcome = upeg_loader::load_and_register_dir_verbose(dir.path());
        assert!(outcome.failed.is_empty(), "{:?}", outcome.failed);
        let tools = upeg_frb::api::tools::list_tools(Some("bridge_i18n".into()));
        let tool = tools
            .iter()
            .find(|tool| tool.id == "bridge_i18n.echo")
            .ok_or("tool missing")?;
        assert_eq!(tool.label, "Original");
        let translations = tool.translations.as_ref().ok_or("translations missing")?;
        assert!(translations.en.is_none());
        let ko = translations
            .ko
            .as_ref()
            .ok_or("Korean translation missing")?;
        assert_eq!(ko.display_label.as_deref(), Some("번역"));
        assert!(ko.description.is_none());
        assert_eq!(ko.inputs["body.text"].label.as_deref(), Some("입력"));
        assert_eq!(
            ko.outputs["result.value"].description.as_deref(),
            Some("결과")
        );
        assert_eq!(tool.input_fields[0].key, "body.text");
        assert_eq!(tool.output_fields[0].key, "result.value");
        Ok(())
    }
}
