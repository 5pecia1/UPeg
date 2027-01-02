/// Renders the placements for one board.
///
/// Pegboard contract:
///   * peg-hole grid background,
///   * canonical [`UpegSizing.pinCellWidth`] columns laid out via an
///     absolute-position `Stack` so a stored `(x, y)` maps to the same
///     cell across Desktop / PWA / TUI surfaces,
///   * `EmptyBoardCard` shown when no placements exist,
///   * `Draggable<PinDragPayload>` + `DragTarget` cells over the grid
///     so pin reorder happens by drag, with row-major push commit
///     persisted via the FRB `move_pin` call.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/pegboard_units.dart';
import 'package:upeg/src/rust/api/capability.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/rust/api/tools/input_field.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/board_edit_mode.dart';
import 'package:upeg/src/state/capability_provider.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/last_outcome_provider.dart';
import 'package:upeg/src/state/pegboard_mutations_provider.dart';
import 'package:upeg/src/state/pin_provider.dart' show PinKey;
import 'package:upeg/src/state/tag_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_canvas/absolute_grid.dart';
import 'package:upeg/src/widgets/board_canvas/board_grid_metrics.dart';
import 'package:upeg/src/widgets/board_canvas/board_read_layout.dart';
import 'package:upeg/src/widgets/board_canvas/pegboard_dots.dart';
import 'package:upeg/src/widgets/board_canvas/pin_drag.dart';
import 'package:upeg/src/widgets/board_canvas/pin_with_label.dart';
import 'package:upeg/src/widgets/empty_board.dart';
import 'package:upeg/src/widgets/inline/generic_inline_pin_body.dart'
    show inlineHasSideBySideResult;
import 'package:upeg/src/widgets/pin.dart';

/// The canvas is assembled from `widgets/board_canvas/`; these are the
/// parts callers of `BoardCanvas` legitimately name (geometry constants
/// for layout assertions, the drag payload, the peg-hole painter).
export 'package:upeg/src/widgets/board_canvas/board_grid_metrics.dart'
    show BoardGridMetrics, boardCanvasPinCellHeight, scrollOffsetToReveal;
export 'package:upeg/src/widgets/board_canvas/pegboard_dots.dart'
    show BoardCanvasPegboardForTesting, PegboardDotsPainter;
export 'package:upeg/src/widgets/board_canvas/board_read_layout.dart'
    show boardCanvasMobileBreakpoint;
export 'package:upeg/src/widgets/board_canvas/pin_drag.dart';

/// Empty-state copy. Extracted as a constant so widget tests can assert
/// against it without coupling to the wording.
const String emptyBoardHint = 'no pins on this board yet';
const Key boardCanvasHorizontalScrollbarKey = Key(
  'board-canvas-horizontal-scrollbar',
);

const Key boardCanvasMobileListKey = Key('board-canvas-mobile-list');
const Key boardCanvasReadingGridKey = Key('board-canvas-reading-grid');

class BoardCanvas extends ConsumerWidget {
  const BoardCanvas({
    required this.boardKey,
    required this.onPinTap,
    this.onOpenPalette,
    this.onEditPinColor,
    this.onOpenModal,
    super.key,
  });

  final BoardKey boardKey;
  final PinTapCallback onPinTap;
  final PinTapCallback? onEditPinColor;

  /// Fired from a pin's "open" context-menu entry (right-click / long-press)
  /// to open the expanded modal — the mouse/touch mirror of keyboard `o`.
  final PinTapCallback? onOpenModal;

