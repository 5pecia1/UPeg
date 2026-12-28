//! Read-only catalogue, credential and log routes.

use axum::{
    Json,
    extract::{Path, State},
    http::StatusCode,
    response::Response,
};
use serde_json::{Value, json};
use upeg_core::Surface;
use upeg_runtime::{
    ToolMetaRuntimeExt, tags_for_surface, toolbox_tool_in_toolkit, toolkits_for_surface,
    tools_for_toolkit_on_surface, tools_with_tag_on_surface,
};

use crate::{adapters::credentials, app};

use super::{HttpState, not_found_response};

pub(super) async fn tools_list(State(state): State<HttpState>) -> Response {
    state
        .queries
        .respond(move |_| Json(app::tools_list_json_for_surface(Surface::Http)))
        .await
}

pub(super) async fn toolkits_list(State(state): State<HttpState>) -> Response {
    state
        .queries
        .respond(move |_| {
            Json(json!({
                "toolkits": toolkits_for_surface(Surface::Http)
                    .into_iter()
                    .map(|id| toolkit_json(&id))
                    .collect::<Vec<_>>()
            }))
        })
        .await
}

pub(super) async fn toolkit_show(
    State(state): State<HttpState>,
    Path(toolkit): Path<String>,
) -> Response {
    state
        .queries
        .respond(move |_| {
            let tools = tools_for_toolkit_on_surface(&toolkit, Surface::Http);
            if tools.is_empty() {
                return not_found_response("toolkit", &toolkit);
            }
            (StatusCode::OK, Json(toolkit_json(&toolkit)))
        })
        .await
}

pub(super) async fn toolkit_tool_show(
    State(state): State<HttpState>,
    Path((toolkit, tool)): Path<(String, String)>,
) -> Response {
    state
        .queries
        .respond(move |_| {
            match toolbox_tool_in_toolkit(&toolkit, &tool)
                .filter(|t| t.is_on_surface(Surface::Http))
            {
                Some(t) => (StatusCode::OK, Json(t.to_json_object("name"))),
                None => not_found_response("tool", &format!("{toolkit}/{tool}")),
            }
        })
        .await
}

pub(super) async fn tags_list(State(state): State<HttpState>) -> Response {
    state
        .queries
        .respond(move |_| {
            Json(json!({
                "tags": tags_for_surface(Surface::Http)
                    .into_iter()
                    .map(|tag| tag_json(&tag))
                    .collect::<Vec<_>>()
            }))
        })
        .await
}

pub(super) async fn tag_show(State(state): State<HttpState>, Path(tag): Path<String>) -> Response {
    state
        .queries
        .respond(move |_| {
            let tools = tools_with_tag_on_surface(&tag, Surface::Http);
            if tools.is_empty() {
                return not_found_response("tag", &tag);
            }
            (StatusCode::OK, Json(tag_json(&tag)))
        })
        .await
}

pub(super) async fn triggers_list(State(state): State<HttpState>) -> Response {
    state.queries.respond(move |_| {
        Json(json!({
            "triggers": upeg_runtime::registered_trigger_bindings()
                .into_iter()
                .map(|trigger| json!({
                    "toolId": trigger.tool_id,
                    "source": trigger.source,
                    "condition": trigger.condition,
                    "runtimeSupported": upeg_runtime::trigger_source_has_builtin_runtime(&trigger.source),
                    "diagnostic": upeg_runtime::trigger_source_diagnostic(&trigger.source),
                }))
                .collect::<Vec<_>>()
        }))
    }).await
}

pub(super) async fn credentials_list(State(state): State<HttpState>) -> Response {
    state
        .queries
        .respond(move |_| credentials_list_response(app::list_credentials()))
        .await
}

pub(crate) fn credentials_list_response(
    credentials: std::io::Result<Vec<credentials::CredentialRecord>>,
) -> (StatusCode, Json<Value>) {
    let credentials = match credentials {
        Ok(credentials) => credentials,
        Err(err) => return storage_error_response("read credential registry", err),
    };
    (
        StatusCode::OK,
        Json(json!({
        "credentials": credentials
            .iter()
            .map(|record| json!({
                "name": record.name,
                "type": record.value_type,
                "store": record.store,
                "env": record.env,
                "keychainService": record.keychain_service,
                "keychainAccount": record.keychain_account,
                "target": record.target,
            "status": credentials::credential_status(record),
            }))
            .collect::<Vec<_>>()
        })),
    )
}

pub(super) async fn logs_list(State(state): State<HttpState>) -> Response {
    state
        .queries
        .respond(move |_| {
            logs_list_response(crate::adapters::execution_log::read_records(
                &crate::adapters::execution_log::LogFilter {
                    limit: Some(100),
                    ..crate::adapters::execution_log::LogFilter::default()
                },
            ))
        })
        .await
}

pub(crate) fn logs_list_response(
    records: std::io::Result<Vec<crate::adapters::execution_log::ExecutionLogRecord>>,
) -> (StatusCode, Json<Value>) {
    let records = match records {
        Ok(records) => records,
        Err(err) => return storage_error_response("read execution log", err),
    };
    (StatusCode::OK, Json(json!({ "events": records })))
}

fn storage_error_response(context: &str, err: std::io::Error) -> (StatusCode, Json<Value>) {
    (
        StatusCode::INTERNAL_SERVER_ERROR,
        Json(json!({ "error": format!("{context}: {err}") })),
    )
}

/// Build the standard `404 NOT_FOUND` body used by every `*_show` and
/// `*_call` handler when a path parameter doesn't resolve to anything
/// the HTTP surface exposes. Centralizes the `"unknown {kind} \`{id}\`"`
/// error-message shape so it stays consistent across resources.
fn toolkit_json(toolkit: &str) -> Value {
    let tools = tools_for_toolkit_on_surface(toolkit, Surface::Http);
    let mut tags: Vec<String> = tools
        .iter()
        .flat_map(|t| t.tag_labels().into_iter())
        .collect();
    tags.sort();
    tags.dedup();
    json!({
        "id": toolkit,
        "tags": tags,
        "toolCount": tools.len(),
        "tools": tools.iter().map(|t| t.to_json_object("name")).collect::<Vec<_>>(),
    })
}

fn tag_json(tag: &str) -> Value {
    json!({
        "tag": tag,
        "tools": tools_with_tag_on_surface(tag, Surface::Http)
            .iter()
            .map(|t| t.to_json_object("name"))
            .collect::<Vec<_>>(),
    })
}
