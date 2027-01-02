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
import 'package:upeg/src/rust/api/pegboard.dart' show PlacementDto;
import 'package:upeg/src/rust/api/tools.dart' show ToolDto;
import 'package:upeg/src/features/host_attach/host_attach_config_provider.dart';
import 'package:upeg/src/rust/api/capability.dart';
import 'package:upeg/src/state/capability_provider.dart';
import 'package:upeg/src/theme/tool_icons.dart';
import 'package:upeg/src/widgets/expanded_modal/kind_badge.dart';
import 'package:upeg/src/widgets/palette/tool_open_label.dart';
import 'package:upeg/src/widgets/palette/tool_search_field.dart';
import 'package:upeg/src/widgets/no_transition_dialog.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/pegboard_mutations_provider.dart';
import 'package:upeg/src/state/pin_provider.dart';
import 'package:upeg/src/state/tag_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

part 'palette/palette_result_row.dart';

typedef _PaletteEntry = ({PaletteHit hit, PinKey? pinKey, String? pinHint});

typedef PaletteHitCallback = void Function(PaletteHit hit, PinKey? pinKey);

const double _paletteFooterGroupGap = 12;
const double _paletteFooterRunGap = 6;
const double _paletteFooterKeyLabelGap = 4;

class PaletteOverlay extends ConsumerStatefulWidget {
  const PaletteOverlay({required this.onPick, this.onRevealPin, super.key});

  final PaletteHitCallback onPick;
  final ValueChanged<PinKey>? onRevealPin;

  @override
  ConsumerState<PaletteOverlay> createState() => _PaletteOverlayState();
}

