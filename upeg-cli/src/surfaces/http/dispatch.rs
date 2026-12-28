//! Shared REST dispatch and caller-independent wire handling.

use axum::{
    Json,
    body::Bytes,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde_json::Value;
use upeg_runtime::{CancellationToken, ExecutionContext};

use crate::app;
use crate::domain::execution::dispatch::{Outcome, dispatch_failure, success_primary_text};
use crate::infrastructure::notify;

/// An empty body and explicit null both mean "no arguments".
pub(super) fn parse_tool_call_body(body: &Bytes) -> Result<Value, (StatusCode, Json<Value>)> {
    if body.is_empty() {
        return Ok(Value::Null);
    }
    match serde_json::from_slice::<Value>(body) {
        Ok(value) if value.is_null() || value.is_object() => Ok(value),
        Ok(_) => Err((
            StatusCode::BAD_REQUEST,
            Json(dispatch_failure(
                "invalid_request",
                "request body must be a JSON object or null (zero-arg tools may also post an empty body)",
            )
            .to_canonical_json()),
        )),
        Err(e) => Err((
            StatusCode::BAD_REQUEST,
            Json(
                dispatch_failure("invalid_json", format!("invalid JSON body: {e}"))
                    .to_canonical_json(),
            ),
        )),
    }
}

pub(super) fn buffered_tool_response(
    cancellation: &CancellationToken,
    notifications_enabled: bool,
    id: &str,
    args: Result<Value, (StatusCode, Json<Value>)>,
    context: &ExecutionContext,
    trigger: Option<&str>,
) -> Response {
    if cancellation.is_cancelled() {
        return StatusCode::NO_CONTENT.into_response();
    }
    let args = match args {
        Ok(args) => args,
        Err(response) => return response.into_response(),
    };
    let outcome = app::dispatch_tool_call(id, args, context, trigger);
    notify_outcome(notifications_enabled, id, &outcome);
    if cancellation.is_cancelled() {
        return StatusCode::NO_CONTENT.into_response();
    }
    match outcome {
        Outcome::Success(success) => (StatusCode::OK, Json(success.to_canonical_json())),
        Outcome::Failure(failure) => (
            StatusCode::UNPROCESSABLE_ENTITY,
            Json(failure.to_canonical_json()),
        ),
        Outcome::NotFound => {
            let hint = crate::unknown_tool_hint(id, Some(context.surface()));
            (
                StatusCode::NOT_FOUND,
                Json(
                    dispatch_failure(
                        "unknown_tool",
                        format!("unknown tool `{}`{hint}", crate::display_id(id)),
                    )
                    .to_canonical_json(),
                ),
            )
        }
    }
    .into_response()
}

pub(super) fn notify_outcome(enabled: bool, id: &str, outcome: &Outcome) {
    if enabled {
        match outcome {
            Outcome::Success(success) => {
                notify::fire_if(enabled, id, true, &success_primary_text(success));
            }
            Outcome::Failure(failure) => {
                notify::fire_if(enabled, id, false, &failure.error.message);
            }
            Outcome::NotFound => {}
        }
    }
}
