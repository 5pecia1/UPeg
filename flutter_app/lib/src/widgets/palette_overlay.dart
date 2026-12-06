/// Cmd/Ctrl-K command palette.
///
/// Results expose one current-board add button. Every activation of it makes
/// a new placement, even when the same catalogue tool is already present.
/// Plain Enter opens/runs a tool without manufacturing a placement; primary
/// Enter adds one placement, focuses that exact instance, then activates it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:upeg/src/platform/web_tool_home.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/keyboard/keyboard_command_resolver.dart';
import 'package:upeg/src/platform/keyboard_label.dart';
import 'package:upeg/src/rust/api/keyboard.dart';
import 'package:upeg/src/rust/api/palette.dart';
import 'package:upeg/src/rust/api/tools.dart' show ToolDto;
import 'package:upeg/src/widgets/expanded_modal/kind_badge.dart';
import 'package:upeg/src/widgets/no_transition_dialog.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/pegboard_mutations_provider.dart';
import 'package:upeg/src/state/pin_provider.dart';
import 'package:upeg/src/state/tag_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

typedef _PaletteEntry = ({PaletteHit hit, PinKey? pinKey, String? pinHint});

typedef PaletteHitCallback = void Function(PaletteHit hit, PinKey? pinKey);

const double _paletteFooterGroupGap = 12;
const double _paletteFooterRunGap = 6;
const double _paletteFooterKeyLabelGap = 4;

class PaletteOverlay extends ConsumerStatefulWidget {
  const PaletteOverlay({required this.onPick, super.key});

  final PaletteHitCallback onPick;

  @override
  ConsumerState<PaletteOverlay> createState() => _PaletteOverlayState();
}

