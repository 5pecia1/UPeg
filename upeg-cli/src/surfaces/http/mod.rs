//! HTTP surface (PRD §6.8, §5.6, §5.7).
//!
//! One axum listener, three shapes: `/v1/*` REST resources for
//! scripts/browsers/SDKs, `/mcp` JSON-RPC 2.0 (Streamable HTTP — see
//! [`rpc`], [`mcp_sse`]), and `/healthz` liveness. `/v1/*` is always
//! served while a host runs — starting the host is the explicit
//! activation. The route inventory is `GET /v1/openapi.json`, not docs.
//!
//! Response rules: browse routes answer JSON; a Tool call answers
//! `{ "result": … }`, errors `{ "error": … }` with 400/404/422; a
//! Board call rejects unpinned Tools and injects `_upeg` plus the
//! project-manifest path. `/v1/credentials`·`/v1/logs`·`/v1/triggers`
//! are metadata-only — never secret or argument values. `/healthz`
//! answers without auth and exposes only name, version, and the
//! `importsPending`/`mcpImports` counts — never token, ports, upstreams.
//!
//! Streaming: `POST …/stream` answers `application/x-ndjson` — `chunk` /
//! `dropped` / `result` lines, `seq` gapless per call across both
//! streams and all chain steps, the last line always `result`, a fixed
//! per-call byte budget for slow consumers, and body drop =
//! cancellation. Only `External` produces chunks; other invokers emit
//! the single `result` line. See [`stream`], [`cancel_on_drop`].
//!
//! Authentication: `Authorization: Bearer <token>` on every route but
//! `/healthz`, compared in constant time. Two token kinds — operator
//! (from `server.json`, or injected via `UPEG_HTTP_TOKEN`/`--token-file`)
//! and agent (`UPEG_HTTP_AGENT_TOKENS`) — stamp `_upeg.principal.role`
//! `operator`/`agent` respectively; an unauthenticated caller is
//! `agent`. Both pass the bearer gate; only operator may set
//! `X-Upeg-Origin-Surface` (`cli`/`tui`; anything else behaves as
//! absent and stamps `http`) or cross a Chain approval barrier. `/mcp`
//! stamps surface `mcp` always — no header moves it. See
//! [`origin_surface`], [`crate::infrastructure::auth`].
//!
//! Origin/Host + CORS ([`cors`], [`bind_policy`]): allowed by default =
//! every `chrome-extension://` origin and loopback origins; arbitrary
//! web origins need an exact-match `--cors-origin` (no wildcards).
//! `OPTIONS` preflight short-circuits before auth — the data plane
//! always requires the token. Allowed request headers: `Authorization`,
//! `Content-Type`, `Mcp-Session-Id`, `X-Upeg-Board`; exposed response
//! header: `Mcp-Session-Id`; `X-Upeg-Origin-Surface` is never opened to
//! browsers. Anti-rebinding holds independently of CORS — a disallowed
//! `Origin` or a non-loopback `Host` is rejected server-side.
//! Non-loopback binds need `UPEG_HTTP_ALLOW_NON_LOOPBACK=1` plus an
//! injected (never generated) token.
//!
//! Lifecycle: [`serve_with_options`] is the canonical entrypoint;
//! ephemeral bind `127.0.0.1:0` is the default — `--addr` matters only
//! for non-loopback deployments.

use std::net::SocketAddr;
use std::sync::Arc;

use crate::domain::execution::dispatch::dispatch_failure;
use crate::infrastructure::{auth, discovery, mcp_imports};
use axum::{
    Json, Router,
    body::Bytes,
    extract::{DefaultBodyLimit, Path, Request, State},
    http::{HeaderMap, StatusCode, header},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::get,
};
use serde_json::{Value, json};
use tokio::sync::watch;
use upeg_runtime::ExecutionContext;
/// Default loopback bind. Used when no `--addr` flag is passed; ephemeral
/// port discovered via `local_addr()` and written to `server.json`.
pub const DEFAULT_BIND: &str = "127.0.0.1:0";

