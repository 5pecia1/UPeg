---
title: Troubleshooting
description: "Diagnosing upeg: doctor output, host/discovery state, tokens, manifest detection, and headless browsers."
type: Guide
tags: [diagnostics]
---

# Troubleshooting

First stop is always:

```bash
upeg doctor          # binary path/version, enabled features, source dirs
upeg doctor --json   # same data, machine-readable
```

`doctor` reports which runtime source directories exist and how many tools
loaded — most "my tool is missing" problems end there.

## Export a failed run safely

Failures of External tools and local source loading leave a bounded local
diagnostic report. This is separate from `upeg log`: the execution log stays
metadata-only, while a diagnostic retains the capped stdout/stderr and error
details needed to explain a failure.

```bash
upeg diagnostics list
upeg diagnostics show <id>
upeg diagnostics export <id> > upeg-failure.json
upeg diagnostics export <id> --debug > upeg-failure-debug.json
```

Reports are retained locally in a newest-200 window. Before persistence and
export, common credential assignments and authorization headers are redacted;
Tool arguments, environment values, and successful outputs are never captured.
`--debug` includes the remaining redacted structured error details, not an
uncapped process or environment dump.

Desktop exposes recent reports in Settings → Diagnostics. A failed tool result
links to the report for that exact run; copying that failure uses the retained,
redacted report when available. Closing a result does not delete its diagnostic.
Framework and platform errors from Flutter use the same report store. Browser
Controlled Embed debug remains a separate workbench.

## A Tool is missing or a manifest is ignored

- Run `upeg tool validate <path>` on the manifest — parse and schema errors
  are reported without touching the Toolbox.
- The auto-loader prints a summary (`upeg: loaded N tool(s)...`) to stderr at
  startup; a rejected file is named there. `-q`/`--quiet` suppresses it.
- Check which directories are actually read: `~/.upeg/toolkits/`,
  `~/.upeg/wasm/`, `~/.upeg/mcp-imports/` — or the `$UPEG_TOOLKITS_DIR` /
  `$UPEG_WASM_DIR` / `$UPEG_MCP_IMPORTS_DIR` overrides if set.
- A project starts at a `.upeg/` marker. Its optional
  `.upeg/project.toml` and `.upeg/toolkits/*.toml` are loaded only from the
  nearest marked ancestor; UPeg never falls back to a home-directory project.
  Run `upeg project validate` at the project root to name every invalid file,
  or pass `--project <root>` to select a known project without changing cwd.
- A project tool such as `dev.git_log` exists only while its manifest is
  loaded. From another project (or outside its nearest `.upeg/` root) it is
  `unknown tool`; use `--project <root>` when invoking it from elsewhere.
- WASM plugin commands (`upeg plugin install`, `upeg wasm`) are absent only
  from `--no-default-features` builds — `wasm-plugin` is a default feature.
  `upeg doctor` lists enabled features.
- A newly started host can serve local tools while it imports upstream MCP
  tools. Read `tools/list` after `importsPending` becomes false on
  `/healthz` or `upeg host status --json` (`mcpImports.importsPending`).
  To refresh on `notifications/tools/list_changed`, open `GET /mcp` with
  `Accept: text/event-stream` before the first `tools/list`. Check
  `importsPending` and refresh the list if you subscribed later. Attached
  `upeg mcp` stdio sessions receive the notification after initialization.
  Restart the host to re-import.

## Host, token, and HTTP problems

- `upeg call` auto-attaches to a running host through
  `~/.upeg/server.json`. A stale discovery file from a dead host can send
  calls nowhere useful — `upeg host stop`, delete `~/.upeg/server.json`, or
  pass `--local` to force in-process dispatch.
- Daemon state and logs: `upeg http status`, `upeg http logs`,
  `upeg http stop` / `upeg host stop`.
- Lost the bearer token? `upeg http status --pairing` prints the running
  host's endpoint and token (local operator only — never an HTTP route).
- Non-loopback binds are refused unless you explicitly consent with
  `UPEG_HTTP_ALLOW_NON_LOOPBACK=1` **and** inject a token (`--token`,
  `--token-file`, or `UPEG_HTTP_TOKEN`); auto-generated tokens are disabled
  in that mode on purpose.
- Browser origins: loopback and `chrome-extension://` are always allowed;
  any other web origin must match a repeatable `--cors-origin` exactly. A
  PWA that can't call the API is usually a missing `--cors-origin`.
- Only `/healthz` skips bearer auth — a `401` elsewhere means the
  `Authorization: Bearer` header is missing or wrong.

## Execution failures

