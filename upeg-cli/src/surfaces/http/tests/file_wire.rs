use super::*;

#[tokio::test]
async fn http_openapi_exposes_the_file_wire_contract() {
    let schema = get_ok_json(router(), "/v1/openapi.json").await;
    let file_wire = &schema["paths"]["/v1/tools/media.images_convert"]["post"]["requestBody"]["content"]
        ["application/json"]["schema"]["properties"]["images"]["x-upeg-file-wire"];

    assert_eq!(
        file_wire,
        &json!({
            "version": 1,
            "bytesEncoding": "base64-rfc4648-padded",
            "legacyNumericArrays": false,
            "recursiveDirectories": true,
            "documentation": "README.md#file-input-wire"
        })
    );
}

#[tokio::test]
async fn http_tool_list_exposes_the_file_wire_contract_of_file_outputs() {
    const TOOL_ID: &str = "file_wire_test.http_output";
    upeg_runtime::toolbox_add_tool(upeg_core::ToolMeta {
        id: TOOL_ID.into(),
        toolkit: "file_wire_test".into(),
        local_id: upeg_core::ToolId::parse_canonical_in_toolkit(TOOL_ID, "file_wire_test")
            .expect("test tool id must be canonical")
            .local()
            .to_owned(),
        tags: Vec::new(),
        display_label: "HTTP File output".into(),
        description: "HTTP File output wire fixture".into(),
        input_spec: upeg_core::InputSpec::empty(),
        output_spec: upeg_core::OutputSpec::new(vec![upeg_core::OutputFieldSpec {
            name: "artifact".to_string(),
            label: None,
            description: None,
            kind: upeg_core::OutputKind::File,
            constraints: upeg_core::FieldConstraints::default(),
        }])
        .expect("File output spec must be valid"),
        primary_output_id: Some("artifact".into()),
        effect: upeg_core::ToolEffect::Unknown,
        presentation: None,
        source: upeg_core::Source::UserInput,
        pin: upeg_core::PinKind::Inline,
        pegboard_units: upeg_core::PegboardUnits::U1,
        invoker: upeg_core::Invoker::External,
        surfaces: vec![upeg_core::Surface::Http],
        boards: Vec::new(),
    });

    let response = get_ok_json(router(), "/v1/tools").await;
    let tool = response["tools"]
        .as_array()
        .expect("tools array")
        .iter()
        .find(|tool| tool["name"] == TOOL_ID)
        .expect("the test tool must be exposed on HTTP");

    assert_eq!(
        tool["outputSchema"]["properties"]["artifact"]["x-upeg-file-wire"],
        json!({
            "version": 1,
            "bytesEncoding": "base64-rfc4648-padded",
            "legacyNumericArrays": false,
            "recursiveDirectories": true,
            "documentation": "README.md#file-input-wire"
        })
    );
}

#[tokio::test]
async fn http_openapi_exposes_the_file_wire_contract_of_file_outputs() {
    const TOOL_ID: &str = "file_wire_test.openapi_output";
    upeg_runtime::toolbox_add_tool(upeg_core::ToolMeta {
        id: TOOL_ID.into(),
        toolkit: "file_wire_test".into(),
        local_id: upeg_core::ToolId::parse_canonical_in_toolkit(TOOL_ID, "file_wire_test")
            .expect("test tool id must be canonical")
            .local()
            .to_owned(),
        tags: Vec::new(),
        display_label: "OpenAPI File output".into(),
        description: "OpenAPI File output wire fixture".into(),
        input_spec: upeg_core::InputSpec::empty(),
        output_spec: upeg_core::OutputSpec::new(vec![upeg_core::OutputFieldSpec {
            name: "artifact".to_string(),
            label: None,
            description: None,
            kind: upeg_core::OutputKind::File,
            constraints: upeg_core::FieldConstraints::default(),
        }])
        .expect("File output spec must be valid"),
        primary_output_id: Some("artifact".into()),
        effect: upeg_core::ToolEffect::Unknown,
        presentation: None,
        source: upeg_core::Source::UserInput,
        pin: upeg_core::PinKind::Inline,
        pegboard_units: upeg_core::PegboardUnits::U1,
        invoker: upeg_core::Invoker::External,
        surfaces: vec![upeg_core::Surface::Http],
        boards: Vec::new(),
    });

    let schema = get_ok_json(router(), "/v1/openapi.json").await;
    let output = &schema["paths"][format!("/v1/tools/{TOOL_ID}")]["post"]["x-upeg-output-fields"];

    assert_eq!(
        output["properties"]["artifact"]["x-upeg-file-wire"],
        json!({
            "version": 1,
            "bytesEncoding": "base64-rfc4648-padded",
            "legacyNumericArrays": false,
            "recursiveDirectories": true,
            "documentation": "README.md#file-input-wire"
        })
    );
}

#[tokio::test]
async fn http_openapi_preserves_number_input_constraints() {
    const TOOL_ID: &str = "file_wire_test.openapi_number_constraints";
    let input_spec = upeg_core::InputSpec::new(vec![
        upeg_core::InputFieldSpec::with_constraints(
            upeg_core::InputName::new("limit").expect("input name must be valid"),
            None,
            None,
            true,
            upeg_core::InputKind::Integer,
            upeg_core::FieldConstraints {
                number: Some(upeg_core::NumberConstraints {
                    min: Some(1.0),
                    max: Some(64.0),
                    default: Some(16.0),
                }),
                string: None,
            },
        )
        .expect("integer input constraints must be valid"),
    ])
    .expect("input spec must be valid");
    upeg_runtime::toolbox_add_tool(upeg_core::ToolMeta {
        id: TOOL_ID.into(),
        toolkit: "file_wire_test".into(),
        local_id: upeg_core::ToolId::parse_canonical_in_toolkit(TOOL_ID, "file_wire_test")
            .expect("test tool id must be canonical")
            .local()
            .to_owned(),
        tags: Vec::new(),
        display_label: "OpenAPI number constraints".into(),
        description: "OpenAPI number constraint fixture".into(),
        input_spec,
        output_spec: upeg_core::OutputSpec::empty(),
        primary_output_id: None,
        effect: upeg_core::ToolEffect::Unknown,
        presentation: None,
        source: upeg_core::Source::UserInput,
        pin: upeg_core::PinKind::Inline,
        pegboard_units: upeg_core::PegboardUnits::U1,
        invoker: upeg_core::Invoker::External,
        surfaces: vec![upeg_core::Surface::Http],
        boards: Vec::new(),
    });

    let schema = get_ok_json(router(), "/v1/openapi.json").await;
    let limit = &schema["paths"][format!("/v1/tools/{TOOL_ID}")]["post"]["requestBody"]["content"]
        ["application/json"]["schema"]["properties"]["limit"];

    assert_eq!(
        limit,
        &json!({"type": "integer", "minimum": 1, "maximum": 64, "default": 16})
    );
}