class _PaletteOverlayState extends ConsumerState<PaletteOverlay> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  int _highlighted = 0;
  // Keep row identity stable when keyboard focus or the pointer moves.
  final _rowKeys = <int, GlobalKey>{};
  bool _searchCurrentTag = false;
  bool _searchBoardPins = false;
  bool _pinPending = false;
  String? _pinFeedback;
  bool _pinFeedbackIsError = false;
  PinKey? _addedPin;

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
      if (!mounted) return;
      final target = _rowKeys[_highlighted]?.currentContext?.findRenderObject();
      if (target != null && target.attached && _scrollController.hasClients) {
        unawaited(
          _scrollController.position.ensureVisible(
            target,
            alignmentPolicy: delta > 0
                ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
                : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 100),
            curve: Curves.easeOut,
          ),
        );
      } else if (_scrollController.hasClients) {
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
    _pickEntry(hits[i]);
  }

  void _pickEntry(_PaletteEntry entry) {
    final pin = entry.pinKey;
    if (_searchBoardPins && pin != null && widget.onRevealPin != null) {
      _revealPin(pin);
      return;
    }
    _pickHit(entry.hit, pin);
  }

  void _revealPin(PinKey pin) {
    Navigator.of(context).pop();
    widget.onRevealPin?.call(pin);
  }

  void _pickHit(PaletteHit hit, PinKey? pinKey) {
    Navigator.of(context).pop();
    widget.onPick(hit, pinKey);
  }

  /// Cmd/Ctrl+Enter — open the selected hit AND pin it onto the
  /// active board in one shot. The meta/control modifier case is
  /// checked (and early-outs) before the plain-Enter case.
  /// A failed write keeps the palette open so the action can be retried.
  /// Inventory row H06.
  Future<void> _commitWithPin(PaletteHit hit) async {
    if (_pinPending) return;
    final pinKey = await _addToCurrentBoard(hit);
    if (pinKey == null || !mounted) return;
    Navigator.of(context).pop();
    widget.onPick(hit, pinKey);
  }

  Future<PinKey?> _addToCurrentBoard(PaletteHit hit) async {
    if (_pinPending) return null;
    final boardKey = ref.read(currentBoardKeyProvider);
    if (boardKey == null) {
      _showPinFeedback(tRead(ref, 'modal.pin.no_active_board'), isError: true);
      return null;
    }

    setState(() {
      _pinPending = true;
      _pinFeedback = null;
      _addedPin = null;
    });
    final pinId = await ref
        .read(pegboardMutationsProvider)
        .add(boardKey, ToolId.parse(hit.id));
    if (!mounted) return null;
    if (pinId == null) {
      setState(() {
        _pinPending = false;
        _pinFeedback = tRead(ref, 'modal.pin.failed_generic');
        _pinFeedbackIsError = true;
      });
      return null;
    }

    ref.read(focusedPinProvider.notifier).focus(pinId);
    final boardTitle = ref.read(boardTitleProvider(boardKey));
    setState(() {
      _pinPending = false;
      _addedPin = (boardKey, pinId);
      _pinFeedback = tRead(ref, 'directory.pinned', {
        'tool': hit.label,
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

  void _highlightFirst() {
    _highlighted = 0;
    _pinFeedback = null;
    _addedPin = null;
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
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
    final List<PlacementDto> placements = boardKey == null
        ? const []
        : ref
                  .watch(layoutProvider(LayoutQuery.all(boardKey)))
                  .value
                  ?.placements ??
              const [];
    final boardTitle = ref.watch(currentBoardTitleProvider);
    final browsing = query.trim().isEmpty;
    final available =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    final short = available < 440;
    final narrow = MediaQuery.sizeOf(context).width < 560;
    final canFilter =
        (placements.isNotEmpty && boardTitle != null) ||
        boardTag is TagSpecific;
    final rankedResults = results.whenData((hits) {
      final byId = {for (final hit in hits) hit.id: hit};
      final pinned = <_PaletteEntry>[];
      final pinnedIds = <String>{};
      if (boardKey != null && (browsing || _searchBoardPins)) {
        // Preserve the identity of each placement without showing saved
        // arguments. A matching tool can have several independent pins.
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
        if (!_searchBoardPins)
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
        backgroundColor: tokens.surface,
        alignment: Alignment.topCenter,
        insetPadding: EdgeInsets.fromLTRB(
          12,
          short ? 6 : (available * .09).clamp(18, 80),
          12,
          short ? 6 : 18,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  narrow ? 12 : 20,
                  short ? 8 : 10,
                  narrow ? 12 : 20,
                  8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    if (!short)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              t(ref, 'directory.palette_title'),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          IconButton(
                            tooltip: t(ref, 'directory.close'),
                            onPressed: _cancelCommand,
                            icon: const Icon(Icons.close_rounded, size: 22),
                          ),
                        ],
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: Focus(
                            canRequestFocus: false,
                            onKeyEvent: (_, event) =>
                                _handlePaletteKey(event, hits),
                            child: ToolSearchField(
                              key: const Key('palette-query-field'),
                              controller: _controller,
                              focusNode: _focusNode,
                              autofocus: true,
                              hintText: t(ref, 'palette.placeholder'),
                              onChanged: (value) {
                                ref.read(paletteQueryProvider.notifier).state =
                                    value;
                                setState(_highlightFirst);
                              },
                            ),
                          ),
                        ),
                        if (short)
                          IconButton(
                            tooltip: t(ref, 'directory.close'),
                            onPressed: _cancelCommand,
                            icon: const Icon(Icons.close_rounded, size: 22),
                          ),
                      ],
                    ),
                    if (canFilter)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: 8,
                          children: [
                            if (boardTitle != null && placements.isNotEmpty)
                              FilterChip(
                                key: const Key('palette-board-pins-chip'),
                                avatar: _searchBoardPins
                                    ? null
                                    : const Icon(
                                        Icons.push_pin_outlined,
                                        size: 17,
                                      ),
                                label: Text(
                                  _searchBoardPins
                                      ? t(ref, 'directory.board_pins', {
                                          'board': boardTitle,
                                        })
                                      : t(ref, 'workspace.pin_scope'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                selected: _searchBoardPins,
                                onSelected: (selected) {
                                  setState(() {
                                    _searchBoardPins = selected;
                                    _highlightFirst();
                                  });
                                  _focusNode.requestFocus();
                                },
                              ),
                            if (boardTag case TagSpecific(:final tag))
                              FilterChip(
                                key: const Key('palette-current-tag-chip'),
                                label: Text(
                                  t(ref, 'palette.search_current_tag', {
                                    'tag': tag,
                                  }),
                                ),
                                selected: _searchCurrentTag,
                                onSelected: (selected) {
                                  setState(() {
                                    _searchCurrentTag = selected;
                                    _highlightFirst();
                                  });
                                  _focusNode.requestFocus();
                                },
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              Flexible(
                child: _PaletteBody(
                  tokens: tokens,
                  query: query,
                  results: rankedResults,
                  highlighted: _highlighted,
                  rowKey: (i) => _rowKeys.putIfAbsent(i, GlobalKey.new),
                  boardTitle: boardTitle,
                  searchBoardPins: _searchBoardPins,
                  scrollController: _scrollController,
                  onHover: (i) => setState(() => _highlighted = i),
                  onPick: _pickEntry,
                  onRevealPin: widget.onRevealPin == null ? null : _revealPin,
                  onPickWithPin: (hit) => unawaited(_commitWithPin(hit)),
                  onAdd: (hit) => unawaited(_addToCurrentBoard(hit)),
                  pinPending: _pinPending,
                ),
              ),
              if (_pinFeedback case final message?)
                Semantics(
                  liveRegion: true,
                  child: Padding(
                    key: const Key('palette-pin-feedback'),
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(
                          message,
                          style: TextStyle(
                            color: _pinFeedbackIsError
                                ? tokens.warn
                                : tokens.fg2,
                            fontSize: 13,
                          ),
                        ),
                        if (_addedPin case final pin?
                            when widget.onRevealPin != null)
                          TextButton(
                            onPressed: () => _revealPin(pin),
                            child: Text(t(ref, 'directory.show_pin')),
                          ),
                      ],
                    ),
                  ),
                ),
              if (!short)
                _PaletteFooter(
                  tokens: tokens,
                  count: hits.length,
                  boardTitle: boardTitle,
                  revealsPin: _searchBoardPins && widget.onRevealPin != null,
                ),
            ],
          ),
        ),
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
    required this.rowKey,
    required this.boardTitle,
    required this.searchBoardPins,
    required this.scrollController,
    required this.onHover,
    required this.onPick,
    required this.onRevealPin,
    required this.onPickWithPin,
    required this.onAdd,
    required this.pinPending,
  });

  final UpegTokens tokens;
  final String query;
  final AsyncValue<List<_PaletteEntry>> results;
  final int highlighted;
  final GlobalKey Function(int) rowKey;

  final String? boardTitle;
  final bool searchBoardPins;

  final ScrollController scrollController;

  final ValueChanged<int> onHover;
  final ValueChanged<_PaletteEntry> onPick;
  final ValueChanged<PinKey>? onRevealPin;
  final ValueChanged<PaletteHit> onPickWithPin;
  final ValueChanged<PaletteHit> onAdd;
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
          final hint = searchBoardPins && boardTitle != null
              ? t(ref, 'directory.no_pins_found', {'board': boardTitle!})
              : t(ref, 'palette.no_match', {'needle': trimmed});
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
            final pin = entry.pinKey;
            final section = i == 0 && pin != null && !searchBoardPins
                ? t(ref, 'directory.board_pins', {'board': boardTitle ?? ''})
                : i > 0 && pin == null && hits[i - 1].pinKey != null
                ? t(ref, 'directory.toolbox_results')
                : null;
            return Column(
              key: rowKey(i),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (section != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                    child: Semantics(
                      header: true,
                      child: Text(
                        section,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                _PaletteRow(
                  key: ValueKey(
                    pin == null
                        ? 'palette-hit-${hit.id}'
                        : 'palette-pin-${pin.$2.value}',
                  ),
                  tokens: tokens,
                  hit: hit,
                  highlighted: highlighted,
                  pinHint: entry.pinHint,
                  pinId: pin?.$2,
                  showIdentity:
                      highlighted ||
                      hits.any(
                        (other) =>
                            other.hit.id != hit.id &&
                            other.hit.label == hit.label,
                      ),
                  boardTitle: boardTitle,
                  onHover: () => onHover(i),
                  onTap: () => onPick(entry),
                  revealOnTap: searchBoardPins && onRevealPin != null,
                  onReveal:
                      pin == null || onRevealPin == null || searchBoardPins
                      ? null
                      : () => onRevealPin!(pin),
                  onPickWithPin: () => onPickWithPin(hit),
                  onAdd: onAdd,
                  pinPending: pinPending,
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _PaletteFooter extends ConsumerWidget {
  const _PaletteFooter({
    required this.tokens,
    required this.count,
    required this.boardTitle,
    required this.revealsPin,
  });

  final UpegTokens tokens;
  final String? boardTitle;
  final bool revealsPin;

  /// Number of visible hits — drives the count summary (H09). Zero
  /// hides the summary so an empty-state palette doesn't shout
  /// "0 tools".
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(keyboardPlatformProvider);
    final boardCount = ref.watch(boardsProvider).value?.length ?? 0;
    final style = _paletteFooterTextStyle(tokens);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxWidth < 540 ||
            MediaQuery.textScalerOf(context).scale(12) > 16;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: tokens.lineSoft)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact) ...[
                Wrap(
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
                      label: t(
                        ref,
                        revealsPin
                            ? 'directory.show_pin'
                            : 'palette.footer.open',
                      ),
                    ),
                    _FooterShortcut(
                      tokens: tokens,
                      keyLabel: shortcutLabel(platform, '↵'),
                      label: t(ref, 'palette.footer.open_pin'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        if (count > 0)
                          Text(
                            t(
                              ref,
                              revealsPin
                                  ? 'directory.pin_results'
                                  : 'palette.footer.summary',
                              {'count': '$count', 'total': '$boardCount'},
                            ),
                            key: const Key('palette-count-summary'),
                            style: style,
                          ),
                        if (revealsPin ||
                            (boardTitle != null && (!compact || !kIsWeb)))
                          Text(
                            revealsPin
                                ? t(ref, 'workspace.pin_mode')
                                : t(ref, 'directory.pin_destination', {
                                    'board': boardTitle!,
                                  }),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                            style: style,
                          ),
                      ],
                    ),
                  ),
                  if (kIsWeb) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      key: const Key('public-tools-directory'),
                      onPressed: openWebToolDirectory,
                      child: Text(
                        t(
                          ref,
                          compact
                              ? 'directory.title'
                              : 'palette.browse_directory',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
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

TextStyle _paletteFooterTextStyle(UpegTokens tokens) =>
    TextStyle(fontSize: 12, color: tokens.fg2);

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
  ValueChanged<PinKey>? onRevealPin,
}) {
  return showNoTransitionDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (_) => PaletteOverlay(onPick: onPick, onRevealPin: onRevealPin),
  );
}
