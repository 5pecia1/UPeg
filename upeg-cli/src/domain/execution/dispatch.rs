//! Shared Tool dispatch — single entry point that turns a `(tool_id, args)`
//! pair into a canonical result. Every surface (CLI/MCP/HTTP/TUI/daemon)
//! routes through here.
//!
//! dispatch is now uniform. Built-in tools register typed
//! `Fn(DispatchArgs) -> ToolResult` closures via
//! `upeg_runtime::register_runtime_dispatcher`, so chain Tools, WASM Toolkits,
//! and TOML-loaded External/HTTP/LLM tools all flow through the same lookup. The
//! one-time built-in registration is fired lazily by `dispatch_tool`
//! itself — tests and surfaces don't have to call it explicitly.
//!
//! registration was moved into `upeg-tools::dispatch::register_all`
//! so non-CLI surfaces (notably the wasm32 desktop UI) can wire built-ins
//! without depending on the CLI's axum/extism transitives.
//!
//! Returns `Outcome` (sentinel-style) so callers can format protocol
//! responses their own way (MCP: `content`+`isError`, HTTP: `200`+JSON
//! body, CLI: stdout+exit code).

use std::sync::{Arc, Mutex};
use std::time::Instant;

use serde_json::Value;
use upeg_core::{ProcessErrorStreams, Surface, ToolFailure, ToolResult, ToolSuccess};
use upeg_runtime::{ProgressEvent, SharedProgressSink, with_progress_sink};
use upeg_toolkit_native::RegisteredDispatch;

// Canonical output-text conversion lives in `upeg-runtime`; the CLI keeps
// these named entry points so existing callers (surfaces, adapters) don't
// have to learn a new import path.
pub use upeg_runtime::output_value_text;
pub use upeg_runtime::tool_success_primary_text as success_primary_text;

/// Where a running tool's incremental output goes on this surface.
///
/// The rule this encodes: **stdout belongs to the result.** A machine
/// reading `--json` or `--field` must never have progress text mixed
/// into what it parses, and it has no use for it anyway — so those modes
/// print nothing while the tool runs. A human running the same tool gets
/// the child's stdout *and* stderr mirrored to the terminal's stderr as
/// they arrive, prefix-free, so a ten-minute build looks alive; stdout
/// still carries exactly the final primary output it always did.
///
/// The consequence is deliberate: in the human modes a successful
/// command's stdout is seen twice — live on stderr while it runs, then
/// once more on stdout as the result. Keeping stdout a clean, single
/// representation of the result is worth the echo, and redirecting
/// stderr (`2>/dev/null`) removes it.
///
/// Not gated on `isatty`: piping progress to a file or a log collector
/// is a legitimate thing to want, and a TTY check would make the
/// behaviour untestable and surprising under `tee`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LiveOutput {
    /// Mirror chunks to this process's stderr as they arrive.
    Terminal,
    /// Print nothing while the tool runs (machine-readable modes).
    Silent,
}

/// Run `f` with this surface's live-output policy installed.
///
/// Everything dispatched inside `f` — including a `Chain` tool's steps,
/// which run on this same thread — reports through the installed sink.
/// [`LiveOutput::Silent`] installs nothing at all, so the invoker skips
/// its forwarding work entirely.
pub fn with_live_output<T>(live: LiveOutput, f: impl FnOnce() -> T) -> T {
    match live {
        LiveOutput::Silent => f(),
        LiveOutput::Terminal => {
            with_progress_sink(mirror_sink(Arc::new(Mutex::new(std::io::stderr()))), f)
        }
    }
}

/// A progress sink that writes every chunk verbatim to `writer`.
///
/// Verbatim is the whole point: the chunks already carry the child's own
/// newlines and carriage returns, so a `cargo` progress bar redraws and
/// a compiler diagnostic keeps the exact bytes a user would copy. A
/// poisoned lock or a closed pipe is swallowed — progress is
/// best-effort, and the final envelope is the contract.
pub(crate) fn mirror_sink<W>(writer: Arc<Mutex<W>>) -> SharedProgressSink
where
    W: std::io::Write + Send + 'static,
{
    Arc::new(move |event: ProgressEvent| {
        let Ok(mut writer) = writer.lock() else {
            return;
        };
        let _ = writer.write_all(event.chunk.as_bytes());
        let _ = writer.flush();
    })
}