pub(crate) const MAX_HTTP_REQUEST_BODY_BYTES: usize = 1_000_000;

/// All options for starting an HTTP server. Default = ephemeral
/// loopback bind + auto-generated bearer + discovery publish.
///
/// Callers (the `upeg http` subcommand, the Flutter desktop tray via
/// upeg-frb) construct one of these and hand it to [`serve_with_options`]
/// — keeping the "who can host" decision out of this module.
#[derive(Debug, Clone)]
pub struct ServerOptions {
    pub addr: String,
    pub token: auth::ResolvedToken,
    pub publish_discovery: bool,
    /// Consent to a non-loopback bind (the in-process twin of the
    /// `UPEG_HTTP_ALLOW_NON_LOOPBACK` env var). Consent alone is not
    /// enough — the token must also be injected ([`bind_policy`]) — and
    /// it changes nothing for a loopback bind: the Origin/Host guard is
    /// skipped only when the listener actually binds off loopback.
    pub allow_non_loopback: bool,
    /// PRD §5.9 — fire OS notifications on tool dispatch outcomes.
    /// The desktop tray enables this option. The host only formats
    /// notification text when enabled.
    pub notifications_enabled: bool,
    /// Extra web origins (`--cors-origin`, exact match, no wildcard)
    /// allowed to call the REST data plane from a browser. Loopback
    /// and `chrome-extension://` origins are always allowed regardless
    /// of this list — see [`cors::OriginPolicy`]. Validated (rejecting
    /// `*` and scheme-less values) when the server actually binds.
    pub cors_origins: Vec<String>,
    /// RC-6 disable-teardown policy (PRD §5.9): how this bring-up lane
    /// came up. Stamped into the published `server.json` (see
    /// [`discovery::ServerInfo::with_origin`]) so a later disable can
    /// decide whether to auto-stop the host.
    pub origin: discovery::HostOrigin,
}

impl ServerOptions {
    /// Construct with default token (auto-generated) and discovery
    /// publish enabled — the data-plane default. In-process desktop
    /// embed, so `origin` is always [`discovery::HostOrigin::Embedded`]
    /// — never pid-killed by the RC-6 teardown policy (it IS the
    /// desktop process).
    pub fn loopback_ephemeral() -> std::io::Result<Self> {
        Ok(Self {
            addr: DEFAULT_BIND.to_string(),
            token: auth::resolve_token(None, None)?,
            publish_discovery: true,
            allow_non_loopback: false,
            notifications_enabled: false,
            cors_origins: Vec::new(),
            origin: discovery::HostOrigin::Embedded,
        })
    }

    /// Builder-style toggle for [`Self::notifications_enabled`].
    #[must_use]
    pub fn with_notifications(mut self, enabled: bool) -> Self {
        self.notifications_enabled = enabled;
        self
    }
}

#[derive(Clone)]
struct HttpState {
    /// The bearer tokens this host answers to, and the authority each
    /// one proves ([`auth::HostTokens`]). One field rather than two so
    /// "is this request authenticated" and "as whom" can never be
    /// answered against different data.
    tokens: Arc<auth::HostTokens>,
    /// When true, skip the Origin/Host loopback check (non-loopback
    /// deployment opted in via env var).
    skip_origin_guard: bool,
    /// Materialized from [`ServerOptions::notifications_enabled`].
    notifications_enabled: bool,
    /// Single source of truth for "which browser Origins may reach
    /// this surface" — read by both the CORS layer and [`origin_guard`]
    /// so the two can never disagree. See [`cors`] module doc.
    origin_policy: Arc<cors::OriginPolicy>,
    dispatch: work::WorkPool,
    queries: work::WorkPool,
    shutdown: Option<watch::Receiver<bool>>,
}

