/// Let a new board start with a search or one of its suggested tools.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/pegboard_mutations_provider.dart';
import 'package:upeg/src/state/suggestions_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/theme/tool_icons.dart';
import 'package:upeg/src/widgets/board_canvas/board_grid_metrics.dart';
import 'package:upeg/src/widgets/board_canvas/peg_mount.dart';
import 'package:upeg/src/widgets/board_canvas/board_read_layout.dart';

/// Catalog keys — the En/Ko copy lives in the Rust catalog
/// (upeg-pegboard-ui/src/i18n.rs) and renders through `t()`.
const String emptyBoardTitleKey = 'empty.pegboard.title';
const String emptyBoardCtaLabelKey = 'empty.find_tool_button';
const String emptyBoardHintTextKey = 'empty.pegboard.hint';
const String emptyBoardSuggestionsLabelKey = 'empty.suggestion_header';

class EmptyBoard extends ConsumerStatefulWidget {
  const EmptyBoard({
    required this.onOpenPalette,
    this.boardKey,
    this.arranging = false,
    super.key,
  });

  final VoidCallback onOpenPalette;
  final bool arranging;

  /// Active board key — drives the suggestion list + pin actions.
  /// `null` is allowed so old call sites (tests) keep compiling; the
  /// suggestion list is simply omitted when the key isn't known.
  final BoardKey? boardKey;

  @override
  ConsumerState<EmptyBoard> createState() => _EmptyBoardState();
}

class _EmptyBoardState extends ConsumerState<EmptyBoard> {
  bool _pinPending = false;
  String? _pinFailure;

  Future<void> _pinSuggestion(ToolDto tool) async {
    final boardKey = widget.boardKey;
    if (boardKey == null || _pinPending) return;
    setState(() {
      _pinPending = true;
      _pinFailure = null;
    });
    final pinId = await ref
        .read(pegboardMutationsProvider)
        .pin(boardKey, ToolId.parse(tool.id));
    if (!mounted) return;
    setState(() {
      _pinPending = false;
      _pinFailure = pinId == null
          ? tRead(ref, 'modal.pin.failed_generic')
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final key = widget.boardKey;
    final List<ToolDto> suggestions = key == null
        ? const <ToolDto>[]
        : ref.watch(emptyBoardSuggestionsProvider(key));
    final theme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final mobile = width < boardCanvasMobileBreakpoint;
        final readingColumns = widget.arranging
            ? null
            : boardReadingColumns(width);
        final columns = readingColumns ?? 6;
        final cellWidth = readingColumns == null
            ? BoardGridMetrics.fitCellWidth(width, columns)
            : BoardGridMetrics.fillCellWidth(width, columns);
        final inset = mobile
            ? 16.0
            : ((constraints.maxWidth -
                          BoardGridMetrics.pixelW(columns, width: cellWidth)) /
                      2)
                  .clamp(UpegSizing.pegboardPadding, double.infinity);
        final wide = constraints.maxWidth - inset * 2 >= 540;
        final guidance = ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: BoardGridMetrics.pixelW(3, width: cellWidth),
          ),
          child: Material(
            elevation: 2,
            shadowColor: tokens.fg.withValues(alpha: .32),
            color: tokens.surface,
            borderRadius: BorderRadius.circular(UpegSizing.radius3),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      t(ref, emptyBoardTitleKey),
                      style: theme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(t(ref, emptyBoardHintTextKey), style: theme.bodyMedium),
                  if (suggestions.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text(
                      t(ref, emptyBoardSuggestionsLabelKey),
                      style: theme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    for (final tool in suggestions) ...[
                      Divider(height: 1, color: tokens.lineSoft),
                      _SuggestionTile(
                        key: Key('empty-board-suggestion-${tool.id}'),
                        tool: tool,
                        onTap: _pinPending
                            ? null
                            : () => unawaited(_pinSuggestion(tool)),
                      ),
                    ],
                  ],
                  if (_pinFailure case final error?)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        key: const Key('empty-board-pin-feedback'),
                        style: TextStyle(color: tokens.warn),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
        final ghost = SizedBox(
          key: const Key('empty-board-first-pin'),
          width: cellWidth,
          height: BoardGridMetrics.cellHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: FilledButton(
                  key: const Key('empty-board-cta'),
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.surface,
                    foregroundColor: tokens.accent,
                    padding: const EdgeInsets.all(8),
                    elevation: 2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(UpegSizing.radius3),
                    ),
                  ),
                  onPressed: widget.onOpenPalette,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.add_rounded, size: 32),
                      const SizedBox(height: 4),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(t(ref, emptyBoardCtaLabelKey)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Positioned(
                left: 0,
                right: 0,
                top: PegMountMetrics.top,
                child: Center(child: IgnorePointer(child: PegMount())),
              ),
            ],
          ),
        );
        return SingleChildScrollView(
          key: const Key('empty-board-card'),
          padding: EdgeInsets.symmetric(
            horizontal: inset,
            vertical: mobile ? 16 : UpegSizing.pegboardPadding,
          ),
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ghost,
                    const SizedBox(width: UpegSizing.pinGap),
                    Flexible(child: guidance),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [ghost, const SizedBox(height: 24), guidance],
                ),
        );
      },
    );
  }
}

class _SuggestionTile extends ConsumerWidget {
  const _SuggestionTile({required this.tool, required this.onTap, super.key});

  final ToolDto tool;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    final description = toolMetadata(
      ref,
      tool,
      key: 'description',
      fallback: tool.description,
    );
    final pin = t(ref, 'workspace.pin');
    return LayoutBuilder(
      builder: (context, constraints) {
        return ListTile(
          contentPadding: EdgeInsets.zero,
          minVerticalPadding: 10,
          leading: Icon(toolkitIcon(tool.toolkit), color: tokens.fg2),
          title: Text(
            toolMetadata(ref, tool, key: 'label', fallback: tool.label),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          subtitle: description.isEmpty
              ? null
              : Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
          enabled: onTap != null,
          onTap: onTap,
          trailing: constraints.maxWidth < 350
              ? Icon(
                  Icons.push_pin_outlined,
                  semanticLabel: pin,
                  color: tokens.accent,
                )
              : Text(
                  pin,
                  style: TextStyle(
                    color: tokens.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        );
      },
    );
  }
}

/// A filtered or unavailable board has a recovery action of its own.
class BoardNotice extends StatelessWidget {
  const BoardNotice({
    required this.icon,
    required this.title,
    required this.action,
    required this.onPressed,
    super.key,
  });
  final IconData icon;
  final String title, action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Material(
        color: context.upeg.surface,
        borderRadius: BorderRadius.circular(UpegSizing.radius3),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 28, color: context.upeg.fg3),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 14),
              OutlinedButton(onPressed: onPressed, child: Text(action)),
            ],
          ),
        ),
      ),
    ),
  );
}