/// Tool dispatch outcome.
#[derive(Debug, PartialEq, Eq)]
pub enum Outcome {
    /// Tool ran and returned canonical outputs.
    Success(ToolSuccess),
    /// Tool is registered but returned a canonical failure.
    Failure(ToolFailure),
    /// `id` is not in the registry at all.
    NotFound,
}

/// Run the named Tool with the given arguments.
pub fn dispatch_tool(id: &str, args: &Value) -> Outcome {
    dispatch_with(id, args, || {
        Some(upeg_toolkit_native::dispatch_registered(id, args))
    })
}

/// Apply the surface gate to the registered execution target. Hidden tools
/// produce the same outward response as unknown tools.
pub(crate) fn dispatch_tool_on_surface(id: &str, args: &Value, surface: Surface) -> Outcome {
    dispatch_with(id, args, || {
        upeg_toolkit_native::dispatch_registered_on_surface(id, args, surface)
    })
}

fn dispatch_with(
    id: &str,
    args: &Value,
    run: impl FnOnce() -> Option<RegisteredDispatch>,
) -> Outcome {
    let _project_call = match upeg_runtime::project_scope::begin_call() {
        Ok(guard) => guard,
        Err(message) => {
            return Outcome::Failure(dispatch_failure("project_switching", message.to_string()));
        }
    };
    let started = Instant::now();
    let diagnostic_context = crate::adapters::diagnostics::capture_dispatch(id, args);
    let Some(result) = run() else {
        return Outcome::NotFound;
    };
    let outcome = match result {
        RegisteredDispatch::NotFound => Outcome::NotFound,
        RegisteredDispatch::Ran(ToolResult::Success(success)) => Outcome::Success(success),
        RegisteredDispatch::Ran(ToolResult::Failure(failure)) => Outcome::Failure(failure),
        RegisteredDispatch::Unimplemented => Outcome::Failure(dispatch_failure(
            "dispatch_not_implemented",
            format!("dispatch not implemented for `{id}`"),
        )),
    };
    crate::adapters::execution_log::record_dispatch(id, args, &outcome, started.elapsed());
    crate::adapters::diagnostics::record_dispatch(diagnostic_context, &outcome);
    outcome
}

impl Outcome {
    pub fn primary_text(&self) -> Option<String> {
        match self {
            Self::Success(success) => Some(success_primary_text(success)),
            Self::Failure(failure) => Some(failure.error.message.clone()),
            Self::NotFound => None,
        }
    }
}

/// Label prefixing each captured stream in the human-readable failure
/// rendering.
const STDERR_DIAGNOSTIC_LABEL: &str = "stderr:";
const STDOUT_DIAGNOSTIC_LABEL: &str = "stdout:";

/// Full operator-facing text for a failure: the tool's own message,
/// followed by whatever the child process wrote.
///
/// Every non-JSON surface uses this one renderer so a `cargo clippy`
/// failure reads the same in the shell, in the TUI, and in an MCP
/// client. Streams are labeled but not indented — compiler diagnostics
/// are meant to be copied verbatim.
#[must_use]
pub fn failure_text(failure: &ToolFailure) -> String {
    let mut text = failure.error.message.clone();
    let Some(streams) = ProcessErrorStreams::from_details(failure.error.details.as_ref()) else {
        return text;
    };
    for (label, stream) in [
        (STDERR_DIAGNOSTIC_LABEL, &streams.stderr),
        (STDOUT_DIAGNOSTIC_LABEL, &streams.stdout),
    ] {
        if stream.is_empty() {
            continue;
        }
        text.push('\n');
        text.push_str(label);
        text.push('\n');
        text.push_str(stream.trim_end_matches('\n'));
    }
    text
}

pub fn dispatch_failure(code: impl Into<String>, message: impl Into<String>) -> ToolFailure {
    upeg_core::ToolFailure {
        error: upeg_core::ToolError {
            code: code.into(),
            message: message.into(),
            details: None,
        },
    }
}