- `upeg call <id> --json` returns the canonical error envelope. For
  `External` tools, `error.details` carries `exit_code`, `signal`,
  `timed_out`, and capped stdout/stderr — check those before assuming the
  wrapper is broken.
- An `External` tool that waits on stdin exits immediately instead of
  hanging — stdin is always `/dev/null`. Pass data through `args_template`.
- `timed_out: true` means the tool's `timeout_ms` expired and the whole
  process group was terminated. Omit `timeout_ms` (or raise it) for long
  builds.
- A TUI attached to an older host that lacks the streaming route falls back
  to buffered output and marks the tail "No live output" — expected, not a
  hang.
- `upeg call ... --out existing-file` refuses rather than overwriting; pass
  `--force` deliberately.

## File input/output errors

- `FileValue` `bytes` must be standard padded RFC 4648 Base64 — URL-safe
  `-`/`_`, whitespace, missing padding, and the legacy numeric array are all
  rejected. See the [File wire contract](../architecture.md#file-wire).
- Size budgets differ per direction and surface (100 files / 50 MiB in,
  64 MiB out, 1,000,000-byte HTTP/MCP envelopes, 640 KiB extension input) —
  the same document lists them.

## Browser and embed problems

- Headless Controlled Embed and the Rust E2E tests need a real Chrome,
  Chromium, or Edge. If none is found, set `UPEG_BROWSER_PATH` (also honored
  as `CHROME_EXECUTABLE`).
- When a site redesign breaks a Controlled Embed, the selector is stale —
  re-map the binding; there is no auto-tracking. Authoring hints are in the
  [tool author guide](tool-author.md).
- `media.images_convert` is intentionally absent from the TUI surface
  (batch file tool); it's available on CLI/Desktop/MCP/HTTP/PWA/Ext.
- `upeg trigger list` shows adapters the host can't support (e.g. global
  hotkey without a graphical session) as an honest unsupported diagnostic —
  that's the design, not a crash.

## Shell completions are stale or missing

The tool list is baked into the generated script — regenerate after
installing Toolkits or plugins:

```bash
upeg completions bash > ~/.local/share/bash-completion/completions/upeg
```

zsh needs the file in a directory that's in `fpath` before `compinit` runs.

## Desktop launch and window behavior

On macOS, Windows and Linux, upeg remembers the size of the Pegboard window
when you restart the app or return from popup mode. The default size is
1280 × 800. The popup opens at 400 × 500. Maximizing the window or entering
full screen leaves the saved size unchanged. Your system controls window
placement.

On macOS, the release `.app` includes its app icon and menu bar icon. Use
a current local release build or the app from a current DMG if an older build
shows the wrong icon. No separate icon registration step is needed. The app
shows a splash once Flutter starts; startup before that point depends on the
OS loader and Flutter engine. If a boot-failed page appears, keep its error
text when reporting the problem.

On Linux X11, Ctrl+Alt+U toggles the window: a visible window hides, and a
hidden window opens as a popup. On Wayland, register a desktop-environment
user shortcut that launches the app executable. Use `/usr/bin/upeg-app` for
a package install or the absolute path to the local release bundle's `upeg`.
Relaunch sends the activation token through GApplication to the existing
window. `xdg-open upeg://open` works only after a package or
`just flutter-desktop-entry-linux` has installed the desktop entry.

If Wayland shows a generic app icon for a local build, create the release
bundle and run `just flutter-desktop-entry-linux` on that desktop host. A
tray icon requires a StatusNotifierItem host; GNOME usually needs an
AppIndicator extension.

The first release launch may show a blank interval before any window while
system libraries load. A desktop launcher can show launch notification
during that interval. Once the Bone-colored window appears, engine startup
may temporarily make it unresponsive; if GNOME offers “not responding,” wait
for the first Flutter frame. The early window does not cover library loading
before GTK activation. In a GPU-less test environment, software GL can
dominate memory use. Compare release builds on the same renderer and host
before attributing that memory to the app.

Hiding the window pauses shared-state polling and Live Pin ticks. Input-driven
Inline Timer Pins and the status bar's periodic check can still run while it
is hidden. Wayland minimization behavior needs real-session verification.

## Still stuck

- Open an issue with `upeg doctor --json` output and the failing command —
  but never paste tokens, credential values, or `server.json` contents. See
  [SUPPORT.md](https://github.com/5pecia1/UPeg/blob/main/SUPPORT.md).
- Security-sensitive problems go through
  [SECURITY.md](https://github.com/5pecia1/UPeg/blob/main/SECURITY.md), not
  public issues.
