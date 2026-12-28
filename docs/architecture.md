---
title: Architecture
description: "One Tool abstraction served through seven surfaces over one call envelope; contracts live in module rustdoc."
type: Architecture
tags: [architecture]
---

# Architecture

UPeg defines a Tool once — metadata, typed inputs/outputs, an invoker —
and serves it through seven surfaces (CLI, TUI, Desktop, PWA,
Chrome extension, MCP, HTTP). Every non-UI protocol call travels in one
shared envelope. This document keeps the map; the contracts live in each
module's rustdoc.

The `time` toolkit covers Unix conversions and five-field UTC cron analysis,
not scheduling. `time.from_epoch` and `time.to_epoch` accept `input` and a
`unit` of `seconds` (default) or `milliseconds`; conversion to epoch returns
a signed integer. `time.cron_inspect` returns the next five UTC occurrences
strictly after its reference instant, within years 1–5000.

## Layers

Dependencies always point inward: `surface → adapter → runtime → domain`.

![Crate layers — Surface / Adapter / Runtime / Domain](diagrams/crate-layers.drawio.svg)

| Layer | Crates | Owns |
|---|---|---|
| Domain | `upeg-core` | Tool/Toolkit/Board value types, schema contracts, pure validation |
| Runtime | `upeg-runtime` | Toolbox overlay, dispatch, triggers, embed binding, lowering, conflict policy |
| Adapter | `upeg-loader`, `upeg-wasm` | Parse source formats, then call runtime lowering |
| Sources | `upeg-sources` | Source discovery/registration: toolkits, project manifest, WASM, MCP imports |
| Surface | `upeg-cli`, `upeg-pegboard-ui`, `upeg-frb`, `flutter_app/` | Entry points, user I/O, the host runtime |

Exactly one surface→surface edge exists: `upeg-frb → upeg-cli`, because the
desktop shell embeds the host instead of spawning it. The layering is
enforced by a test, not a review convention.

Details: `upeg-core/tests/crate_boundaries.rs` module docs

## Toolkit and Tool

![Four sources merge into one Toolbox and one dispatch path](diagrams/tool-sources.drawio.svg)

```text
Toolkit (grouping/distribution unit, never callable)
└── Tool (call unit; full id is always {toolkit}.{tool})
```

Four sources feed one Toolbox: Static (Rust attribute macros), Declarative
(TOML manifests), WASM (feature-gated), and MCP Import. Every surface
dispatches through the same toolbox + dispatcher boundary. The CLI supports
both `upeg call <toolkit>.<tool>` and the dynamic short form
`upeg {toolkit} {tool}`; both use the same dispatch path.

Invoker kinds (a closed enum): `Function` direct Rust call · `External`
subprocess · `Http` request · `Static` no-op for passive embeds · `Embed`
WebView DOM adapter · `Chain` declarative composition · `Llm`
provider-agnostic LLM call · `Wasm` extism plugin.

Toolkit tags are inherited by every child Tool; Tool tags are additive;
`category` is retired. A Tool's `boards = [...]` only picks an existing
board — boards come from `upeg_core::BUILTIN_BOARDS` or the project
manifest's `[[boards]]`.

Details: `upeg_runtime::toolbox` rustdoc

### Distributed Toolkit packs

The release catalog is a separate distribution record for selected Toolkit
guests. It binds an application version and ABI digest to each versioned
web JS/WASM or native artifact by URL, byte count, and SHA-256. A browser
loads only same-origin web paths. Native public releases use the matching
GitHub Release catalog and asset for the current target. The loader verifies
the catalog and pack before caching it, so a first-use download is required
only when that exact pack is absent; verified cached packs remain usable
offline. This covers local transforms and hashes after installation; tools
whose own operation uses the network, such as weather or Ethereum lookups,
still require connectivity. CI builds the catalog and packs before packaging,
then repeats the digest checks before publishing.

The [Toolkit pack runtime contract](TOOLKIT_PACK_RUNTIME.md) specifies the
catalog, integrity, local-fixture, and offline-fallback behavior used by those
release checks.

## Call envelope

CLI, HTTP, MCP, and the other non-UI protocols carry one canonical call: a
Tool id plus JSON arguments. The surface stamps a reserved `_upeg` context
block. Caller-supplied authority fields such as surface, principal, and board
are erased so they cannot be spoofed; only `_upeg.cwd` and
`_upeg.approvedSteps` can survive as caller input on permitted surfaces.
Approval intent is honored only when the stamped principal and surface pass
the Chain approval gate; Ext clears approval intent.
On the CLI, positional arguments bind to declared inputs in manifest
order. `--json`/`--pretty`/`--field` choose a representation of the same
canonical result — never a different result.

Details: `upeg_runtime::execution` rustdoc