#[allow(
    clippy::unreachable,
    reason = "cli.text_result is a fixed valid runtime text result id, so fallback success cannot fail"
)]
pub fn text_success(text: impl Into<String>) -> ToolSuccess {
    match upeg_runtime::single_text_result("cli.text_result", Ok(text.into())) {
        ToolResult::Success(success) => success,
        ToolResult::Failure(_) => unreachable!("fallback text success cannot fail"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use upeg_runtime::{ProgressReporter, ProgressStream};

    fn mirrored_text(live_body: impl FnOnce(&Arc<Mutex<Vec<u8>>>)) -> String {
        let buffer = Arc::new(Mutex::new(Vec::new()));
        live_body(&buffer);
        let bytes = buffer.lock().expect("mirror buffer lock").clone();
        String::from_utf8(bytes).expect("mirror buffer is UTF-8")
    }

    #[test]
    fn mirror_sink_appends_chunks_verbatim() {
        let text = mirrored_text(|buffer| {
            let reporter = ProgressReporter::new(mirror_sink(Arc::clone(buffer)));
            reporter.report(ProgressStream::Stderr, "compiling\n".to_string());
            reporter.report(ProgressStream::Stdout, "done\n".to_string());
        });

        assert_eq!(text, "compiling\ndone\n");
    }

    #[test]
    fn silent_mode_installs_no_sink() {
        let installed = with_live_output(LiveOutput::Silent, || {
            upeg_runtime::active_progress_sink().is_some()
        });
        assert!(
            !installed,
            "the --json/--field path is machine-facing and leaks nothing"
        );
    }

    #[test]
    fn terminal_mode_installs_sink_during_dispatch() {
        let installed = with_live_output(LiveOutput::Terminal, || {
            upeg_runtime::active_progress_sink().is_some()
        });
        assert!(installed);
        assert!(
            upeg_runtime::active_progress_sink().is_none(),
            "the sink must not outlive the call scope"
        );
    }

    #[test]
    fn hex_to_decimal_success() {
        let outcome = dispatch_tool("num.hex_to_decimal", &json!({"input": "0xff"}));
        assert_eq!(outcome.primary_text().as_deref(), Some("255"));
    }

    #[test]
    fn hex_to_decimal_tool_error() {
        match dispatch_tool("num.hex_to_decimal", &json!({"input": "0xZZ"})) {
            Outcome::Failure(failure) => assert!(failure.error.message.contains("invalid hex")),
            other => panic!("expected ToolError, got {other:?}"),
        }
    }

    #[test]
    fn unknown_tool_returns_not_found() {
        assert_eq!(dispatch_tool("no.such.tool", &json!({})), Outcome::NotFound);
    }

    #[test]
    fn base64_round_trip() {
        let enc = dispatch_tool("convert.base64_encode", &json!({"input": "hello"}));
        assert_eq!(enc.primary_text().as_deref(), Some("aGVsbG8="));
        let dec = dispatch_tool("convert.base64_decode", &json!({"input": "aGVsbG8="}));
        assert_eq!(dec.primary_text().as_deref(), Some("hello"));
    }

    #[test]
    fn missing_required_arg_fails_schema_validation() {
        match dispatch_tool("num.hex_to_decimal", &json!({})) {
            Outcome::Failure(failure) => assert!(failure.error.message.contains("is required")),
            other => panic!("expected ToolError, got {other:?}"),
        }
    }

    #[test]
    fn uuid_v7_returns_36_char_canonical_string() {
        match dispatch_tool("id.uuid_v7", &json!({})) {
            Outcome::Success(success) => {
                let s = success_primary_text(&success);
                assert_eq!(s.len(), 36);
                assert_eq!(s.chars().nth(14), Some('7'));
            }
            other => panic!("expected Ok, got {other:?}"),
        }
    }

    /// Register a runtime tool + dispatcher and confirm `dispatch_tool` routes
    /// to it. This is the runtime adapter contract: a tool added at runtime
    /// (TOML/WASM) must be callable without touching the hardcoded match.
    #[test]
    fn dispatch_routes_to_runtime_dispatcher_for_non_builtin() {
        let id = "test.dispatch.runtime_echo";
        upeg_runtime::toolbox_add_tool(upeg_core::ToolMeta {
            id: id.into(),
            toolkit: "test".into(),
            local_id: upeg_core::ToolId::parse_canonical_in_toolkit(id, "test")
                .expect("test ToolMeta id must be canonical")
                .local()
                .to_owned(),
            tags: Vec::new(),
            display_label: "Test tool".into(),
            description: String::new(),
            input_spec: upeg_core::InputSpec::empty(),
            output_spec: upeg_core::OutputSpec::empty(),
            primary_output_id: None,
            effect: upeg_core::ToolEffect::Unknown,
            presentation: None,
            source: upeg_core::Source::UserInput,
            pin: upeg_core::PinKind::Inline,
            pegboard_units: upeg_core::PegboardUnits::U1,
            invoker: upeg_core::Invoker::Function,
            surfaces: upeg_core::ALL_SURFACES.to_vec(),
            boards: Vec::new(),
        });
        upeg_runtime::register_single_text_runtime_dispatcher(id, |args| {
            let s = args.get("msg").and_then(|v| v.as_str()).unwrap_or("");
            Ok(format!("got: {s}"))
        });

        let outcome = dispatch_tool(id, &json!({"msg": "ping"}));
        assert_eq!(outcome.primary_text().as_deref(), Some("got: ping"));
    }

    #[test]
    fn dispatch_propagates_runtime_dispatcher_errors_as_tool_errors() {
        let id = "test.dispatch.runtime_err";
        upeg_runtime::toolbox_add_tool(upeg_core::ToolMeta {
            id: id.into(),
            toolkit: "test".into(),
            local_id: upeg_core::ToolId::parse_canonical_in_toolkit(id, "test")
                .expect("test ToolMeta id must be canonical")
                .local()
                .to_owned(),
            tags: Vec::new(),
            display_label: "Test tool".into(),
            description: String::new(),
            input_spec: upeg_core::InputSpec::empty(),
            output_spec: upeg_core::OutputSpec::empty(),
            primary_output_id: None,
            effect: upeg_core::ToolEffect::Unknown,
            presentation: None,
            source: upeg_core::Source::UserInput,
            pin: upeg_core::PinKind::Inline,
            pegboard_units: upeg_core::PegboardUnits::U1,
            invoker: upeg_core::Invoker::Function,
            surfaces: upeg_core::ALL_SURFACES.to_vec(),
            boards: Vec::new(),
        });
        upeg_runtime::register_single_text_runtime_dispatcher(id, |_| Err("plugin said no".into()));

        match dispatch_tool(id, &json!({})) {
            Outcome::Failure(failure) => assert_eq!(failure.error.message, "plugin said no"),
            other => panic!("expected ToolError, got {other:?}"),
        }
    }

    #[test]
    fn builtin_registration_is_idempotent() {
        // Two calls in a row must be cheap and must leave the registry
        // pointing at the same closures (last write wins, same closure body
        // each time → equivalent behavior).
        upeg_toolkit_native::register_native_toolkits().expect("register builtins");
        upeg_toolkit_native::register_native_toolkits().expect("register builtins");
        // After init, hex_to_decimal resolves through try_runtime_dispatch — proves
        // the built-in took the runtime-dispatcher path rather than the old
        // hardcoded match.
        let r = upeg_runtime::try_runtime_dispatch("num.hex_to_decimal", &json!({"input": "0x10"}));
        assert_eq!(r.map(upeg_runtime::tool_result_text), Some(Ok("16".into())));
    }

    #[test]
    fn dispatch_without_runtime_dispatcher_returns_not_implemented() {
        // Tool is in the toolbox but has no dispatcher and isn't a built-in.
        let id = "test.dispatch.no_handler";
        upeg_runtime::toolbox_add_tool(upeg_core::ToolMeta {
            id: id.into(),
            toolkit: "test".into(),
            local_id: upeg_core::ToolId::parse_canonical_in_toolkit(id, "test")
                .expect("test ToolMeta id must be canonical")
                .local()
                .to_owned(),
            tags: Vec::new(),
            display_label: "Test tool".into(),
            description: String::new(),
            input_spec: upeg_core::InputSpec::empty(),
            output_spec: upeg_core::OutputSpec::empty(),
            primary_output_id: None,
            effect: upeg_core::ToolEffect::Unknown,
            presentation: None,
            source: upeg_core::Source::UserInput,
            pin: upeg_core::PinKind::Inline,
            pegboard_units: upeg_core::PegboardUnits::U1,
            invoker: upeg_core::Invoker::Function,
            surfaces: upeg_core::ALL_SURFACES.to_vec(),
            boards: Vec::new(),
        });
        match dispatch_tool(id, &json!({})) {
            Outcome::Failure(failure) => assert!(
                failure.error.message.contains("dispatch not implemented"),
                "expected `not implemented`, got: {}",
                failure.error.message,
            ),
            other => panic!("expected ToolError, got {other:?}"),
        }
    }
}