impl HttpState {
    fn new(
        tokens: auth::HostTokens,
        skip_origin_guard: bool,
        notifications_enabled: bool,
        origin_policy: cors::OriginPolicy,
    ) -> Self {
        let parallelism =
            std::thread::available_parallelism().map_or(MIN_DISPATCH_SLOTS, usize::from);
        Self {
            tokens: Arc::new(tokens),
            skip_origin_guard,
            notifications_enabled,
            origin_policy: Arc::new(origin_policy),
            dispatch: work::WorkPool::new(
                parallelism.clamp(MIN_DISPATCH_SLOTS, MAX_DISPATCH_SLOTS),
            ),
            queries: work::WorkPool::new(QUERY_SLOTS),
            shutdown: None,
        }
    }
}

const BEARER_PREFIX: &str = "Bearer ";
const MIN_DISPATCH_SLOTS: usize = 4;
const MAX_DISPATCH_SLOTS: usize = 16;
const QUERY_SLOTS: usize = 4;

/// Request header carrying an optional board scope on `/mcp` JSON-RPC
/// requests. Set by the `upeg mcp --board <b>` proxy so the host-side
/// dispatch keeps the same pin gate + preset merge the stdio server
/// applies in-process.
pub(crate) const BOARD_SCOPE_HEADER: &str = "x-upeg-board";
/// Caller working directory used by an attached CLI readiness probe. This is
/// the same execution context key that attached dispatch supplies in its body.
pub(crate) const READINESS_CWD_HEADER: &str = "x-upeg-readiness-cwd";

mod bind_policy;
mod cancel_on_drop;
mod catalog;
mod cors;
mod dispatch;
mod interface_inventory;
mod origin_surface;
mod pairing;
mod readiness;
mod work;
#[cfg(test)]
use catalog::{credentials_list_response, logs_list_response};
use dispatch::{buffered_tool_response, parse_tool_call_body};
pub(crate) use interface_inventory::interface_inventory_entries;
pub(crate) use origin_surface::ORIGIN_SURFACE_HEADER;
use origin_surface::{origin_surface_from_headers, principal_from_headers, principal_on_surface};
pub(crate) use pairing::pairing_status_block;
pub(crate) use work::{HOST_BUSY_CODE, HOST_BUSY_MESSAGE};

/// Build the canonical router. A [`auth::HostTokens`] holding no tokens
/// at all means "no bearer required" — used only by the legacy
/// [`router`] entry point that some tests still use.
fn router_with_state(state: HttpState) -> Router {
    let _ = upeg_toolkit_native::register_native_toolkits();
    // The CORS layer is the OUTERMOST `.layer()` call (added last — in
    // axum/tower, the last-added layer wraps every prior one, so it
    // sees the request first). That lets `tower_http`'s built-in
    // preflight short-circuit answer `OPTIONS` before it ever reaches
    // `require_bearer`: per the Fetch spec a CORS preflight carries no
    // credentials, so it must succeed without a bearer token, but it
    // must not leak data either — the layer only ever adds response
    // headers, it never bypasses `origin_guard`/`require_bearer` for
    // non-OPTIONS requests. See `surfaces/http/cors.rs`.
    let cors_layer = state.origin_policy.cors_layer();
    Router::new()
        .route("/healthz", get(healthz))
        .merge(rest_routes())
        .merge(mcp_routes())
        .layer(DefaultBodyLimit::max(MAX_HTTP_REQUEST_BODY_BYTES))
        .layer(middleware::from_fn_with_state(state.clone(), origin_guard))
        .layer(middleware::from_fn_with_state(
            state.clone(),
            require_bearer,
        ))
        .layer(middleware::from_fn(pause_guard))
        .layer(cors_layer)
        .with_state(state)
}

/// Iter-pre-tray-era entrypoint kept for tests and the no-auth bring-up
/// path. Production must call [`serve_with_options`].
pub fn router() -> Router {
    router_with_state(HttpState::new(
        auth::HostTokens::with_agents("", Vec::new()),
        true,
        false,
        cors::OriginPolicy::default(),
    ))
}