class _PaletteOverlayState extends ConsumerState<PaletteOverlay> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  int _highlighted = 0;
  bool _searchCurrentTag = false;
  bool _pinPending = false;
  String? _pinFeedback;
  bool _pinFeedbackIsError = false;

  @override
  void initState() {
    super.initState();
    final String initial = ref.read(paletteQueryProvider);
    _controller = TextEditingController(text: initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _move(int delta, int max) {
    if (max == 0) return;
    setState(() {
      _highlighted = (_highlighted + delta).clamp(0, max - 1);
    });
    // Scroll the highlighted item into view after the frame builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        final position = _scrollController.position;
        // Rows grow when their expert identity or placement hint is revealed;
        // estimate from the actual content extent instead of assuming 48px.
        final extent = position.maxScrollExtent + position.viewportDimension;
        final offset = (_highlighted * extent / max).clamp(
          0.0,
          position.maxScrollExtent,
        );
        _scrollController.animateTo(
          offset,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _commit(List<_PaletteEntry> hits) {
    if (hits.isEmpty) return;
    final i = _highlighted.clamp(0, hits.length - 1);
    _pickHit(hits[i].hit, hits[i].pinKey);
  }

  /// Shared Enter / row-tap path: reveal the tool's pinned board (if
  /// any), close the palette, then forward the hit to the caller so the
  /// activation lands on the already-visible pin.
  void _pickHit(PaletteHit hit, PinKey? pinKey) {
    Navigator.of(context).pop();
    widget.onPick(hit, pinKey);
  }

  /// Cmd/Ctrl+Enter — open the selected hit AND pin it onto the
  /// active board in one shot. The meta/control modifier case is
  /// checked (and early-outs) before the plain-Enter case. The
  /// A failed write keeps the palette open so the action can be retried.
  /// Inventory row H06.
  Future<void> _commitWithPin(PaletteHit hit) async {
    if (_pinPending) return;
    final toolId = ToolId.parse(hit.id);
    final pinKey = await _addToCurrentBoard(toolId);
    if (pinKey == null || !mounted) return;
    Navigator.of(context).pop();
    widget.onPick(hit, pinKey);
  }

  Future<PinKey?> _addToCurrentBoard(ToolId toolId) async {
    if (_pinPending) return null;
    final boardKey = ref.read(currentBoardKeyProvider);
    if (boardKey == null) {
      _showPinFeedback(t(ref, 'modal.pin.no_active_board'), isError: true);
      return null;
    }

    setState(() {
      _pinPending = true;
      _pinFeedback = null;
    });
    final pinId = await ref
        .read(pegboardMutationsProvider)
        .add(boardKey, toolId);
    if (!mounted) return null;
    if (pinId == null) {
      setState(() {
        _pinPending = false;
        _pinFeedback = t(ref, 'modal.pin.failed_generic');
        _pinFeedbackIsError = true;
      });
      return null;
    }

    ref.read(focusedPinProvider.notifier).focus(pinId);
    final boards = ref.read(boardsProvider).value ?? const [];
    var boardTitle = boardKey.value;
    for (final board in boards) {
      if (board.key == boardKey.value) {
        boardTitle = board.title;
        break;
      }
    }
    setState(() {
      _pinPending = false;
      _pinFeedback = t(ref, 'modal.pin.success', {
        'tool_id': toolId.value,
        'board': boardTitle,
      });
      _pinFeedbackIsError = false;
    });
    return (boardKey, pinId);
  }

  void _showPinFeedback(String message, {required bool isError}) {
    if (!mounted) return;
    setState(() {
      _pinFeedback = message;
      _pinFeedbackIsError = isError;
    });
  }

  KeyEventResult _handlePaletteKey(KeyEvent event, List<_PaletteEntry> hits) {
    if (primaryFocusHasActiveTextComposition()) return KeyEventResult.ignored;
    if (isPrimaryKeyboardShortcut(event, 'Enter')) {
      if (event is KeyDownEvent && hits.isNotEmpty) {
        unawaited(
          _commitWithPin(hits[_highlighted.clamp(0, hits.length - 1)].hit),
        );
      }
      return KeyEventResult.handled;
    }
    final cmd = resolveKeyboardCommand(
      ref,
      event,
      scope: KeyboardScopeDto.toolPicker,
    );
    return switch (cmd) {
      KeyboardCommandDto_Move(:final direction) => _moveCommand(
        direction,
        hits.length,
      ),
      KeyboardCommandDto_Commit() => _commitCommand(hits),
      KeyboardCommandDto_Cancel() => _cancelCommand(),
      _ => KeyEventResult.ignored,
    };
  }

  KeyEventResult _moveCommand(DirectionDto direction, int hitCount) {
    return switch (direction) {
      DirectionDto.down => _moveBy(1, hitCount),
      DirectionDto.up => _moveBy(-1, hitCount),
      _ => KeyEventResult.ignored,
    };
  }

  KeyEventResult _moveBy(int delta, int hitCount) {
    _move(delta, hitCount);
    return KeyEventResult.handled;
  }

  KeyEventResult _commitCommand(List<_PaletteEntry> hits) {
    _commit(hits);
    return KeyEventResult.handled;
  }

  KeyEventResult _cancelCommand() {
    Navigator.of(context).pop();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final AsyncValue<List<PaletteHit>> rawResults = ref.watch(
      paletteResultsProvider,
    );
    // The board's tag filters its pins, but tool discovery starts across
    // the catalogue. Narrow the palette only after the user opts in.
    final TagSelection boardTag = ref.watch(selectedTagProvider);
    final selectedTag = _searchCurrentTag ? boardTag : const TagAll();
    final AsyncValue<List<PaletteHit>> results = switch (selectedTag) {
      TagAll() => rawResults,
      TagSpecific(:final tag) => rawResults.whenData((hits) {
        final allowed = ref
            .watch(toolsForTagProvider(tag))
            .map((t) => t.id)
            .toSet();
        return [
          for (final hit in hits)
            if (allowed.contains(hit.id)) hit,
        ];
      }),
    };
    // Search must expose every Desktop-searchable tool. The dialog height
    // stays bounded by the surrounding ConstrainedBox; the ListView scrolls
    // instead of dropping rows.
    final boardKey = ref.watch(currentBoardKeyProvider);
    final query = ref.watch(paletteQueryProvider);
    final placements = boardKey == null || query.trim().isNotEmpty
        ? null
        : ref
              .watch(layoutProvider(LayoutQuery.all(boardKey)))
              .value
              ?.placements;
    final rankedResults = results.whenData((hits) {
      final byId = {for (final hit in hits) hit.id: hit};
      final pinned = <_PaletteEntry>[];
      final pinnedIds = <String>{};
      if (boardKey != null && placements != null) {
        // Keep each placement distinct, without displaying saved values
        // (which may contain secrets). Presets precede ordinary pins.
        for (final preset in [true, false]) {
          for (final pin in placements) {
            if ((pin.argsPresetJson != null) != preset) continue;
            final hit = byId[pin.toolId];
            if (hit == null) continue;
            pinnedIds.add(pin.toolId);
            pinned.add((
              hit: hit,
              pinKey: (boardKey, PinId.parse(pin.pinId)),
              pinHint: t(
                ref,
                preset ? 'palette.saved_pin' : 'palette.board_pin',
                {'col': '${pin.x + 1}', 'row': '${pin.y + 1}'},
              ),
            ));
          }
        }
      }
      return [
        ...pinned,
        for (final hit in hits)
          if (!pinnedIds.contains(hit.id))
            (hit: hit, pinKey: null, pinHint: null),
      ];
    });
    final hits = rankedResults.value ?? const <_PaletteEntry>[];
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.escape) {
          return KeyEventResult.ignored;
        }
        if (primaryFocusHasActiveTextComposition()) {
          return KeyEventResult.skipRemainingHandlers;
        }
        return _cancelCommand();
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        alignment: Alignment.topCenter,
        insetPadding: const EdgeInsets.only(top: 96, left: 16, right: 16),
        elevation: 0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 480),
          child: Container(
            decoration: BoxDecoration(
              color: tokens.surface,
              border: Border.all(color: tokens.line),
              borderRadius: BorderRadius.circular(8),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 60,
                  offset: Offset(0, 20),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PaletteHeader(
                  tokens: tokens,
                  controller: _controller,
                  focusNode: _focusNode,
                  onChanged: (value) {
                    ref.read(paletteQueryProvider.notifier).state = value;
                    setState(() => _highlighted = 0);
                  },
                  onKey: (event) => _handlePaletteKey(event, hits),
                ),
                if (boardTag case TagSpecific(:final tag))
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FilterChip(
                        key: const Key('palette-current-tag-chip'),
                        label: Text(
                          t(ref, 'palette.search_current_tag', {'tag': tag}),
                        ),
                        selected: _searchCurrentTag,
                        onSelected: (selected) => setState(() {
                          _searchCurrentTag = selected;
                          _highlighted = 0;
                        }),
                      ),
                    ),
                  ),
                Flexible(
                  child: _PaletteBody(
                    tokens: tokens,
                    query: ref.watch(paletteQueryProvider),
                    results: rankedResults,
                    highlighted: _highlighted,
                    currentBoardKey: ref.watch(currentBoardKeyProvider),
                    scrollController: _scrollController,
                    onHover: (i) => setState(() => _highlighted = i),
                    onPick: _pickHit,
                    onPickWithPin: (hit) => unawaited(_commitWithPin(hit)),
                    onAdd: (toolId) => unawaited(_addToCurrentBoard(toolId)),
                    pinPending: _pinPending,
                  ),
                ),
                if (_pinFeedback case final message?)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      key: const Key('palette-pin-feedback'),
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                      child: Text(
                        message,
                        style: TextStyle(
                          color: _pinFeedbackIsError ? tokens.warn : tokens.fg2,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
                if (kIsWeb)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      key: const Key('public-tools-directory'),
                      onPressed: openWebToolDirectory,
                      child: Text(t(ref, 'palette.browse_directory')),
                    ),
                  ),
                _PaletteFooter(tokens: tokens, count: hits.length),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PaletteHeader extends ConsumerWidget {
  const _PaletteHeader({
    required this.tokens,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onKey,
  });

  final UpegTokens tokens;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final KeyEventResult Function(KeyEvent) onKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.lineSoft)),
      ),
      child: Row(
        children: [
          Text(
            '›',
            style: TextStyle(
              color: tokens.fg3,
              fontSize: 11,
              fontFamily: upegMonoFontFamily,
              fontFamilyFallback: upegMonoFontFamilyFallback,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Focus(
              canRequestFocus: false,
              onKeyEvent: (_, event) => onKey(event),
              child: TextField(
                key: const Key('palette-query-field'),
                controller: controller,
                focusNode: focusNode,
                autofocus: true,
                style: TextStyle(
                  fontFamily: upegMonoFontFamily,
                  fontFamilyFallback: upegMonoFontFamilyFallback,
                  fontSize: 14,
                  color: tokens.fg,
                ),
                cursorColor: tokens.accent,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                  hintText: t(ref, 'palette.placeholder'),
                  hintStyle: TextStyle(color: tokens.fg3, fontSize: 14),
                ),
                onChanged: onChanged,
              ),
            ),
          ),
          const SizedBox(width: 10),
          _Kbd(tokens: tokens, text: 'esc'),
        ],
      ),
    );
  }
}