  /// Optional CTA invoked from the empty-board card. When `null` the
  /// empty-board card falls back to the lightweight [emptyBoardHint]
  /// text so tests that don't care about onboarding can omit it.
  final OpenPaletteCallback? onOpenPalette;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedTag = ref.watch(selectedTagProvider);
    final query = LayoutQuery(boardKey: boardKey, tag: selectedTag);
    final layout = ref.watch(layoutProvider(query));
    return layout.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => BoardNotice(
        icon: Icons.error_outline_rounded,
        title: t(ref, 'workspace.layout_failed'),
        action: t(ref, 'workspace.retry'),
        onPressed: () => ref.invalidate(layoutProvider(query)),
      ),
      data: (snapshot) => _BoardCanvasGrid(
        snapshot: snapshot,
        boardKey: boardKey,
        onPinTap: onPinTap,
        onEditPinColor: onEditPinColor,
        onOpenModal: onOpenModal,
        onOpenPalette: onOpenPalette,
        onMovePin:
            ({
              required boardKey,
              required pinId,
              required anchorX,
              required anchorY,
            }) {
              unawaited(
                ref
                    .read(pegboardMutationsProvider)
                    .move(
                      (boardKey, pinId),
                      anchorX: anchorX,
                      anchorY: anchorY,
                    ),
              );
            },
      ),
    );
  }
}

/// Pure render-from-snapshot, factored out so widget tests can drive it
/// directly with a fixture without poking the Rust dylib.
class _BoardCanvasGrid extends ConsumerStatefulWidget {
  const _BoardCanvasGrid({
    required this.snapshot,
    required this.onPinTap,
    this.onEditPinColor,
    this.onOpenModal,
    this.boardKey,
    this.onOpenPalette,
    this.onMovePin,
  });

  final LayoutSnapshotDto snapshot;
  final PinTapCallback onPinTap;
  final PinTapCallback? onEditPinColor;

  /// Forwarded to each [Pin] as the "open modal" context-menu handler.
  final PinTapCallback? onOpenModal;

  /// Forwarded to [EmptyBoard] so the suggestion list can derive
  /// per-board picks. Optional — `null` collapses to the simple
  /// "no pins on this board yet" text path.
  final BoardKey? boardKey;

  final OpenPaletteCallback? onOpenPalette;

  /// Optional move callback. When `null`, drag-targets still accept
  /// the gesture but commit nothing — tests use this to verify the
  /// drop path fires the right `(anchor_x, anchor_y)` without depending
  /// on the Rust dylib.
  final MovePinCallback? onMovePin;

  @override
  ConsumerState<_BoardCanvasGrid> createState() => _BoardCanvasGridState();
}

typedef _GridViewport = ({
  double width,
  double gridWidth,
  double cellWidth,
  List<BoardGridPin>? readingPins,
});

class _BoardCanvasGridState extends ConsumerState<_BoardCanvasGrid> {
  late final ScrollController _verticalScrollController;
  late final ScrollController _horizontalScrollController;
  final _mobileListKey = GlobalKey<_MobilePinListState>();
  _GridViewport? _gridViewport;
  bool _focusRevealScheduled = false;

  @override
  void initState() {
    super.initState();
    _verticalScrollController = ScrollController();
    _horizontalScrollController = ScrollController();
    // A focused pin may already exist when the grid mounts (palette
    // closed, board switched back) — restore its visibility too.
    _scheduleRevealFocusedPin();
  }

  @override
  void didUpdateWidget(covariant _BoardCanvasGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Board/tag switch delivers a new snapshot while the focused pin id
    // is restored out-of-band; re-reveal against the fresh layout.
    if (widget.snapshot != oldWidget.snapshot) _scheduleRevealFocusedPin();
  }

  @override
  void dispose() {
    _verticalScrollController.dispose();
    _horizontalScrollController.dispose();
    super.dispose();
  }

