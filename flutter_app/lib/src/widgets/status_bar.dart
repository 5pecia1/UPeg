/// Bottom status bar — the fixed strip pinned to the bottom of the
/// board surface.
///
/// Shows:
///   * a native MCP/HTTP reachability dot + localized label,
///   * the current board name + `X/Y pinned` summary,
///   * a paused chip when the host is paused,
///   * an imports chip: `imports loading…` while this process's MCP
///     import load is still running, else `imports N` once tools are
///     registered,
///   * the build version label.
///
/// Reads `currentBoardKeyProvider` + `boardsProvider` for board info
/// and `statusSnapshotProvider` for everything else — drops in
/// anywhere a row of status icons makes sense.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/pause.dart';
// `show`-restricted: `StatusSnapshotDto` also comes from
// `status_provider.dart` (as a typedef), and importing both
// wholesale makes the name ambiguous the moment it is written out.
import 'package:upeg/src/rust/api/status.dart'
    show McpImportPhaseDto, NetworkReachabilityDto;
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/capability_provider.dart';
import 'package:upeg/src/state/status_provider.dart';
import 'package:upeg/src/state/project_context_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/desktop_update_button.dart';

class StatusBar extends ConsumerWidget {
  const StatusBar({this.onBoard = false, super.key});

  final bool onBoard;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    final selectedKey = ref.watch(currentBoardKeyProvider);
    final status = ref.watch(statusSnapshotProvider);
    final isWeb = ref.watch(isWasmRuntimeProvider);
    final layoutAsync = selectedKey == null
        ? const AsyncValue<LayoutSnapshotDto>.loading()
        : ref.watch(layoutProvider(LayoutQuery.all(selectedKey)));
    final boardTitle = ref.watch(currentBoardTitleProvider) ?? '—';
    final pinnedCount = layoutAsync.value?.placements.length ?? 0;
    final importsLabel = status == null ? null : _importsLabel(ref, status);
    final toolkitLabel = _toolkitLabel(ref);

