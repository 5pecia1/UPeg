---
title: Quick start
description: "Start with an installed desktop app or CLI, then explore tools, boards, MCP, and HTTP."
type: Guide
tags: [usage]
---

# Quick start

Install a desktop package or the CLI first; see [Installation](installation.md).
No upeg account is needed for the local examples. A Tool's first use may need
internet access to download its versioned Toolkit pack; a verified cached pack
can be used offline afterwards. You do not need to download `toolkits-*` assets
manually.

The terminal examples need the `upeg` CLI on your `PATH`. `--local` forces
in-process dispatch and is not an offline mode. Without it, `upeg call` dispatches
locally when no host is discoverable and attaches to a live host recorded in
`server.json` when one exists. Sections 7–8 start a server; HTTP calls need its
bearer token.

## Desktop first use

1. Open the installed `upeg` app. On macOS, open the copy in Applications; on
   Linux, use the application menu or `upeg-app` after a deb/rpm installation.
   See the [Windows MSIX limitation](installation.md#windows-desktop) before
   choosing the Windows desktop package.
2. Open **Search tools and pins** (`Cmd+K` on macOS, `Ctrl+K` on Windows and
   Linux). Search for `Hex`, open **Hex → Decimal**, enter `0xff`, and choose
   **Run**. The result is `255`. Use the copy button to copy it.
3. Choose **Pin to Dev** to keep the tool on your current board. If the tool
   already has a pin, a new pin can keep its own input. Select **On this board
   only** in search to return to a particular pin without running it again.

Use the color samples above the board or open **Settings** to choose Soda,
Citrus, Mint, Berry, Color Paper or Classic. Use the moon or sun button to
switch between dark and light mode. The palette is saved on this device.
Narrow windows show the current palette name. Select it to see the choices.

Drag a pin by its orange grip. Drag the lower-right corner to change its size.
A check marks a free destination. Arrows show that the move will shift other
pins. A cross marks a destination that cannot accept the pin.

Narrower windows display four, two or one column while preserving the saved
placement. **Edit layout** returns to the full six-column board for arranging
pins. **Done editing** returns to the reading view. See
[Pin tools on a board](#4-pin-tools-on-a-board) for the shared board model.

On macOS, `Cmd+,` opens settings and `Cmd+N` creates a board. On Windows and
Linux, use `Ctrl+,` and `Ctrl+N`. On the board, `Ctrl+Tab` and
`Ctrl+Shift+Tab` switch boards. Press `?` for keyboard help.

Installing the desktop app does not add a CLI command to your `PATH`. Starting
in v0.7.19 on supported platforms, use **Settings → Command-line tool (CLI)**
to review and approve CLI installation, or install it separately. See
[companion installation](installation.md#install-the-companion-app-or-cli) for
platforms, PATH and MCP reconnection. You can select a CLI executable outside
`PATH` in the Desktop install panel. From the CLI, `upeg desktop` opens or
installs the app on supported local desktops. On Linux, `upeg desktop
--appimage /absolute/path/to/app.AppImage` asks before opening that selected
file. `upeg desktop --repair VERSION` rechecks a known-version managed AppImage
and restores its receipt. It fetches release metadata and checksums without
downloading or opening the AppImage.

## 1. Call a Tool

```bash
upeg call --local num.hex_to_decimal -a input=0xff
# → 255
```

Other call/output forms:

```bash
upeg num hex-to-decimal 0xff                          # dynamic short route
upeg call --local num.hex_to_decimal -a input=0xff --json     # full JSON envelope
upeg call --local num.hex_to_decimal -a input=0xff --pretty   # labeled rows
upeg call --local num.hex_to_decimal -a input=0xff --field result
```

The canonical result is a structured `ToolResult` envelope (`ok`,
`primary_output_id`, `outputs[]` with `id`/`label`/`kind`/`value`). The plain
CLI prints only the primary value so it pipes cleanly.

## 2. Explore the toolbox

```bash
upeg tool list                 # every registered Tool (id, toolkit, pin kind)
upeg tool list --tag convert   # filter by tag
upeg tool list --surface mcp   # what an MCP client would see
upeg tool show num.hex_to_decimal --json
upeg toolkit list
upeg tag list
```

## 3. Use the TUI

```bash
upeg                           # terminal → interactive TUI
upeg --board dev               # TUI filtered to one board
```

The TUI is keyboard-first: search, tab between boards, run pins, and copy
results without a mouse. Essential keys: `Enter` run · `o` open · `p` pin ·
`/` search · `s` settings · `m` move · `e` resize · `c` color · `Esc` back.
Press `?` for the current screen's keyboard help; while typing, use `F5` so
`?` remains available as text. Use the arrow keys to scroll and `Esc` to return.

## 4. Pin tools on a board

Boards hold tools plus saved input presets and usage guidance — a board is
the unit that prepares a Tool set, its defaults, and its instructions
together.

The built-in personal boards are `dev`, `trading`, and `personal`; the
commands below use `dev`.

```bash
upeg board list                          # boards that exist right now
upeg board dev list                      # pins on the "dev" board
upeg board dev pin num.hex_to_decimal    # pin a tool
upeg board dev pin text.diff --at 1,0 --units U2
upeg board dev unpin text.diff
upeg board show dev --json
```

A pin written by the CLI is the same object a Desktop drag-and-drop writes —
there is one shared pegboard store.

Use `upeg board <board> --help` to see scoped commands. Create, rename,
and delete personal boards by key. Rename keeps the key and its pins.

```bash
board=$(upeg board create "My Scripts")
upeg board "$board" rename "Daily Scripts"
upeg board "$board" pin num.hex_to_decimal
upeg board "$board" pin-list --json
upeg board "$board" pin-show num.hex_to_decimal --json
upeg board "$board" pin-edit num.hex_to_decimal --size 2x1 --color '#AABBCC'
upeg board "$board" pin-edit num.hex_to_decimal --reset-size --reset-color
upeg board "$board" delete
```

`pin-list` returns one row per instance, even for repeated tools. Use its
`pin_id` for `pin-show` and `pin-edit`. The plain-text columns are pin ID,
tool ID, row and column, effective size, and color. JSON also includes the
size override and the saved argument preset. When a tool is unavailable,
its manifest size appears as `unknown` in text and `null` in JSON. Use `board on <key> <action>`
when a key is also a board subcommand.

Inspect or change the preferences shared by native Desktop and TUI.

```bash
upeg settings get --json
upeg settings get theme
upeg settings set locale ko
upeg settings set theme dark
upeg settings set accent cyan
```

Desktop and PWA also restore each pin's saved form values and last saved
result after reopening the app. Editing a value keeps the previous result
visible with a reminder to run again. See
[Saved pin work](../architecture.md#saved-pin-work) for storage, restoration,
deletion, and large-output behavior.

Personal boards live in your profile; project boards are declared in a
repository's `.upeg/project.toml` (see [Boards for agents](#7-boards-for-agents)).
Running upeg inside a repository composes your personal configuration with
the detected project configuration.

## 5. Media tools

Pass `-a <key>=@<path>` to read a file or a flat directory for batch tools.
For tools that return files, `--out` sets the destination. By default, the
CLI writes the result in the current directory using the name chosen by the
tool. Pass `--force` to overwrite an existing destination.

```bash
upeg call --local media.image_convert  -a input=@photo.png -a output_format=webp --out photo.webp
upeg call --local media.image_convert  -a input=@art.ai -a output_format=png -a ai_dpi=144 --out art.png
upeg call --local media.image_convert  -a input=@photo.png -a output_format=svg -a vector_preset=poster --out photo.svg
upeg call --local media.image_convert  -a input=@photo.heic -a output_format=jpeg --out photo.jpeg
upeg call --local media.image_convert  -a input=@icon.svg  -a output_format=png -a svg_width=512 --out icon.png
upeg call --local media.images_convert -a images=@photos/  -a output_format=jpeg -a jpeg_quality=85 --out photos.zip
upeg call --local media.file_metadata -a input=@photo.heic --field result
upeg call --local media.pdf_inspect    -a input=@doc.pdf --json
upeg call --local media.pdf_to_markdown -a input=@doc.pdf --field markdown
upeg call --local media.pdf_compress -a input=@doc.pdf -a target_bytes=2097152 --out doc-small.pdf
```

- `media.image_convert` — one image, including HEIC/HEIF and PDF-compatible AI input; choose
  PNG/JPEG/WebP/GIF/BMP/TIFF/ICO/QOI/SVG output. AI renders its first page
  at 144 DPI by default (36–600). Save AI files in Illustrator with the
  “Create PDF Compatible File” option enabled. SVG input is rasterized; SVG output
  vectorizes raster images, potentially losing detail or producing large files.
  Tracing approximates the image after limiting its longest edge to 1024 pixels,
  while preserving the original SVG canvas dimensions and using a white
  background (`#FFFFFF`) by default.
  Complex images may be rejected when they exceed processing limits.
  AI and SVG inputs cannot be converted to SVG. Transparent pixels are
  flattened against the background color for JPEG and SVG.
  `upeg tool show media.image_convert`
  prints the full option list and per-option ranges.
- `media.images_convert` — a flat directory of images, including HEIC/HEIF and PDF-compatible AI,
  converted to the selected format in a ZIP; absent from the TUI (batch file tool).
- `media.file_metadata` inspects one file up to 50 MiB locally with ExifTool,
  leaving the original unchanged. On Desktop, open **File metadata** to see a
  summary and browse grouped tags. The CLI returns JSON with the file name and
  size, available summary fields such as dimensions or GPS coordinates, grouped
  tags, and warnings. For an unsupported type, it returns the name, size, and a
  warning. For a source-built CLI, follow the [ExifTool staging instructions](installation.md#cli-tui-mcp-and-http-the-upeg-binary).
- `media.pdf_inspect` — per-page inspection: `pdf_type`, `page_count`,
  `pages_needing_ocr`. Input ≤ 32 MiB, ≤ 500 pages.
- `media.pdf_to_markdown` — Markdown plus a JSON `report` whose
  `extraction_status` is `complete`/`partial`/`unavailable`; check the
  status via `--json` or `--field report` — the default view shows only
  the Markdown.
- `media.pdf_compress` — try bounded image recompression and pixel downsampling
  toward `target_bytes`, preserving text and vector objects. `mode` is `balanced`
  (default) or `high_quality`. Both first try lossless compression;
  `high_quality` then tries conservative JPEG profiles before the balanced
  profiles. The first profile meeting the target wins. The original is also
  a candidate, so the result never grows; an input already within target and
  the output safety ceiling is returned unchanged. Check `--field report` or
  `--json`: `status` is `already_within_target`, `target_met`, or `target_unmet`.
  The report includes `input_bytes`, `output_bytes`, `saved_bytes`,
  `selected_profile`, per-profile `attempts`, and `skipped_images` with reasons.
  Input is limited to 50 MiB; `target_bytes` and `max_output_bytes` are limited
  to 64 MiB. `max_output_bytes` is a safety ceiling, not a compression target.
  If no candidate fits that ceiling, the tool returns an error.
  Only eligible JPEG, Flate, or unfiltered DeviceRGB/DeviceGray 8-bit images
  are recompressed;
  masks and unsupported image encodings are preserved and reported.
  Image decode/resize work is capped at 128 MiB per image; oversized work is
  recorded as a skipped image or failed profile rather than attempted.
  Encrypted and signed PDFs are rejected. This runs locally on native and
  browser/PWA builds without an external CLI; it does not reproduce Ghostscript
  DPI profiles or convert color images to grayscale.

For image conversion, metadata (EXIF, ICC) and animation are not preserved,
except that recognizable EXIF orientation is applied to the pixels. The `FileValue`
JSON wire shape (for HTTP/MCP callers) is in
[the File wire contract](../architecture.md#file-wire).

## 6. Shell completion

```bash
mkdir -p ~/.local/share/bash-completion/completions
upeg completions bash > ~/.local/share/bash-completion/completions/upeg
mkdir -p ~/.zfunc && upeg completions zsh > ~/.zfunc/_upeg   # fpath before compinit
upeg completions fish > ~/.config/fish/completions/upeg.fish
```

The tool list is baked into the generated script — regenerate after
installing Toolkits or plugins.

## 7. Boards for agents

Prepare once, reuse repeatedly: pin the tools, save repeated inputs as
presets, and write a description (purpose) plus Markdown instructions (tool
selection, result interpretation, what to do on failure). An agent then
reads that guidance and calls the right Tool — connecting a board executes
nothing by itself.

Personal board:

```bash
upeg board dev describe --description 'Frequently used conversion and check tools'
upeg board dev describe --instructions 'Explain the conversion result together with the inputs used.'
upeg board dev context --json     # guidance + tool list + readiness
upeg board dev connect            # print an MCP client config for this board
```

Fields omitted from `describe` are preserved; `--clear-description` /
`--clear-instructions` empty them.

Project board — declared in the repository's `.upeg/project.toml` (authoring rules:
[tool author guide](tool-author.md#project-boards)):

```toml
[[boards]]
id = "project-checks"
label = "Project checks"
description = "Used for checks during development and verification before submitting a PR."
instructions = """
Pick the tool that matches the requested verification scope.
Distinguish execution failures from missing run environments,
and record unchecked scope in the result.
"""
```

```bash
upeg --working-directory /absolute/path/to/repo board project-checks context --json
upeg --working-directory /absolute/path/to/repo board project-checks connect
```

This repository ships a real example — `upeg board upeg-dev context --json`
and `upeg board upeg-dev connect`.

### Serving over MCP

```bash
upeg mcp                    # stdio JSON-RPC server, all MCP-surface tools
upeg mcp --board dev        # scope to one board's pins + guidance
upeg board dev connect      # print an MCP client config for that board
```

If your MCP configuration uses a CLI path inside a version-specific folder,
copy the board connection settings again once and reconnect the client. Settings
that use the stable managed CLI link only need a reconnect after later updates.

`connect` prints `mcpServers` JSON that reproduces the current environment —
`command`/`args` pin the working directory via `--working-directory`,
`env.UPEG_PROJECT_MANIFEST_PATH` is pinned to the absolute project root
(or `off`), and no secret values are copied. For Codex, translate one
entry from the printed JSON into `~/.codex/config.toml` like this, copying
the actual absolute `command` path, working directory, board name, and every
emitted `env` value from your output:

```toml
[mcp_servers.upeg-dev]
command = "/absolute/path/to/upeg"
args = ["--working-directory", "/absolute/path/to/repo", "mcp", "--board", "dev"]

[mcp_servers.upeg-dev.env]
UPEG_PROJECT_MANIFEST_PATH = "off"
```

For a project board, use its printed absolute project root in
`UPEG_PROJECT_MANIFEST_PATH`. Codex accepts the `command`, `args`, and
`[mcp_servers.<name>.env]` fields in its
[MCP configuration](https://developers.openai.com/codex/mcp). For Claude Code,
`claude --mcp-config /path/to/upeg-mcp.json --strict-mcp-config`.

The agent queries `upeg.board_context`, picks the tool that fits the
request, and calls it — pin presets apply, explicit args win. When board
instructions, pins, or manifests change mid-connection, the next request
returns `-32001` with `data.reconnectRequired = true`: restart the MCP
connection. When the same explanation keeps being needed, improve the
board instructions instead.

## 8. Run the local HTTP host

Start a foreground server on an explicit port in one terminal:

```bash
upeg http --addr 127.0.0.1:7173
```

Then, in a second terminal, read the endpoint and bearer token it published
and call it:

```bash
upeg http status --pairing                            # endpoint + token
UPEG_TOKEN='<token from the pairing output>'
curl -sS -H "Authorization: Bearer $UPEG_TOKEN" http://127.0.0.1:7173/v1/tools
curl -sS -X POST http://127.0.0.1:7173/v1/tools/num.hex_to_decimal \
  -H "Authorization: Bearer $UPEG_TOKEN" \
  -H 'Content-Type: application/json' \
  --data '{"input":"0xff"}'
curl -sS -H "Authorization: Bearer $UPEG_TOKEN" http://127.0.0.1:7173/v1/openapi.json
curl http://127.0.0.1:7173/healthz                    # no auth required
```

The POST returns a `ToolResult` envelope with `ok: true`,
`primary_output_id: "result"`, and a `result` output whose JSON value is
`255`. The authenticated OpenAPI endpoint describes the HTTP routes and
their request and response schemas.

### Host lifecycle

```bash
upeg host start                  # foreground
upeg host start --daemon         # detached background
upeg host status [--json]        # endpoint + pid + uptime
upeg host stop [--force]         # SIGTERM, 5s grace; --force is SIGKILL
upeg host logs [--lines N]       # log tail (~/.upeg/upeg-http.log)
```

`upeg host` and `upeg http` share `start`, `status`, `stop`, and `logs`
lifecycle actions. `upeg http` additionally accepts HTTP-specific options
(including token/pairing) and `restart`, so the command families are not
otherwise interchangeable.

The host can answer requests as it loads upstream MCP tools. For a
complete tool list, wait for `mcpImports.importsPending` to become false
in `upeg host status --json`.

`upeg http status --pairing` reads the local discovery file
(`~/.upeg/server.json`, mode `0600`) and prints the running host's endpoint
and token for pairing a browser/mobile client — no HTTP route exposes it.

If the Desktop app is already running it may already be hosting: reuse it
(`upeg http status` shows the live endpoint) rather than stopping it.
While a host runs, `upeg call` attaches to it automatically through
`server.json` — pass `upeg call --local` to stay in-process. The host binds
loopback by default; non-loopback binds require explicit consent and an
injected token (see [security absolutes](../architecture.md#security-absolutes)).

## 9. Try a wrapped command

Drop this in `~/.upeg/toolkits/demo.toml`:

```toml
id = "demo"

[[tools]]
id = "git_log"
display_label = "git log"
invoker = "External"
pegboard_units = "U1"
command = "git"
args_template = ["log", "--oneline", "-n", "{count}"]

[[tools.inputs]]
name = "count"
type = "integer"
default = 10
```

```bash
upeg tool validate ~/.upeg/toolkits/demo.toml
upeg call demo.git_log -a count=3
```

Every field the manifest understands is in
[`docs/TOOL_MANIFEST.md`](../TOOL_MANIFEST.md); runnable examples live in
`examples/tools/`.

## Where next

- [Tool author guide](tool-author.md) — write Tools with the Rust macro or
  richer TOML, WASM plugins, MCP imports, project boards.
- [Installation](installation.md) — desktop app, PWA, extension, packaging.
- [Troubleshooting](troubleshooting.md) — when something above misbehaves.