## I/O types

Inputs and outputs are declared from a closed set —
`IoType`/`InputKind`/`OutputKind` — identical on all seven surfaces and
serializable to text on the CLI. Inline constraints (`min`/`max`/`regex`,
choices, defaults) attach at the declaration site. Types outside the set
fall back to an iframe/launcher instead of an inline pin.

Details: `upeg_core::input` rustdoc (`IoType` lives in `types`)

## File wire

`File` values cross every surface in one canonical JSON — `name`,
`is_dir`, `mime`, `content`. `bytes` content is padded RFC 4648 Base64;
`directory` content recurses with the same shape:

```json
{
  "name": "hello.txt",
  "is_dir": false,
  "mime": "text/plain",
  "content": { "kind": "bytes", "bytes": "aGVsbG8=" }
}
```

JSON Schema marks File properties with the `x-upeg-file-wire` extension
(v1). Size budgets — decoded bytes, node count, depth, per-request
framing — are fixed in code, and the stricter of tool policy and surface
limit wins.

Details: `upeg_core::input::file_value` rustdoc

## Manifest

Declarative Tools live in TOML manifests: global
`~/.upeg/toolkits/*.toml`, project `.upeg/toolkits/*.toml`, and MCP-import
declarations. The authoring reference is
[TOOL_MANIFEST.md](TOOL_MANIFEST.md); the loader validates every manifest
and lowers it into the same runtime contract.

Details: `upeg_loader` crate rustdoc

## Chain

`Chain` composes other Tools declaratively: sequential steps wired by a
small expression grammar (`{input}`, step references, `args_template`
tokens). A gated step stops at an approval barrier authorized by the
caller's surface identity and principal role — never by caller-supplied
booleans. Each step's summary lands in the final envelope.

Details: `upeg_loader::dispatcher::chain` rustdoc

## Surfaces

The same Tool lifecycle renders on the TUI, Desktop, PWA, and the Chrome
extension — layout differs per medium, but verbs, activation, capability
rendering, and approval policy are shared contracts decided once in Rust.

- Seven lifecycle verbs: Open `o` · Run `Enter` · Copy `F2` · Pin `p` ·
  Back `Esc` · Search `/` · Clear `Ctrl`+`U`. In Flutter text editors
  that accept multiple lines, `Enter` inserts a newline instead; Run
  remains available through its button or `F1`.
- Modeless: no edit mode; per-pin keys gate only on focus; `?` renders
  the binding catalog, so cheatsheets cannot drift.
- Activation is inline-first: runnable pins with no required input
  dispatch immediately and render in the pin body; the expanded modal is
  reserved for required inputs, `Chain`/`Llm`, and the explicit Open
  gesture.

![Pin activation decision — the modal opens in only three cases](diagrams/pin-activation.drawio.svg)

- Capability is a closed-enum verdict: `Unsupported` renders as an
  honest notice, never a runnable affordance, and browser surfaces pair
  with a native host to run what they cannot.
- Where supported, approval is a confirmation gesture before dispatch —
  never a form field; live output is an optional stream on top of the single
  final envelope. The extension has no approval gesture and shows a desktop
  handoff for tools that require one.
- A TUI result action targeting a read Tool dispatches immediately when its
  bindings supply every required input. Missing inputs and actions targeting
  write or unknown effects open the prefilled form. Approval still runs
  before dispatch.

Optional presentation version 1 fields describe fixed summary, status,
notice, collection and detail slots over an existing JSON output. The core
resolver owns pointer validation and action availability; Flutter and TUI
render its resolved values. Domain-specific status and eligibility stay with
the Tool. Successful rich rendering places the raw result behind disclosure;
invalid or incomplete projections retain the raw result and diagnostics.
Existing collection/action declarations keep their behavior. Older loaders
reject unknown fields, so publishers must validate an extended declaration
against the destination loader before replacing an installed Toolkit.

Details: `upeg_core::presentation` rustdoc and the generated
[Toolkit manifest reference](TOOL_MANIFEST.md).

Details: `upeg_core::keyboard_catalog`, `upeg_core::capability`,
`upeg_frb::api::pin_activation`, `upeg_runtime::{approval, progress}`,
`upeg_core::ux` rustdoc

### Saved pin work

Flutter Desktop and PWA keep each pin's current form values separately from
the input snapshot and result of its last recorded run. Editing values are
not an executable argument preset. Native storage uses the shared SQLite
store; PWA storage belongs to the browser origin. Both survive application
reloads.
Repeated placements of one Tool have independent saved work. For the same
pin in multiple tabs or app processes, the last storage write wins for each
draft or result; edits are not merged and open forms do not synchronize live.