/// Bearer-guarded twin of [`router`], for tests outside this module that
/// need the authenticated paths (the origin-surface header is only
/// honored on an authenticated request, so an unauthenticated router
/// cannot exercise it at all).
#[cfg(test)]
pub(crate) fn router_with_token(token: &str) -> Router {
    router_with_tokens(auth::HostTokens::with_agents(token, Vec::new()))
}

/// Bearer-guarded router with an explicit token set, so a test can give
/// the host an agent token as well as the operator one.
#[cfg(test)]
pub(crate) fn router_with_tokens(tokens: auth::HostTokens) -> Router {
    router_with_state(HttpState::new(
        tokens,
        true,
        false,
        cors::OriginPolicy::default(),
    ))
}

#[derive(serde::Deserialize)]
struct HeartbeatBody {
    client_id: String,
    #[serde(default)]
    label: String,
}

async fn clients_heartbeat(body: Bytes) -> impl IntoResponse {
    let parsed: HeartbeatBody = match serde_json::from_slice(&body) {
        Ok(b) => b,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "error": format!("invalid heartbeat body: {e}") })),
            );
        }
    };
    let label = if parsed.label.trim().is_empty() {
        "unknown".to_string()
    } else {
        parsed.label
    };
    crate::infrastructure::clients::record_heartbeat(parsed.client_id, label);
    (StatusCode::OK, Json(json!({ "ok": true })))
}

async fn clients_list() -> Json<Value> {
    Json(json!({ "clients": crate::infrastructure::clients::live_clients() }))
}

fn mcp_routes() -> Router<HttpState> {
    rpc::routes()
}

// === Middleware ===

/// Every non-`/healthz` route requires a bearer this host recognizes —
/// the operator token, or one of the configured agent tokens.
///
/// Both kinds pass this gate: authentication and authority are separate
/// questions, and the second one is answered per route by
/// [`origin_surface::principal_from_headers`]. An agent token buys entry
/// to the data plane and nothing else — it cannot claim an origin
/// surface, and it cannot approve a gated Chain step.
async fn require_bearer(State(state): State<HttpState>, request: Request, next: Next) -> Response {
    if request.uri().path() == "/healthz" || !state.tokens.requires_bearer() {
        return next.run(request).await;
    }
    if !state
        .tokens
        .accepts(bearer_token(request.headers()).unwrap_or_default())
    {
        return (
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "unauthorized" })),
        )
            .into_response();
    }
    next.run(request).await
}

/// PRD §5.9 Pause: while the process pause flag is set, respond with
/// `401 Paused` to every non-`/healthz` request. Discovery stays
/// published so other surfaces still see the host endpoint and can
/// flag the "paused" state to the user. The flag is process-local
/// (see [`crate::infrastructure::pause`]) — no filesystem state.
async fn pause_guard(request: Request, next: Next) -> Response {
    if pause_decision(request.uri().path(), crate::is_paused()) {
        return (StatusCode::UNAUTHORIZED, Json(json!({ "error": "paused" }))).into_response();
    }
    next.run(request).await
}

/// Pure decision helper: returns `true` when the middleware should
/// reject the request with `401 Paused`. `/healthz` is always
/// allowed so liveness probes still work while paused.
fn pause_decision(uri_path: &str, paused: bool) -> bool {
    uri_path != "/healthz" && paused
}

async fn origin_guard(State(state): State<HttpState>, request: Request, next: Next) -> Response {
    if state.skip_origin_guard || request.uri().path() == "/healthz" {
        return next.run(request).await;
    }
    if !origin_and_host_allowed(request.headers(), &state.origin_policy) {
        return (
            StatusCode::FORBIDDEN,
            Json(json!({ "error": "origin not allowed (loopback only)" })),
        )
            .into_response();
    }
    next.run(request).await
}