    final text = _baseTextStyle(tokens);
    if (onBoard &&
        isWeb &&
        toolkitLabel == null &&
        importsLabel == null &&
        status?.paused != PausedStateDto.paused) {
      return const SizedBox.shrink();
    }
    return Container(
      height: UpegSizing.statusBarHeight,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: onBoard ? tokens.bg : tokens.surface,
        border: onBoard ? null : Border(top: BorderSide(color: tokens.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (toolkitLabel != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(toolkitLabel, style: text),
                    ),
                    const SizedBox(width: 18),
                  ],
                  if (status?.paused == PausedStateDto.paused) ...[
                    Icon(
                      Icons.pause_circle_outline,
                      size: 16,
                      color: tokens.warn,
                    ),
                    const SizedBox(width: 6),
                    Text(t(ref, 'desktop.status.paused'), style: text),
                    const SizedBox(width: 18),
                  ],
                  const Icon(Icons.push_pin_outlined, size: 14),
                  const SizedBox(width: 6),
                  Text(t(ref, 'desktop.status.board_prefix'), style: text),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: (MediaQuery.sizeOf(context).width * 0.22).clamp(
                        80,
                        280,
                      ),
                    ),
                    child: Tooltip(
                      message: boardTitle,
                      excludeFromSemantics: true,
                      child: Text(
                        boardTitle,
                        style: text.copyWith(fontWeight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  Text(
                    t(ref, 'desktop.status.pinned_count', {
                      'count': '$pinnedCount',
                    }),
                    style: text,
                  ),
                  if (!isWeb && status != null) ...[
                    const SizedBox(width: 18),
                    Tooltip(
                      key: const Key('status-network'),
                      message: _networkTooltip(
                        ref,
                        status.network.reachability,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: _dotColor(
                                tokens,
                                status.network.reachability,
                              ),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _networkLabel(ref, status.network.reachability),
                            style: text,
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (importsLabel != null) ...[
                    const SizedBox(width: 18),
                    Text(importsLabel, style: text),
                  ],
                  if (!isWeb) ...[
                    const SizedBox(width: 18),
                    const _ProjectContextStatus(),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (!isWeb) const DesktopUpdateButton(),
          if (status != null) Text('v${status.buildVersion}', style: text),
        ],
      ),
    );
  }

  /// Imports chip text, or `null` when the chip stays hidden.
  ///
  /// Total function over the sealed phase enum, for the same reason
  /// [`_dotColor`] is: a new `McpImportPhaseDto` variant in `upeg-frb`
  /// must be a compile error here, not a chip that silently vanishes.
  ///
  /// `loading` wins over the count because during the embedded host's
  /// async import window the count is not "0 imports" — it is "not in
  /// yet" (`upeg_cli::infrastructure::mcp_imports` module docs).
  String? _importsLabel(WidgetRef ref, StatusSnapshotDto status) {
    switch (status.mcpImportPhase) {
      case McpImportPhaseDto.loading:
        return t(ref, 'desktop.status.imports_loading');
      case McpImportPhaseDto.notStarted:
      case McpImportPhaseDto.done:
      case McpImportPhaseDto.skipped:
        return status.mcpImportCount > 0
            ? t(ref, 'desktop.status.imports', {
                'count': '${status.mcpImportCount}',
              })
            : null;
    }
  }

  String? _toolkitLabel(WidgetRef ref) {
    final states = ref.watch(toolkitRuntimeProvider).values;
    for (final state in states) {
      switch (state) {
        case ToolkitRuntimeDownloading(:final retrying):
          return t(
            ref,
            retrying
                ? 'desktop.status.toolkit_retrying'
                : 'desktop.status.toolkit_downloading',
          );
        case ToolkitRuntimeUnavailable(:final kind):
          return t(ref, kind.messageKey);
        case ToolkitRuntimeActive(:final messageKey):
          return t(ref, messageKey);
        case ToolkitRuntimeIdle() || ToolkitRuntimeReady():
          continue;
      }
    }
    return null;
  }

  String _networkLabel(WidgetRef ref, NetworkReachabilityDto reachability) =>
      switch (reachability) {
        NetworkReachabilityDto.loopbackOnly => t(
          ref,
          'desktop.status.network_loopback',
        ),
        NetworkReachabilityDto.remoteBindAllowed => t(
          ref,
          'desktop.status.network_non_loopback',
        ),
        NetworkReachabilityDto.offline => t(ref, 'desktop.status.network_off'),
      };

  String _networkTooltip(WidgetRef ref, NetworkReachabilityDto reachability) =>
      switch (reachability) {
        NetworkReachabilityDto.loopbackOnly => t(
          ref,
          'desktop.status.network_loopback_help',
        ),
        NetworkReachabilityDto.remoteBindAllowed => t(
          ref,
          'desktop.status.network_non_loopback_help',
        ),
        NetworkReachabilityDto.offline => t(
          ref,
          'desktop.status.network_off_help',
        ),
      };

  /// Reachability dot color is a total function over the sealed enum.
  /// Adding a new variant in `upeg-frb` is a compile error here until
  /// the switch arm is added — the status bar can never silently
  /// render an unknown reachability.
  Color _dotColor(UpegTokens tokens, NetworkReachabilityDto reachability) {
    switch (reachability) {
      case NetworkReachabilityDto.loopbackOnly:
        return tokens.accent;
      case NetworkReachabilityDto.remoteBindAllowed:
        return tokens.warn;
      case NetworkReachabilityDto.offline:
        // fg3, not fg4: the reachability dot is always-visible status
        // information — it must clear UpegTokens.minNonTextContrast
        // against bg2 (fg4 sits at ~2.4:1).
        return tokens.fg3;
    }
  }

  /// fg3, not fg4: every string in this bar (network label, board
  /// name, paused chip, import count, version) is always-visible
  /// status information. fg4 lands at ~2.4:1 against bg2 — below even
  /// the WCAG large-text/non-text 3:1 floor — while fg3 clears it in
  /// both themes (pinned by the upeg_theme contrast tests).
  TextStyle _baseTextStyle(UpegTokens tokens) => TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    color: tokens.fg3,
    height: 1.0,
  );
}

/// Compact, always-visible context indicator. The visible label deliberately
/// uses only the configured project name; the complete root remains available
/// via tooltip so a long filesystem path cannot crowd a narrow status bar.
class _ProjectContextStatus extends ConsumerWidget {
  const _ProjectContextStatus();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    final project = switch (ref.watch(projectContextProvider)) {
      AsyncData(:final value) => value,
      _ => null,
    };
    if (project == null) {
      return Text(
        t(ref, 'desktop.status.project_global'),
        key: const Key('status-project-context'),
        overflow: TextOverflow.ellipsis,
        style: _statusStyle(tokens),
      );
    }
    final label = t(ref, 'desktop.status.project', {'name': project.name});
    return Tooltip(
      message: project.root,
      child: Text(
        label,
        key: const Key('status-project-context'),
        overflow: TextOverflow.ellipsis,
        style: _statusStyle(tokens),
      ),
    );
  }

  TextStyle _statusStyle(UpegTokens tokens) => TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    color: tokens.fg3,
    height: 1.0,
  );
}