Last results load on demand per pin. A fresh in-session result wins over a
late restore, and persisted results from other boards are evicted from memory.
Native result reads and writes use the asynchronous bridge. Browser storage
uses its synchronous web bridge. Per-pin writes are ordered and coalesce pending
results. Project switches wait for saves and keep the current context available
for retry if a save fails. Quit waits for in-flight writes and logs failures
before continuing.

Inline and expanded forms share the editing values within the app. Restoring
values does not itself run a tool. Timer Tools retain their normal polling,
input-validation and approval rules; live polling keeps the last successful
readout when a poll fails. A restored result is labeled as saved; editing its
inputs marks it as a previous result while preserving it for comparison and
copying. Result actions bind to the inputs captured by that execution; a
restored result does not authorize a follow-up action.

Explicit pin or board deletion removes its saved work. Temporary filtering
does not. Saving failures leave the current values visible with a retry
action. If saved inputs cannot be loaded, editing and execution stay locked
until retry succeeds. Successful result writes keep complete outputs; a
browser storage quota failure is reported rather than silently storing a
shortened result. Partial results saved by older versions remain labeled
incomplete. Saved errors retain their code and message, but omit
`error.details`. A File result's Save button opens the native save dialog or
starts a browser download.

The environment backup format covers personal boards, layouts, settings and
memos; it does not export these per-pin working values or cached results.
Their automatic restoration is local to the same native profile or browser
origin; the configuration backup does not transfer them to another
installation.

Details: `upeg_frb::api::{pin_drafts, last_outcomes}` and
`upeg_sources::store::{pin_drafts, last_outcomes}` rustdoc.

## Hosts

Shared surfaces talk over HTTP loopback, and `server.json` is the single
source for discovery, auth, and lifecycle. At most one host is
auto-discovered per config root, precedence is deterministic, and no
surface implicitly spawns another — a host starts only on an explicit
decision.

Discovery probes the recorded PID before probing HTTP. A dead PID cannot
authorize attach; its stale record is removed only if the file still matches.
An unknown process state cannot authorize attach or cleanup. A live PID
whose health probe times out retains its record. Clients that reuse a
discovered host recheck that record and PID after connecting, before sending
the bearer token. `started_at_ms` records when UPeg published the file; it
is not an OS process birth time. PID reuse and races between the recheck and
write remain possible, and the HTTP endpoint is not authenticated as a
specific OS process. Pairing therefore still trusts the local discovery
record and loopback environment.

| Tier | Surface | Host eligibility |
|---|---|---|
| L1 | `upeg host start --daemon` | Persistent host until explicit stop |
| L2 | Desktop GUI | Only when "Local HTTP host" is on (default OFF) |
| L3 | `upeg host start` (foreground) | Yes, while it occupies the shell |
| L4 | `upeg call` / `upeg mcp` / `upeg tui` | No — client or in-process |

![Host startup algorithm — attach / host / in-process by tier](diagrams/host-precedence.drawio.svg)

Details: `upeg_cli::infrastructure::attach` and `upeg_cli::infrastructure::auth` rustdoc

## HTTP

One axum listener serves `/v1/*` REST resources, `/mcp` JSON-RPC
(Streamable HTTP), and an unauthenticated `/healthz`. It binds loopback by
default and requires a bearer token on every route but `/healthz`. Two
token kinds — operator (`server.json`/`UPEG_HTTP_TOKEN`) and agent
(`UPEG_HTTP_AGENT_TOKENS`) — and only operator may claim `cli` or `tui`
origin via `X-Upeg-Origin-Surface`. Lifting a Chain approval barrier also
requires an approval-capable surface.
`POST …/stream` streams a running call as NDJSON. The route inventory is
`GET /v1/openapi.json`, not docs. CORS allows `chrome-extension://` and
loopback origins; arbitrary web origins need an exact-match
`--cors-origin`.

Buffered REST, NDJSON, MCP JSON, and MCP SSE calls share a per-host limit
of four to sixteen simultaneous tool dispatches, based on available
parallelism. The host responds with HTTP 503 when every slot is taken.
The slot covers dispatch and result serialization, and a disconnected
client requests cancellation. `/healthz` and client heartbeats can still
respond while all tool slots are in use.

Details: `upeg_cli::surfaces::http` rustdoc

### Extension board routes

The Chrome extension uses `GET /v1/ext/boards`,
`GET /v1/ext/boards/{board}`, and
`POST /v1/ext/boards/{board}/tools/{id}`. These routes expose and call only
pinned, Ext-visible tools through the existing Board builder and dispatcher.
The server stamps the Ext surface; the bearer token still determines the
Operator or Agent role. Neither a request header nor caller-supplied `_upeg`
can claim a different extension identity, and a valid token does not prove
that the caller is a browser extension.