/// The bearer credential a request presents, or `None` when it presents
/// none. Extraction only — comparing it against this host's tokens is
/// [`auth::HostTokens`]'s job, which does it in constant time.
fn bearer_token(headers: &HeaderMap) -> Option<&str> {
    headers
        .get(header::AUTHORIZATION)?
        .to_str()
        .ok()?
        .strip_prefix(BEARER_PREFIX)
}

/// The authority this request proves, or `None` when it authenticates as
/// nobody (no bearer, an unrecognized one, or a tokenless host that can
/// vouch for no one).
fn bearer_role(state: &HttpState, headers: &HeaderMap) -> Option<upeg_core::PrincipalRole> {
    state.tokens.role_for(bearer_token(headers)?)
}

/// Allow if Origin header is absent (typical for `curl`/scripts) OR if
/// `policy` allows it (chrome-extension, loopback, or the configured
/// web-origin allowlist — see `surfaces/http/cors.rs`). Same
/// loopback rule for Host. Browsers always send Origin on
/// cross-origin requests, so a foreign-Origin request is rejected even
/// if it shares loopback. PRD §5.4.
///
/// This is the enforcement half of the CORS story: the `tower_http`
/// CORS layer (`cors::OriginPolicy::cors_layer`) only controls what a
/// *browser* will expose to page JS. A non-browser HTTP client ignores
/// missing CORS headers entirely, so this guard — not the CORS layer —
/// is what actually keeps a foreign Origin from reaching the data
/// plane. Both consult the same [`cors::OriginPolicy`] so they can
/// never disagree about which origins are in scope.
fn origin_and_host_allowed(headers: &HeaderMap, policy: &cors::OriginPolicy) -> bool {
    if let Some(raw) = headers.get("origin")
        && let Ok(value) = raw.to_str()
        && !policy.allows(value)
    {
        return false;
    }
    if let Some(raw) = headers.get("host")
        && let Ok(value) = raw.to_str()
        && !cors::is_loopback_authority(value)
    {
        return false;
    }
    true
}

// === Routes ===

/// Product name reported by [`healthz`]. Constant (not a magic
/// string) because it's compared against in tests and quoted in the
/// pairing-hint doc.
const PRODUCT_NAME: &str = "upeg";

/// Unauthenticated liveness probe AND pairing hint (Task B1): a
/// browser surface (PWA, chrome-ext popup) can `fetch('/healthz')`
/// before the user has pasted a token to learn "an upeg host is here",
/// without exposing the token or any tool data. Kept unauthenticated
/// and Origin/Host-guard-exempt (see [`origin_guard`]) so this
/// detection works even pre-pairing.
///
/// There is no service-desired field: a running host always serves
/// `/v1/*`. Starting the host process IS the explicit activation
/// (FR-16); loopback-first binding is unchanged.
///
/// It also carries `importsPending` and import counts. The host registers
/// MCP imports in the background, so during startup `/v1/tools` and
/// `/mcp`'s `tools/list` are short of the imported tools. This is the
/// channel for clients that poll; one that holds a `GET /mcp` stream is
/// *told* when the window closes instead
/// (`upeg_cli::surfaces` module docs). Counts only, never upstream
/// names: the route is unauthenticated.
async fn healthz() -> Json<Value> {
    Json(healthz_body(mcp_imports::import_phase()))
}

/// Pure body builder for [`healthz`] — the phase comes in as an
/// argument so the shape is testable without a running host.
fn healthz_body(phase: mcp_imports::McpImportPhase) -> Value {
    let mut body = json!({
        "name": PRODUCT_NAME,
        "version": env!("CARGO_PKG_VERSION"),
    });
    if let Some(object) = body.as_object_mut() {
        object.append(&mut mcp_imports::healthz_fields(phase));
    }
    body
}

use boards::{board_show, board_tools_call, boards_list};