class _PaletteBody extends ConsumerWidget {
  const _PaletteBody({
    required this.tokens,
    required this.query,
    required this.results,
    required this.highlighted,
    required this.currentBoardKey,
    required this.scrollController,
    required this.onHover,
    required this.onPick,
    required this.onPickWithPin,
    required this.onAdd,
    required this.pinPending,
  });

  final UpegTokens tokens;
  final String query;
  final AsyncValue<List<_PaletteEntry>> results;
  final int highlighted;

  /// Active board key — enables the current-board add button on
  /// each row. `null` while the BoardPage hasn't seeded the selection
  /// yet; the row hides the pin affordance in that case so we never
  /// dispatch a pin against an unknown board.
  final BoardKey? currentBoardKey;

  final ScrollController scrollController;

  final ValueChanged<int> onHover;
  final PaletteHitCallback onPick;
  final ValueChanged<PaletteHit> onPickWithPin;
  final ValueChanged<ToolId> onAdd;
  final bool pinPending;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // H07 — distinguish "empty toolbox" (no tools registered at all)
    // from an empty browse result. Empty query itself is not an empty
    // state anymore; Rust search returns browseable tools for it.
    final List<ToolDto>? toolbox = ref.watch(toolsProvider).value;
    final bool toolboxIsEmpty = toolbox != null && toolbox.isEmpty;
    if (toolboxIsEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        key: const Key('palette-empty-toolbox'),
        child: Text(
          t(ref, 'palette.empty_toolbox'),
          style: TextStyle(color: tokens.fg3, fontSize: 12),
        ),
      );
    }
    return results.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          t(ref, 'common.search_failed', {'msg': '$err'}),
          style: TextStyle(color: tokens.warn),
        ),
      ),
      data: (rawHits) {
        // Render every match; the route's max height makes the list scroll
        // instead of hiding rows.
        final hits = rawHits;
        if (hits.isEmpty) {
          // Echo the trimmed query so users see what they typed. The
          // empty-toolbox copy is reserved for the (rare) case the user
          // hasn't typed anything yet — for an explicit search we
          // route through the localised `palette.no_match` template.
          final trimmed = query.trim();
          final hint = t(ref, 'palette.no_match', {'needle': trimmed});
          return Padding(
            padding: const EdgeInsets.all(16),
            key: const Key('palette-no-results'),
            child: Text(
              hint,
              style: TextStyle(color: tokens.fg3, fontSize: 12),
            ),
          );
        }
        return ListView.builder(
          controller: scrollController,
          shrinkWrap: true,
          padding: const EdgeInsets.all(6),
          itemCount: hits.length,
          itemBuilder: (context, i) {
            final entry = hits[i];
            final hit = entry.hit;
            final highlighted = i == this.highlighted;
            return _PaletteRow(
              key: ValueKey(
                entry.pinKey == null
                    ? 'palette-hit-${hit.id}'
                    : 'palette-pin-${entry.pinKey!.$2.value}',
              ),
              tokens: tokens,
              hit: hit,
              highlighted: highlighted,
              pinHint: entry.pinHint,
              showIdentity:
                  highlighted ||
                  hits.any(
                    (other) =>
                        other.hit.id != hit.id && other.hit.label == hit.label,
                  ),
              currentBoardKey: currentBoardKey,
              onHover: () => onHover(i),
              onTap: () => onPick(hit, entry.pinKey),
              onPickWithPin: () => onPickWithPin(hit),
              onAdd: onAdd,
              pinPending: pinPending,
            );
          },
        );
      },
    );
  }
}