  /// Keyboard focus follow (arrows / hjkl / Tab): after the frame that
  /// applied the focus change, scroll both axes just enough that the
  /// focused pin's cell rect is fully inside the viewport. Fully visible
  /// pins cause no movement (no jump), clipped pins move minimally.
  void _scheduleRevealFocusedPin() {
    if (_focusRevealScheduled) return;
    _focusRevealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusRevealScheduled = false;
      if (!mounted) return;
      _revealFocusedPin();
    });
  }

  void _revealFocusedPin() {
    final focused = ref.read(focusedPinProvider);
    if (focused == null) return;
    // Mobile uses the list's vertical geometry instead of persisted x/y.
    final mobileList = _mobileListKey.currentState;
    if (mobileList != null) {
      mobileList.revealFocusedPin(focused);
      return;
    }
    final viewport = _gridViewport;
    if (viewport == null) return;
    final readingPins = viewport.readingPins;
    final BoardGridPin? pin;
    if (readingPins != null) {
      pin = readingPins
          .where((pin) => pin.placement.pinId == focused.value)
          .firstOrNull;
    } else {
      final placement = findPlacementByPinId(
        widget.snapshot.placements,
        focused,
      );
      pin = placement == null ? null : savedGridPin(placement);
    }
    if (pin == null) return;
    final inset = math.max(
      UpegSizing.pegboardPadding,
      (viewport.width - viewport.gridWidth) / 2,
    );
    final left =
        inset + BoardGridMetrics.pixelX(pin.x, width: viewport.cellWidth);
    final top = UpegSizing.pegboardPadding + BoardGridMetrics.pixelY(pin.y);
    _revealAxis(
      _horizontalScrollController,
      targetStart: left,
      targetEnd:
          left + BoardGridMetrics.pixelW(pin.w, width: viewport.cellWidth),
    );
    _revealAxis(
      _verticalScrollController,
      targetStart: top - PegMountMetrics.inset,
      targetEnd: top + BoardGridMetrics.pixelH(pin.h),
    );
  }

  void _revealAxis(
    ScrollController controller, {
    required double targetStart,
    required double targetEnd,
  }) {
    if (!controller.hasClients) return;
    final position = controller.position;
    final target = scrollOffsetToReveal(
      currentOffset: position.pixels,
      viewportExtent: position.viewportDimension,
      targetStart: targetStart,
      targetEnd: targetEnd,
    ).clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target == position.pixels) return;
    controller.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<PinId?>(focusedPinProvider, (_, next) {
      if (next != null) _scheduleRevealFocusedPin();
    });
    final tokens = context.upeg;
    final placements = widget.snapshot.placements;
    final effectiveBoardKey =
        widget.boardKey ?? BoardKey.parse(widget.snapshot.boardKey);
    final arranging = ref.watch(boardArrangingProvider(effectiveBoardKey));
    final showAddTile =
        widget.onOpenPalette != null &&
        ref.watch(selectedTagProvider) is TagAll &&
        !arranging;
    if (placements.isEmpty) {
      if (ref.watch(selectedTagProvider) is! TagAll) {
        return BoardCanvasPegboardForTesting(
          tokens: tokens,
          arranging: arranging,
          child: BoardNotice(
            icon: Icons.filter_alt_off_outlined,
            title: t(ref, 'workspace.empty_filter'),
            action: t(ref, 'workspace.show_all'),
            onPressed: () => ref.read(selectedTagProvider.notifier).clear(),
          ),
        );
      }
      if (widget.onOpenPalette != null) {
        return BoardCanvasPegboardForTesting(
          tokens: tokens,
          arranging: arranging,
          child: SizedBox.expand(
            child: EmptyBoard(
              onOpenPalette: widget.onOpenPalette!,
              boardKey: effectiveBoardKey,
              arranging: arranging,
            ),
          ),
        );
      }
      return BoardCanvasPegboardForTesting(
        tokens: tokens,
        arranging: arranging,
        child: Center(
          key: const Key('board-canvas-empty'),
          child: Text(
            t(ref, 'empty.pegboard.no_pins'),
            style: TextStyle(color: tokens.fg3),
          ),
        ),
      );
    }
    return ColoredBox(
      color: tokens.bg,
      child: SizedBox.expand(
        child: LayoutBuilder(
          builder: (context, viewport) {
            final width = viewport.maxWidth;
            if (width < boardCanvasMobileBreakpoint && !arranging) {
              _gridViewport = null;
              return _MobilePinList(
                key: _mobileListKey,
                placements: placements,
                boardKey: effectiveBoardKey,
                columns: widget.snapshot.boardCols,
                onPinTap: widget.onPinTap,
                onEditPinColor: widget.onEditPinColor,
                onOpenModal: widget.onOpenModal,
                scrollController: _verticalScrollController,
                onRevealFocusedPin: _scheduleRevealFocusedPin,
              );
            }

            final storedColumns = math.max(1, widget.snapshot.boardCols);
            final readingColumns = arranging
                ? null
                : boardReadingColumns(width);
            final readingLayout = readingColumns == null
                ? null
                : readingLayoutForBoard(widget.snapshot, readingColumns);
            final columns = readingLayout?.columns ?? storedColumns;
            final reading = readingLayout != null;
            final readingPins = readingLayout?.pins;
            final cellWidth = reading
                ? BoardGridMetrics.fillCellWidth(width, columns)
                : BoardGridMetrics.fitCellWidth(width, columns);
            final boardWidth = BoardGridMetrics.pixelW(
              columns,
              width: cellWidth,
            );
            final previous = _gridViewport;
            _gridViewport = (
              width: width,
              gridWidth: boardWidth,
              cellWidth: cellWidth,
              readingPins: readingPins,
            );
            if (previous?.width != width ||
                previous?.cellWidth != cellWidth ||
                (previous?.readingPins != null) != reading) {
              _scheduleRevealFocusedPin();
            }
            final rows = readingPins == null
                ? maxPlacementRow(placements) + dragExpansionBufferRows
                : readingPins.fold(
                    1,
                    (last, pin) => math.max(last, pin.y + pin.h),
                  );
            final overflows =
                boardWidth + 2 * UpegSizing.pegboardPadding > width;

            Widget verticalGrid(BoxConstraints bounds) => SingleChildScrollView(
              key: reading
                  ? boardCanvasReadingGridKey
                  : const Key('board-canvas-vertical-scroll'),
              controller: _verticalScrollController,
              child: PegboardGridDots(
                tokens: tokens,
                viewportSize: bounds.biggest,
                gridSize: Size(boardWidth, BoardGridMetrics.pixelH(rows)),
                cellWidth: cellWidth,
                paintDots: !reading,
                child: AbsoluteGrid(
                  placements: placements,
                  readingPins: readingPins,
                  columns: columns,
                  rows: rows,
                  cellWidth: cellWidth,
                  onOpenPalette: showAddTile && !reading && !overflows
                      ? widget.onOpenPalette
                      : null,
                  boardKey: effectiveBoardKey,
                  onPinTap: widget.onPinTap,
                  onEditPinColor: widget.onEditPinColor,
                  onOpenModal: widget.onOpenModal,
                  onMovePin: widget.onMovePin,
                  verticalScrollController: _verticalScrollController,
                  viewportHeight: bounds.maxHeight,
                ),
              ),
            );

            if (reading) return verticalGrid(viewport);
            return _HorizontalBoardScroll(
              controller: _horizontalScrollController,
              overflows: overflows,
              child: LayoutBuilder(
                builder: (context, canvasBounds) => SingleChildScrollView(
                  key: const Key('board-canvas-grid'),
                  scrollDirection: Axis.horizontal,
                  controller: _horizontalScrollController,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: canvasBounds.maxWidth,
                    ),
                    child: verticalGrid(canvasBounds),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Reserve a scrollbar lane only when the stored grid is wider
/// than the window. Keep the scrollbar off the fields and resize handles.
class _HorizontalBoardScroll extends StatelessWidget {
  const _HorizontalBoardScroll({
    required this.controller,
    required this.overflows,
    required this.child,
  });

  final ScrollController controller;
  final bool overflows;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const thickness = 10.0;
    const margin = 9.0;
    final inherited = ScrollbarTheme.of(context);
    final tokens = context.upeg;
    return ScrollbarTheme(
      data: inherited.copyWith(
        crossAxisMargin: margin,
        mainAxisMargin: 20,
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.dragged) ||
                  states.contains(WidgetState.hovered)
              ? tokens.accent
              : tokens.fg3,
        ),
        trackColor: WidgetStatePropertyAll(tokens.bg2),
        trackBorderColor: WidgetStatePropertyAll(tokens.line),
      ),
      child: Scrollbar(
        key: boardCanvasHorizontalScrollbarKey,
        controller: controller,
        thickness: thickness,
        thumbVisibility: true,
        trackVisibility: true,
        interactive: true,
        scrollbarOrientation: ScrollbarOrientation.bottom,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: overflows ? thickness + 2 * margin : 0,
          ),
          child: ScrollbarTheme(data: inherited, child: child),
        ),
      ),
    );
  }
}

final _shortInlineInputUnitsProvider = Provider.autoDispose
    .family<PegboardUnitsDto?, ToolId>((ref, toolId) {
      final tool = ref.watch(toolByIdProvider(toolId));
      if (tool == null ||
          tool.pinKind != PinKindDto.inline ||
          tool.invoker != InvokerDto.function ||
          tool.source is! SourceDto_UserInput ||
          tool.requiresApproval ||
          tool.inputFields.length != 1) {
        return null;
      }
      final fieldType = tool.inputFields.single.fieldType;
      if (fieldType is! InputFieldType_Text &&
          fieldType is! InputFieldType_Number &&
          fieldType is! InputFieldType_Integer) {
        return null;
      }
      if (ref.watch(isWasmRuntimeProvider) &&
          ref.watch(toolCapabilityFnProvider)(toolId.value)
              is DispatchCapabilityDto_Unsupported) {
        return null;
      }
      return tool.pegboardUnits;
    });

/// Mobile rendering of the board. Stored placement coordinates are kept on
/// each [PlacementDto] for persistence and desktop restoration, while the
/// presentation intentionally orders pins as a single vertical list. This
/// keeps every live body (forms, results, embeds, and semantics) in the same
/// [PinWithLabel] path with row heights sized for working in the list.
class _MobilePinList extends ConsumerStatefulWidget {
  const _MobilePinList({
    required this.placements,
    required this.boardKey,
    required this.columns,
    required this.onPinTap,
    required this.scrollController,
    required this.onRevealFocusedPin,
    this.onEditPinColor,
    this.onOpenModal,
    super.key,
  });

  final List<PlacementDto> placements;
  final BoardKey boardKey;
  final int columns;
  final PinTapCallback onPinTap;
  final PinTapCallback? onEditPinColor;
  final PinTapCallback? onOpenModal;
  final ScrollController scrollController;
  final VoidCallback onRevealFocusedPin;

  @override
  ConsumerState<_MobilePinList> createState() => _MobilePinListState();
}

class _MobilePinListState extends ConsumerState<_MobilePinList> {
  final GlobalKey _pinGridKey = GlobalKey();
  List<double> _rowOffsets = const [];
  static const double _padding = 16;
  static const double _gap = 19;

  @override
  void initState() {
    super.initState();
    widget.onRevealFocusedPin();
  }

  double _pinHeight(PlacementDto placement, double extraLineHeight) {
    final toolId = placement.toolId;
    final units = ref.watch(
      _shortInlineInputUnitsProvider(ToolId.parse(toolId)),
    );
    if (units == null) {
      return switch (toolId) {
        'memo.scratch' => 145 + 5 * extraLineHeight,
        'embed.transform_tools' => 161 + 6 * extraLineHeight,
        _ => BoardGridMetrics.pixelH(math.max(1, placement.h)),
      };
    }
    final pinKey = (widget.boardKey, PinId.parse(placement.pinId));
    // Watch cached rows without hydrating offscreen outcomes.
    final outcome = ref.watch(
      lastOutcomeProvider.select((outcomes) => outcomes[pinKey]),
    );
    if (extraLineHeight <= 3) {
      if (inlineHasSideBySideResult(toolId)) {
        final truncated = outcome is RestoredOutcome && outcome.truncated;
        final simple =
            outcome == null ||
            (outcome.result.ok && outcome.args != null && !truncated);
        return (simple ? 112 : 148) + 4 * extraLineHeight;
      }
      if (toolId == 'convert.json_format') return 295 + 6 * extraLineHeight;
    }
    // Results may need room for errors, a previous-input notice and the
    // saved badge. Keep the full footprint available at large text sizes.
    final resultHeight = BoardGridMetrics.pixelH(units.footprint.rows);
    return outcome != null
        ? resultHeight + 6 * extraLineHeight
        : 104 + 4 * extraLineHeight;
  }

  double _rowGap(int index) => index == widget.placements.length - 1 ? 0 : _gap;

  void _updateRowOffsets(TextScaler scaler) {
    final extraLineHeight = math.max(0.0, scaler.scale(14) - 14);
    final previousOffsets = _rowOffsets;
    _rowOffsets = [0];
    for (final (index, placement) in widget.placements.indexed) {
      _rowOffsets.add(
        _rowOffsets.last +
            _pinHeight(placement, extraLineHeight) +
            _rowGap(index),
      );
    }
    _keepFocusedPinVisible(previousOffsets);
  }

  void _keepFocusedPinVisible(List<double> previousOffsets) {
    if (previousOffsets.length != _rowOffsets.length ||
        !widget.scrollController.hasClients) {
      return;
    }
    final focused = ref.read(focusedPinProvider);
    if (focused == null) return;
    final index = widget.placements.indexWhere((p) => p.pinId == focused.value);
    if (index == -1 ||
        (previousOffsets[index] == _rowOffsets[index] &&
            previousOffsets[index + 1] == _rowOffsets[index + 1])) {
      return;
    }
    final position = widget.scrollController.position;
    const listTop = _padding;
    // A result may grow a row after focus was revealed. If the user has
    // already scrolled away from that pin, respect their current position.
    final previousStart = listTop + previousOffsets[index];
    final previousEnd = listTop + previousOffsets[index + 1] - _rowGap(index);
    if (previousStart >= position.pixels &&
        previousEnd <= position.pixels + position.viewportDimension) {
      widget.onRevealFocusedPin();
    }
  }

  void revealFocusedPin(PinId pinId) {
    if (!widget.scrollController.hasClients) return;
    final index = widget.placements.indexWhere((p) => p.pinId == pinId.value);
    if (index == -1) return;
    final position = widget.scrollController.position;
    final start = _padding + _rowOffsets[index];
    final height = _rowOffsets[index + 1] - _rowOffsets[index] - _rowGap(index);
    final end = start + height;
    // A tall row cannot fit. Keep its visible part stationary when it
    // receives focus (e.g. on pointer-down before the long-press menu).
    if (height >= position.viewportDimension &&
        start < position.pixels + position.viewportDimension &&
        end > position.pixels) {
      return;
    }
    final cushion = ((position.viewportDimension - height) / 2).clamp(
      0.0,
      _gap,
    );
    final target = scrollOffsetToReveal(
      currentOffset: position.pixels,
      viewportExtent: position.viewportDimension,
      targetStart: start - cushion,
      targetEnd: end + cushion,
    ).clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target != position.pixels) widget.scrollController.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    _updateRowOffsets(scaler);
    return CustomScrollView(
      key: boardCanvasMobileListKey,
      controller: widget.scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      semanticChildCount: widget.placements.length,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(_padding),
          sliver: SliverMainAxisGroup(slivers: _mobileSections()),
        ),
      ],
    );
  }

  // An embedded document can have unsaved edits that Flutter cannot read.
  // Give only those rows a stable slot when a resize moves them outside
  // the list cache. Ordinary runs of rows stay lazy.
  List<Widget> _mobileSections() {
    final embeds = <String>{
      for (final tool in ref.watch(toolsProvider).value ?? const <ToolDto>[])
        if (tool.pinKind == PinKindDto.embed ||
            tool.pinKind == PinKindDto.controlledEmbed)
          tool.id,
    };
    final slivers = <Widget>[];
    var start = 0;
    for (final (index, placement) in widget.placements.indexed) {
      if (!embeds.contains(placement.toolId)) continue;
      if (index > start) slivers.add(_lazyRows(start, index));
      final key = (widget.boardKey, PinId.parse(placement.pinId));
      final extent = _rowOffsets[index + 1] - _rowOffsets[index];
      slivers.add(
        SliverLayoutBuilder(
          key: ValueKey<PinId>(key.$2),
          builder: (context, constraints) {
            final inView =
                constraints.scrollOffset < extent &&
                constraints.remainingPaintExtent > 0;
            final retain =
                inView ||
                PinWithLabel.hasMountedEditor(widget.scrollController, key);
            return SliverToBoxAdapter(
              child: SizedBox(
                height: extent,
                child: retain
                    ? IndexedSemantics(index: index, child: _buildPin(index))
                    : null,
              ),
            );
          },
        ),
      );
      start = index + 1;
    }
    if (start < widget.placements.length) {
      slivers.add(_lazyRows(start, widget.placements.length));
    }
    return slivers;
  }

  Widget _lazyRows(int start, int end) => SliverVariedExtentList(
    itemExtentBuilder: (i, _) => start + i < end
        ? _rowOffsets[start + i + 1] - _rowOffsets[start + i]
        : null,
    delegate: _MobilePinRows(
      (context, index) => _buildPin(start + index),
      childCount: end - start,
      semanticIndexOffset: start,
      scrollExtent: _rowOffsets[end] - _rowOffsets[start],
    ),
  );

  Widget _buildPin(int index) {
    final placement = widget.placements[index];
    final itemKey = ValueKey<PinKey>((
      widget.boardKey,
      PinId.parse(placement.pinId),
    ));
    return Padding(
      key: itemKey,
      padding: EdgeInsets.only(bottom: _rowGap(index)),
      child: PinWithLabel(
        placement: placement,
        boardKey: widget.boardKey,
        columns: widget.columns,
        onTap: widget.onPinTap,
        onEditColor: widget.onEditPinColor,
        onOpenModal: widget.onOpenModal,
        gridKey: _pinGridKey,
        onDragFinished: () {},
        verticalScrollController: widget.scrollController,
        compact: true,
      ),
    );
  }
}