async fn tools_call(
    State(state): State<HttpState>,
    Path(id): Path<String>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    let surface = origin_surface_from_headers(&state, &headers);
    let context =
        ExecutionContext::global(surface).with_principal(principal_from_headers(&state, &headers));
    let notifications = state.notifications_enabled;
    state
        .dispatch
        .respond(move |cancel| {
            buffered_tool_response(
                cancel,
                notifications,
                &id,
                parse_tool_call_body(&body),
                &context,
                None,
            )
        })
        .await
}

/// `POST /v1/trigger/{id}`
///
/// The surface is the request's own, exactly as on [`tools_call`]: a
/// webhook is still delivered over this listener, but an attached local
/// client firing its own trigger is the caller its header declares. It
/// is resolved once and used for the context *and* the principal, so
/// `_upeg.surface` and `_upeg.principal.surface` cannot name two
/// different callers.
async fn trigger_call(
    State(state): State<HttpState>,
    Path(id): Path<String>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    let surface = origin_surface_from_headers(&state, &headers);
    let context =
        ExecutionContext::global(surface).with_principal(principal_from_headers(&state, &headers));
    let notifications = state.notifications_enabled;
    state
        .dispatch
        .respond(move |cancel| {
            if !has_webhook_trigger(&id) {
                return (
                    StatusCode::NOT_FOUND,
                    Json(
                        dispatch_failure(
                            "unknown_trigger",
                            format!("unknown webhook trigger `{}`", crate::display_id(&id)),
                        )
                        .to_canonical_json(),
                    ),
                )
                    .into_response();
            }
            let trigger = upeg_runtime::webhook_trigger_label(&id);
            buffered_tool_response(
                cancel,
                notifications,
                &id,
                parse_tool_call_body(&body),
                &context,
                trigger.as_deref(),
            )
        })
        .await
}

fn has_webhook_trigger(id: &str) -> bool {
    upeg_runtime::trigger_bindings_for(id)
        .iter()
        .any(|trigger| trigger.source.trim() == "webhook")
}

fn not_found_response(kind: &str, id: &str) -> (StatusCode, Json<Value>) {
    (
        StatusCode::NOT_FOUND,
        Json(json!({ "error": format!("unknown {kind} `{id}`") })),
    )
}

// === Bind & serve ===

/// Canonical entrypoint. Honors every field of [`ServerOptions`]:
/// bind, bearer token, discovery publish, non-loopback consent.
pub fn serve_with_options(opts: ServerOptions) -> std::io::Result<()> {
    serve_inner(opts, |_| {})
}

/// Same as [`serve_with_options`] but also accepts a notification
/// channel that fires once the listener has bound and the discovery
/// file is published. Used by the Flutter desktop tray (via upeg-frb)
/// to spawn the server on a worker thread and continue UI initialization
/// once the endpoint is known. The channel sends the bound endpoint
/// string.
pub fn serve_with_ready(
    opts: ServerOptions,
    ready: std::sync::mpsc::Sender<std::io::Result<String>>,
) -> std::io::Result<()> {
    serve_inner(opts, move |result| {
        let _ = ready.send(result.map(str::to_string));
    })
}

