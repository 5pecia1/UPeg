# Changelog

This repository receives verified exports from the development repository as
ordinary pull requests; see the git history and README's *Project status*
section.

## v0.7.20

- Choose from six board palettes in light or dark mode. UPeg remembers your
  palette on this device. Color Paper gives related tools the same color.
- Search for a tool, run it and pin it to your board. Find a saved pin by its
  position or add another copy with different inputs.
- Read results and copy them directly on the board. Move tools by their
  orange grips and use Edit layout to rearrange them on a small screen.
- Start with a wider JSON formatter and grouped number converters on a fresh
  Dev board. Existing pins keep their positions, sizes and saved values.
- Call imported MCP tools that reject extra arguments. UPeg keeps its
  internal execution context out of requests to upstream servers.

## v0.7.19

- Install the CLI from Desktop settings or the board connection screen, or run
  `upeg desktop` to open or install Desktop. Automatic companion installation
  supports official Apple Silicon macOS and GNU/Linux x86_64 releases; other
  environments can use the manual installation instructions.
- If an existing MCP configuration points to a version-specific CLI path, copy
  the board connection settings again and reconnect the client.
- This release includes Linux, macOS and web packages and no Windows packages.
  Download the Windows CLI ZIP or unsigned desktop MSIX from
  [v0.7.14](https://github.com/5pecia1/UPeg/releases/tag/v0.7.14).

## v0.7.18

- Show a progress bar while an update is being prepared and while UPeg restarts.
  A failed restart can be retried without downloading again.
- This release includes Linux, macOS and web packages and no Windows packages.
  Download the Windows CLI ZIP or unsigned desktop MSIX from
  [v0.7.14](https://github.com/5pecia1/UPeg/releases/tag/v0.7.14).

## v0.7.17

- Restore the regular Pegboard window size after an app restart or when
  returning from popup mode. Maximizing or entering full screen does not
  overwrite the saved size.
- The v0.7.17 DEB and RPM packages restrict write permissions on packaged files
  and directories.
- Update the Linux notification dependency to zbus 6.11.0.
- This release includes Linux, macOS and web packages. Windows packages are not
  included. Windows users can download the CLI ZIP or unsigned desktop MSIX from
  [v0.7.14](https://github.com/5pecia1/UPeg/releases/tag/v0.7.14).

## v0.7.15

- This release includes Linux, macOS, and web packages. Like v0.7.13, it has
  no Windows packages. Download the Windows CLI ZIP or unsigned desktop MSIX
  from [v0.7.14](https://github.com/5pecia1/UPeg/releases/tag/v0.7.14).
  The unsigned MSIX may not install on standard Windows.
- Update the CLI with `upeg self-update` on Linux and Apple Silicon macOS.
  Use `upeg self-update --check` to check without installing. On Linux and
  both Intel and Apple Silicon Macs, check for desktop updates from Settings.
  Improve Linux desktop relaunch after installing an update.
- Keep large boards and presentations responsive, save project context more
  reliably, and check whether MCP tools are still loading with
  `upeg host status --json`.
- Use the web time tools and Transform.tools, and work with a compact,
  interactive board on mobile.

## v0.7.14

- Browse and search all tools by toolkit, open a tool, or add it to a board.
- Localize tool names, descriptions, and form fields using translations declared
  in toolkit TOML manifests.
- Share public tools with direct links and navigate them with browser history.

## v0.7.13 (2026-11-30)

- Inspect metadata from local images, videos, PDFs, and other files with the
  new File metadata tool on desktop and CLI.
- Bundle ExifTool with native releases and improve toolkit installation and
  update handling.
- This release does not include Windows packages; Windows users can download
  the latest Windows CLI ZIP and desktop MSIX from [v0.7.12](https://github.com/5pecia1/UPeg/releases/tag/v0.7.12).

## v0.7.12 (2026-11-24)

- Open desktop settings with Cmd+, on macOS or Ctrl+, on Windows and Linux;
  use keyboard shortcuts to create and switch boards.
- Open screen-specific TUI keyboard help with ? (F5 while entering text), and
  edit the selected pin when a tool appears more than once on a board.
- Manage settings and board pins from the CLI, including editing individual
  pin instances.
- Improve desktop update and close behavior.

## v0.7.11 (2026-11-23)

- The tray icon's pin is empty until a tool result notification arrives, then
  turns orange until you view the result in the tray's Tool results menu. The
  icon also sways briefly at startup.

## v0.7.10

- Update the transitive Linux notification dependency `async-executor` to
  1.14.1, fixing the use-after-free regression in the yanked 1.14.0 when a task
  wakes as its executor is dropped.

## v0.7.9 (2026-11-23)

- Verify release builds on the exported public commit and publish the producer’s byte-identical packages.
- Add Developer ID signing and notarization steps for official macOS app, CLI,
  and native Toolkit releases, with catalog digests and checksums refreshed from
  the final signed bytes.

## v0.5.0

- Adds project context from `.upeg` and shared diagnostics.
- Supports independent tool instances on boards.

## v0.5.1

- Mirrors verified release assets and their v2 manifest to the public
  repository.

## v0.5.2

- Downloads native toolkits on demand and caches verified packs for offline reuse.
- Ships Windows desktop packages and a universal macOS app with Intel and Apple
  Silicon toolkit packs.
- Builds public release assets independently from the public source snapshot.

## v0.5.3

- Adds storage path inspection and commands to plan, apply, verify, and roll back
  migration to the split-v2 user storage layout.
- Preserves read-only Toolkit directory permissions through storage migration.
- Fixes browser Toolkit loading for JavaScript catalog maps and default board
  pins.
- Updates Wasmtime to 36.0.16 and fixes public export checks for the storage
  changes.

## v0.5.4

- Adds target-size PDF compression on native and browser/PWA builds with
  balanced and high-quality profiles and structured outcome reports.
- Preserves native text, vectors, links, embedded fonts, transparency masks,
  and unsupported image objects while recompressing eligible images.
- Limits image decode and resize work and validates JPEG headers before
  allocating decoded pixels.
- Adds independent PDF fixtures and rendering checks, browser download and
  offline Worker checks, and Flutter form/result regression coverage.
- Makes cancellation diagnostics tests wait for actual output instead of a
  fixed delay.

## v0.5.5

- Converts HEIC/HEIF image inputs to any of the eight selectable output
  formats in the single-image and batch tools.
- Adds an RPM to the Linux release packages.

## v0.6.0

- Adds the `data` Toolkit with JSON/YAML value comparison, sample-based
  schema generation, and comparison of observed schema structure.
- Composes schema generation and comparison through Chains and ships the
  same tools in native and browser packs.
- Preserves multiline source text in generic forms and reports unknown
  array element types separately from definite schema changes.
- Adds regression coverage for parsing, arrays, type inference, input/output
  limits, CLI/MCP/HTTP results and errors, and Flutter submission.

Published packages are listed on [GitHub Releases](https://github.com/5pecia1/UPeg/releases).
The [File wire format](https://github.com/5pecia1/UPeg/blob/main/README.md#file-input-wire)
migration note documents a breaking change that applies where noted.