class _PaletteRow extends ConsumerWidget {
  const _PaletteRow({
    required this.tokens,
    required this.hit,
    required this.highlighted,
    required this.pinHint,
    required this.showIdentity,
    required this.currentBoardKey,
    required this.onHover,
    required this.onTap,
    required this.onPickWithPin,
    required this.onAdd,
    required this.pinPending,
    super.key,
  });

  final UpegTokens tokens;
  final PaletteHit hit;
  final bool highlighted;
  final String? pinHint;
  final bool showIdentity;
  final BoardKey? currentBoardKey;
  final VoidCallback onHover;
  final VoidCallback onTap;
  final VoidCallback onPickWithPin;
  final ValueChanged<ToolId> onAdd;
  final bool pinPending;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = highlighted ? tokens.surface2 : Colors.transparent;
    final toolId = ToolId.parse(hit.id);
    return MouseRegion(
      onEnter: (_) => onHover(),
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (!isPrimaryKeyboardShortcut(event, 'Enter')) {
            return KeyEventResult.ignored;
          }
          if (event is KeyDownEvent && !pinPending) onPickWithPin();
          return KeyEventResult.handled;
        },
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(5),
            side: BorderSide(
              color: highlighted ? tokens.focusRing : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  key: Key('palette-open-${hit.id}'),
                  button: true,
                  child: InkWell(
                    onTap: onTap,
                    onFocusChange: (focused) {
                      if (focused) onHover();
                    },
                    focusColor: tokens.focusRing.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(5),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          if (pinHint != null) ...[
                            Icon(
                              Icons.push_pin_outlined,
                              size: 14,
                              color: tokens.fg2,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Tooltip(
                                  message: hit.id,
                                  child: Text(
                                    hit.label,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: tokens.fg,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (pinHint != null)
                                  Text(
                                    pinHint!,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: tokens.fg2,
                                      fontSize: 11,
                                    ),
                                  ),
                                if (hit.description.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      hit.description,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: tokens.fg3,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                if (showIdentity)
                                  Row(
                                    children: [
                                      KindBadge(
                                        key: Key(
                                          'palette-kind-badge-${hit.id}',
                                        ),
                                        pinKind: hit.pinKind,
                                      ),
                                      if (hit.label != hit.id) ...[
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            hit.id,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontFamily: upegMonoFontFamily,
                                              fontFamilyFallback:
                                                  upegMonoFontFamilyFallback,
                                              fontSize: 11,
                                              color: tokens.fg2,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (currentBoardKey != null)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: TextButton(
                    key: Key('palette-add-${hit.id}'),
                    onPressed: pinPending ? null : () => onAdd(toolId),
                    child: Text(
                      t(ref, 'desktop.tab.add_tool'),
                      semanticsLabel:
                          '${t(ref, 'desktop.tab.add_tool')} · ${hit.label}',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaletteFooter extends ConsumerWidget {
  const _PaletteFooter({required this.tokens, required this.count});
  final UpegTokens tokens;

  /// Number of visible hits — drives the count summary (H09). Zero
  /// hides the summary so an empty-state palette doesn't shout
  /// "0 tools".
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(keyboardPlatformProvider);
    final boardCount = ref.watch(boardsProvider).value?.length ?? 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: tokens.lineSoft)),
      ),
      child: Wrap(
        spacing: _paletteFooterGroupGap,
        runSpacing: _paletteFooterRunGap,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _FooterShortcut(
            tokens: tokens,
            keyLabel: '↑↓',
            label: t(ref, 'palette.footer.navigate'),
          ),
          _FooterShortcut(
            tokens: tokens,
            keyLabel: '↵',
            label: t(ref, 'palette.footer.open'),
          ),
          _FooterShortcut(
            tokens: tokens,
            keyLabel: shortcutLabel(platform, '↵'),
            label: t(ref, 'palette.footer.open_pin'),
          ),
          if (count > 0)
            Text(
              t(ref, 'palette.footer.summary', {
                'count': '$count',
                'total': '$boardCount',
              }),
              key: const Key('palette-count-summary'),
              style: _paletteFooterTextStyle(tokens),
            ),
        ],
      ),
    );
  }
}

class _FooterShortcut extends StatelessWidget {
  const _FooterShortcut({
    required this.tokens,
    required this.keyLabel,
    required this.label,
  });

  final UpegTokens tokens;
  final String keyLabel;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Kbd(tokens: tokens, text: keyLabel),
        const SizedBox(width: _paletteFooterKeyLabelGap),
        Text(label, style: _paletteFooterTextStyle(tokens)),
      ],
    );
  }
}

TextStyle _paletteFooterTextStyle(UpegTokens tokens) => TextStyle(
  fontFamily: upegMonoFontFamily,
  fontFamilyFallback: upegMonoFontFamilyFallback,
  fontSize: 10,
  color: tokens.fg4,
);

class _Kbd extends StatelessWidget {
  const _Kbd({required this.tokens, required this.text});
  final UpegTokens tokens;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: tokens.surface2,
        border: Border.all(color: tokens.line),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: upegMonoFontFamily,
          fontFamilyFallback: upegMonoFontFamilyFallback,
          fontSize: 11,
          color: tokens.fg2,
          height: 1.0,
        ),
      ),
    );
  }
}

/// Helper for [BoardPage] / shortcuts.
Future<void> showPaletteOverlay(
  BuildContext context, {
  required PaletteHitCallback onPick,
}) {
  return showNoTransitionDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (_) => PaletteOverlay(onPick: onPick),
  );
}