class _MobilePinRows extends SliverChildBuilderDelegate {
  const _MobilePinRows(
    super.builder, {
    required int super.childCount,
    required super.semanticIndexOffset,
    required this.scrollExtent,
  });

  final double scrollExtent;

  // Extrapolating from cached rows can cap jumps before a distant target
  // when the uncached pins are taller than the ones near the viewport.
  @override
  double estimateMaxScrollOffset(
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => scrollExtent;
}

/// Test-only constructor for the pure grid renderer. Accepts an optional
/// [onMovePin] injection so widget tests can assert drag-drop commits
/// without touching the Rust dylib.
@visibleForTesting
Widget debugBoardCanvasGrid({
  required LayoutSnapshotDto snapshot,
  required PinTapCallback onPinTap,
  BoardKey? boardKey,
  OpenPaletteCallback? onOpenPalette,
  MovePinCallback? onMovePin,
  PinTapCallback? onEditPinColor,
  PinTapCallback? onOpenModal,
}) {
  return _BoardCanvasGrid(
    snapshot: snapshot,
    boardKey: boardKey,
    onPinTap: onPinTap,
    onEditPinColor: onEditPinColor,
    onOpenModal: onOpenModal,
    onOpenPalette: onOpenPalette,
    onMovePin: onMovePin,
  );
}