/// Common server bootstrap. Both public entrypoints differ only in how
/// they react to the listener becoming ready (or failing to bind) — a
/// FnOnce callback receives the eventual outcome so each wrapper can
/// dispatch the signal in its own way (no-op for the CLI, channel
/// `Sender::send` for the tray-attached desktop UI).
fn serve_inner<R>(opts: ServerOptions, on_ready: R) -> std::io::Result<()>
where
    R: FnOnce(std::io::Result<&str>) + Send + 'static,
{
    // Policy is decided from the address that will actually be bound,
    // not from the consent flag: consent without a non-loopback bind
    // must neither skip the origin guard nor suppress discovery.
    let consent = opts.allow_non_loopback || bind_policy::consent_from_env();
    let non_loopback = match bind_policy::evaluate(&opts.addr, consent, opts.token.source) {
        Ok(scope) => scope == bind_policy::BindScope::NonLoopback,
        Err(refusal) => {
            let e = refusal.into_error(&opts.addr);
            on_ready(Err(std::io::Error::new(e.kind(), e.to_string())));
            return Err(e);
        }
    };
    let origin_policy = match cors::OriginPolicy::new(opts.cors_origins.clone()) {
        Ok(policy) => policy,
        Err(e) => {
            let err = std::io::Error::new(std::io::ErrorKind::InvalidInput, e.to_string());
            on_ready(Err(std::io::Error::new(err.kind(), err.to_string())));
            return Err(err);
        }
    };

    let mut state = HttpState::new(
        auth::HostTokens::new(opts.token.token.as_str()),
        non_loopback,
        opts.notifications_enabled,
        origin_policy,
    );
    let publish = effective_publish(&opts, non_loopback);

    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()?;

    runtime.block_on(async move {
        let listener = match tokio::net::TcpListener::bind(&opts.addr).await {
            Ok(l) => l,
            Err(e) => {
                on_ready(Err(std::io::Error::new(e.kind(), e.to_string())));
                return Err(e);
            }
        };
        let bound: SocketAddr = listener.local_addr()?;
        let endpoint = format!("http://{bound}");
        let signal = match shutdown_signal() {
            Ok(signal) => signal,
            Err(e) => {
                on_ready(Err(std::io::Error::new(e.kind(), e.to_string())));
                return Err(e);
            }
        };
        let (shutdown, stopped) = watch::channel(false);
        state.shutdown = Some(stopped.clone());

        // Discovery: best-effort UNLESS a live owner already holds the
        // `create_new` mutex while this lane intended to be discoverable
        // — that combination means a second, undiscoverable host would
        // otherwise start serving (RC-7), so `publish_failure_action`
        // aborts instead. Every other failure only affects auto-attach,
        // not the listener — log and continue.
        let _discovery_guard = if publish {
            let info = discovery::ServerInfo::with_origin(
                &endpoint,
                opts.token.token.clone(),
                opts.origin,
            );
            match discovery::publish(&info) {
                Ok(guard) => Some(guard),
                Err(e) => match publish_failure_action(publish, e.kind()) {
                    PublishFailure::Abort => {
                        let abort_err = std::io::Error::new(
                            e.kind(),
                            format!(
                                "upeg http: another host already owns discovery; \
                                 refusing to serve as a headless duplicate ({e})"
                            ),
                        );
                        on_ready(Err(std::io::Error::new(
                            abort_err.kind(),
                            abort_err.to_string(),
                        )));
                        return Err(abort_err);
                    }
                    PublishFailure::Tolerate => {
                        eprintln!("upeg http: discovery publish skipped ({e})");
                        None
                    }
                },
            }
        } else {
            None
        };

        let _status_guard = upeg_runtime::mark_http_active();
        let imports = if opts.origin == discovery::HostOrigin::Explicit {
            mcp_imports::spawn_scoped_load(stopped)
        } else {
            None
        };
        let _ = startup_log(&mut std::io::stderr().lock(), &opts, &endpoint, publish);
        on_ready(Ok(&endpoint));

        let signal_shutdown = shutdown.clone();
        let result = axum::serve(listener, router_with_state(state))
            .with_graceful_shutdown(async move {
                signal.await;
                signal_shutdown.send_replace(true);
            })
            .await;
        shutdown.send_replace(true);
        if let Some(imports) = imports {
            let _ = imports.await;
        }
        result
    })
}

/// Effective discovery-publish decision: intent (`opts.publish_discovery`)
/// gated by the non-loopback rule (`publish_discovery_allowed`). The
/// single source of truth used by both serve paths and the startup
/// logger so the message can never disagree with what actually happened.
fn effective_publish(opts: &ServerOptions, non_loopback: bool) -> bool {
    opts.publish_discovery && publish_discovery_allowed(non_loopback)
}