Extension metadata includes declared non-File saved input values and File
field presence, never saved File bytes or resolved Credential values.
Ordinary saved string or JSON inputs are visible to a paired extension;
they are not a secret store. Saved inputs fill the popup form and, after an
explicit in-page Run, the Controlled Embed form. Explicit edits take
precedence, while the Board runtime remains the authority when dispatching.
Tools directly requiring approval under the current manifest policy are
rejected on Ext before dispatch. Nested Chain steps cannot pass a runtime
approval barrier on Ext, but earlier ungated steps may already have run;
Chain execution is not transactional.

## MCP

upeg relates to MCP in both directions. It serves its Toolbox over stdio
(`upeg mcp`, optionally gated to one Board's pins) and over `/mcp` on the
HTTP host, and it imports upstream MCP servers declared in
`~/.upeg/mcp-imports/*.toml` as `<server>.<tool>` namespaces. Imports load
only inside long-lived server processes, reload means restarting the host,
and `reexport = true` opts a server into re-exposure on upeg's own `mcp`
surface. The listener starts serving while imports run in the background.
Clients can subscribe to `GET /mcp` with `Accept: text/event-stream` before
their first tool list and refresh on `notifications/tools/list_changed`.
Clients that subscribe later can check `importsPending` on `/healthz`
and refresh the list once it becomes false. Attached `upeg mcp` stdio
sessions relay import completion after their initialization response. Explicit host
shutdown cancels pending imports and closes connected upstream processes.
A child-process marker keeps an imported `upeg mcp` serving its local tools.

![The two MCP directions — serve and import](diagrams/mcp-directions.drawio.svg)

Details: `upeg_cli::surfaces` and `upeg_sources::mcp_import` rustdoc

## Security absolutes

These are not trade-off candidates — when a feature conflicts with one,
the feature is dropped.

**Secrets.** A Credential is stored in TOML as a name (a reference) only —
plaintext values never enter manifests, project state, execution logs, or
HTTP/MCP responses. Secret values exist only in the OS keychain or
environment variables and resolve at the execution boundary; they are
never a cloud-sync target. The execution log records metadata only:
timestamp, tool id, invoker, surface, board, status, duration, error
class — never argument values or secrets. Only vetted crypto libraries are
used; no homegrown crypto or vault. Ordinary saved string or JSON input is
user data, not a Credential, and can be returned to a paired extension as
described above.

**Project context.** A `.upeg/` directory marks a project, even when it is
empty. Optional `.upeg/project.toml` declares `schema_version = 1`, an
optional display `name`, `[[boards]]`, and `[tool_choices]`; each
`.upeg/toolkits/*.toml` declares one Toolkit. The nearest marker wins.
Detection checks cwd and, inside `$HOME`, ancestors through `$HOME` while
excluding the global config root (`~/.upeg` or `UPEG_HOME`). Outside `$HOME`
it checks cwd only. Explicit project selection accepts an absolute project
root. A root `upeg.toml` is not a project marker and is never loaded.
Relative `External.cwd` and `wasm_path` in a project Toolkit resolve from
the project root; without `cwd`, an External tool starts there.

Global Tools stay available in a project. A duplicate full Tool id needs
`[tool_choices]` with `"toolkit.tool" = "global"` or `"project"`;
otherwise that id is blocked and reported as a conflict. A project cannot
override a built-in Tool. Project boards use the global runtime database
but persist under a namespace derived from the project root, so equal board
ids in two projects have independent placements. Switching projects replaces
the active project Tools, their dispatchers and metadata, and the board
scope without changing process cwd.

**Network.** Interfaces are explicit-start and loopback-first. A
non-loopback bind requires `UPEG_HTTP_ALLOW_NON_LOOPBACK=1` and an
injected token — automatic token generation is forbidden in that mode.
Every HTTP route except `/healthz` requires bearer authentication; the
Host anti-rebinding guard is maintained independently of CORS. Active
interfaces (HTTP on/off, MCP on/off, trigger listeners, remote-bind
consent) are always visible in the status display.

**Embeds.** WebViews run in a separate sandbox. Selector mappings are
explicitly confirmed by the user. A hidden Controlled Embed engine webview
never receives pointer, semantic, or keyboard focus.

Details: `upeg_cli::infrastructure::auth`, `upeg_sources::project` rustdoc

## Stack

Rust workspace for the core and every headless surface; Flutter +
`flutter_rust_bridge` for Desktop/PWA; plain HTML/JS for the Chrome
extension; `extism` (feature-gated) for WASM plugins; axum/tokio for HTTP;
ratatui for the TUI; clap for the CLI; one SQLite store (`upeg.db`) for
shared state. Dependency licenses are gated by `cargo deny`; the
allow-list is `deny.toml` at the repository root — copyleft is rejected.

Details: `deny.toml` header comment