/// What a `discovery::publish` failure should do to this serve lane.
/// `Abort` only when this lane actually intended to be the discoverable
/// host AND a live owner already holds the `create_new` mutex
/// (`AlreadyExists`) — serving on in that case would leave a second,
/// undiscoverable ("headless") host process running (RC-7). Every
/// other failure (permission errors, or a lane that never intended to
/// publish) is `Tolerate`: log and keep serving, matching the
/// pre-existing best-effort discovery contract.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PublishFailure {
    Abort,
    Tolerate,
}

const fn publish_failure_action(
    publish_requested: bool,
    kind: std::io::ErrorKind,
) -> PublishFailure {
    match (publish_requested, kind) {
        (true, std::io::ErrorKind::AlreadyExists) => PublishFailure::Abort,
        _ => PublishFailure::Tolerate,
    }
}

/// Presentation-only: report what the listener decided. Branches off the
/// effective `publish` (not `opts.publish_discovery`) so the message
/// never disagrees with what happened. The token itself is never written
/// here: under `--daemon` this stream is the log file, and a log is not a
/// credential store. A non-loopback bind always runs on an injected token
/// ([`bind_policy`]), so there is no generated token to hand back either.
fn startup_log<W: std::io::Write>(
    out: &mut W,
    opts: &ServerOptions,
    endpoint: &str,
    publish: bool,
) -> std::io::Result<()> {
    writeln!(out, "upeg http listening on {endpoint}")?;
    if opts.publish_discovery && !publish {
        writeln!(
            out,
            "upeg http: discovery publish suppressed \
             (non-loopback bind without UPEG_PUBLISH_DISCOVERY=1)"
        )?;
    }
    if matches!(opts.token.source, auth::TokenSource::Generated) {
        if publish {
            writeln!(
                out,
                "upeg http: bearer token published to server.json (auto-discovery)"
            )?;
        } else {
            writeln!(
                out,
                "upeg http: generated bearer token was not published; \
                 no client can pair with this run"
            )?;
        }
    }
    Ok(())
}

/// Install signal handlers before discovery publishes the listener. The
/// returned future resolves when the host should stop accepting requests.
fn shutdown_signal() -> std::io::Result<impl std::future::Future<Output = ()>> {
    #[cfg(unix)]
    {
        use tokio::signal::unix::{SignalKind, signal};
        let mut interrupt = signal(SignalKind::interrupt())?;
        let mut terminate = signal(SignalKind::terminate())?;
        Ok(async move {
            tokio::select! {
                _ = interrupt.recv() => {}
                _ = terminate.recv() => {}
            }
        })
    }
    #[cfg(windows)]
    {
        let mut interrupt = tokio::signal::windows::ctrl_c()?;
        let mut terminate = tokio::signal::windows::ctrl_break()?;
        Ok(async move {
            tokio::select! {
                _ = interrupt.recv() => {}
                _ = terminate.recv() => {}
            }
        })
    }
    #[cfg(not(any(unix, windows)))]
    Ok(async {
        let _ = tokio::signal::ctrl_c().await;
    })
}

/// Discovery publish is auto-disabled on non-loopback binds unless
/// explicitly requested. Server operators rarely want a discovery
/// file written into someone's home; respect the consent boundary.
fn publish_discovery_allowed(non_loopback: bool) -> bool {
    if !non_loopback {
        return true;
    }
    std::env::var(crate::infrastructure::paths::env::PUBLISH_DISCOVERY)
        .map(|v| matches!(v.trim(), "1" | "true" | "TRUE" | "yes" | "YES"))
        .unwrap_or(false)
}

mod boards;
mod ext_boards;
pub(crate) mod openapi;
mod routes;
mod rpc;
mod stream;
use routes::rest_routes;

#[cfg(test)]
mod identity_parity_tests;
#[cfg(test)]
mod middleware_tests;
#[cfg(test)]
mod serve_guard_tests;
#[cfg(test)]
mod surface_tests;
#[cfg(test)]
mod tests;
#[cfg(test)]
mod work_tests;
