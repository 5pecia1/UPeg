/// Stack-based absolute grid: the layer that turns a layout snapshot
/// into positioned drop cells, pins, and preview overlays.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/running_tools_provider.dart';
import 'package:upeg/src/state/tools_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/state/move_mode_provider.dart';
import 'package:upeg/src/state/pin_provider.dart' show PinKey;
import 'package:upeg/src/state/push_preview_provider.dart';
import 'package:upeg/src/state/resize_mode_provider.dart';
import 'package:upeg/src/state/resize_preview_provider.dart';
import 'package:upeg/src/widgets/board_canvas/board_grid_metrics.dart';
import 'package:upeg/src/widgets/board_canvas/board_read_layout.dart';
import 'package:upeg/src/widgets/board_canvas/drop_targets.dart';
import 'package:upeg/src/widgets/board_canvas/pin_drag.dart';
import 'package:upeg/src/widgets/board_canvas/pin_with_label.dart';
import 'package:upeg/src/widgets/board_canvas/push_preview_overlay.dart';
import 'package:upeg/src/widgets/board_canvas/resize_affordance.dart';
import 'package:upeg/src/widgets/pin.dart' show PinTapCallback;

/// Upper bound for rendered rows/columns. This keeps accidental corrupted
/// board metadata from creating an unbounded grid.
const int _maxGridCellsPerAxis = 1 << 16;

/// Maximum number of rows beyond the highest placement that can be rendered
/// during an active drag. Caps the dynamic expansion to prevent unbounded
/// re-rendering if the user drags far past the bottom.
const int _maxRenderedDragRows = 64;

/// Stack-based pegboard grid keyed on `(placement.x, placement.y)`.
///
/// One `DragTarget<PinDragPayload>` wraps the grid so occupied and empty
/// cells both dispatch moves to Rust via [onMovePin].
class AbsoluteGrid extends ConsumerStatefulWidget {
  const AbsoluteGrid({
    required this.placements,
    this.readingPins,
    required this.columns,
    required this.rows,
    required this.cellWidth,
    this.onOpenPalette,
    required this.boardKey,
    required this.onPinTap,
    required this.onMovePin,
    this.onEditPinColor,
    this.onOpenModal,
    this.verticalScrollController,
    required this.viewportHeight,
    super.key,
  });

  final List<PlacementDto> placements;
  final List<BoardGridPin>? readingPins;
  final int columns;
  final int rows;
  final double cellWidth;
  final OpenPaletteCallback? onOpenPalette;
  final BoardKey boardKey;
  final PinTapCallback onPinTap;
  final PinTapCallback? onEditPinColor;
  final PinTapCallback? onOpenModal;
  final MovePinCallback? onMovePin;

  /// Scroll controller for the vertical scroll view that wraps this grid.
  /// When provided, drag operations near the viewport edges trigger
  /// autoscroll so newly-expanded drop targets become reachable.
  final ScrollController? verticalScrollController;
  final double viewportHeight;

  @override
  ConsumerState<AbsoluteGrid> createState() => AbsoluteGridState();
}

class AbsoluteGridState extends ConsumerState<AbsoluteGrid> {
  final GlobalKey _gridKey = GlobalKey();

  /// Imperative handle onto the drop-target highlight layer (see
  /// `DropHighlightLayer`). `PinWithLabel._onDragUpdate` updates it
  /// DIRECTLY through this key rather than lifting hover state up into
  /// `AbsoluteGridState` — an update here would otherwise trigger a
  /// full `AbsoluteGridState.build()` (every `DropCell` + pin)
  /// PLUS `_expandForHoveredRow`'s OWN rebuild on nearly every pointer
  /// move, which was empirically found to desync the row-expansion
  /// lookahead math (regression in `board_canvas_test.dart`'s
  /// drag-expansion cases). Isolating hover state to its own small
  /// widget keeps a hover-only update from touching anything else.
  final GlobalKey<DropHighlightLayerState> _highlightKey = GlobalKey();

  int _extraRenderedRows = 0;
  PinId? _draggedPin;
  int _firstVisibleRow = -1;

  @override
  void initState() {
    super.initState();
    widget.verticalScrollController?.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.verticalScrollController?.removeListener(_onScroll);
    super.dispose();
  }

  int _rowForOffset() {
    final controller = widget.verticalScrollController;
    if (controller == null || !controller.hasClients) return 0;
    return ((controller.positions.last.pixels - UpegSizing.pegboardPadding) /
            (BoardGridMetrics.cellHeight + BoardGridMetrics.gap))
        .floor()
        .clamp(0, _maxGridCellsPerAxis);
  }

  void _onScroll() {
    final next = _rowForOffset();
    if (next != _firstVisibleRow) setState(() => _firstVisibleRow = next);
  }

  void _expandForHoveredRow(int row) {
    final baseRows = widget.rows;
    final maxRows = maxPlacementRow(widget.placements) + _maxRenderedDragRows;
    final requestedRows = row + 1 + dragExpansionBufferRows;
    final nextRows = BoardGridMetrics.clampCount(
      requestedRows,
      min: baseRows,
      max: maxRows,
    );
    final nextExtraRenderedRows = nextRows - baseRows;
    if (nextExtraRenderedRows <= _extraRenderedRows) return;

    setState(() {
      _extraRenderedRows = nextExtraRenderedRows;
    });
  }

  void _onDrop(DragTargetDetails<PinDragPayload> details) {
    final (boardKey, pinId) = details.data.pinKey;
    if (widget.readingPins != null ||
        boardKey != widget.boardKey ||
        pinId != _draggedPin) {
      return;
    }
    final anchor = _highlightKey.currentState?.dropAnchor(details.data);
    if (anchor == null) return;
    widget.onMovePin?.call(
      boardKey: boardKey,
      pinId: pinId,
      anchorX: anchor.x,
      anchorY: anchor.y,
    );
  }

  void _resetDragExpansion() {
    if (!mounted) return;
    _highlightKey.currentState?.clearHover();
    if (_extraRenderedRows == 0 && _draggedPin == null) return;
    setState(() {
      _extraRenderedRows = 0;
      _draggedPin = null;
    });
  }

  @override
  void didUpdateWidget(covariant AbsoluteGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.verticalScrollController != oldWidget.verticalScrollController) {
      oldWidget.verticalScrollController?.removeListener(_onScroll);
      widget.verticalScrollController?.addListener(_onScroll);
    }
    if (widget.rows != oldWidget.rows ||
        widget.boardKey != oldWidget.boardKey ||
        widget.placements != oldWidget.placements) {
      _extraRenderedRows = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalRows = BoardGridMetrics.clampCount(
      widget.rows + _extraRenderedRows,
      min: 1,
      max: _maxGridCellsPerAxis,
    );
    final totalColumns = BoardGridMetrics.clampCount(
      widget.columns,
      min: 1,
      max: _maxGridCellsPerAxis,
    );
    final firstRow = (_rowForOffset() - 2).clamp(0, totalRows);
    final visibleRows =
        (widget.viewportHeight /
                (BoardGridMetrics.cellHeight + BoardGridMetrics.gap))
            .ceil() +
        5;
    final lastRow = (firstRow + visibleRows).clamp(0, totalRows);
    final focusedPin = ref.watch(focusedPinProvider);
    final running = ref.watch(runningToolsProvider);
    final tools = ref.watch(toolsProvider).value ?? const <ToolDto>[];
    final persistentToolIds = <String>{
      for (final tool in tools)
        if (tool.source is SourceDto_Timer ||
            tool.pinKind == PinKindDto.embed ||
            tool.pinKind == PinKindDto.controlledEmbed)
          tool.id,
    };
    final cellWidth = widget.cellWidth;
    final width = BoardGridMetrics.pixelW(totalColumns, width: cellWidth);
    final height = BoardGridMetrics.pixelH(totalRows) + PegMountMetrics.inset;
    // F16 — push preview overlay: while move-mode is Active, ask the
    // FRB layer what the layout WOULD look like if the user committed
    // at currentX/currentY, and paint a ghost label per displaced
    // placement. The overlay mounts inside the same Stack so it lines
    // up with the existing absolute grid; the wrapper key
    // `board-canvas-push-preview` is the documented contract for the
    // F16 widget test.
    final moveMode = ref.watch(moveModeProvider);
    // Capture the promoted variant in a single typed local so the
    // overlay branch below can read `activeMove.toolId` without a
    // bare `as MoveModeActive` cast. The relationship "preview is
    // non-empty ⇒ move is active" is now compile-time enforced via
    // `PushPreviewOverlay.activeMove: MoveModeActive`.
    final MoveModeActive? activeMove = moveMode is MoveModeActive
        ? moveMode
        : null;
    final MoveModeActive? activeMoveForBoard =
        activeMove?.boardKey == widget.boardKey ? activeMove : null;
    final List<PlacementDto> previewPlacements;
    if (activeMoveForBoard != null) {
      final load = ref.watch(pushPreviewLoaderProvider);
      previewPlacements = load(
        widget.boardKey,
        activeMoveForBoard.toolId,
        activeMoveForBoard.currentX,
        activeMoveForBoard.currentY,
      );
    } else {
      previewPlacements = const <PlacementDto>[];
    }
    // Pin-resize preview: while resize-mode is Active (keyboard `e` or
    // the SE-corner drag handle — both drive the SAME state machine so
    // this is the single preview path), ask the FRB layer what the
    // layout WOULD look like if the span were committed. Empty preview
    // == invalid span → hide the overlay (same contract as F16).
    final resizeMode = ref.watch(resizeModeProvider);
    final ResizeModeActive? activeResize = resizeMode is ResizeModeActive
        ? resizeMode
        : null;
    final ResizeModeActive? activeResizeForBoard =
        activeResize?.boardKey == widget.boardKey ? activeResize : null;
    final List<PlacementDto> resizePreviewPlacements;
    if (activeResizeForBoard != null) {
      final load = ref.watch(resizePreviewLoaderProvider);
      resizePreviewPlacements = load(
        widget.boardKey,
        activeResizeForBoard.toolId,
        activeResizeForBoard.currentCols,
        activeResizeForBoard.currentRows,
      );
    } else {
      resizePreviewPlacements = const <PlacementDto>[];
    }
    final PlacementDto? resizeAnchor = activeResizeForBoard == null
        ? null
        : findPlacementByPinId(widget.placements, activeResizeForBoard.toolId);
    final readingPins = widget.readingPins;
    final canArrange = readingPins == null;
    final gridPins = readingPins ?? widget.placements.map(savedGridPin);
    final addSlot = _draggedPin == null && widget.onOpenPalette != null
        ? _findAddToolSlot(totalColumns)
        : null;
    final grid = SizedBox(
      key: const Key('board-canvas-absolute-grid'),
      width: width,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Bottom layer: mouse-hover borders for empty cells.
          if (canArrange)
            for (int row = firstRow; row < lastRow; row++)
              for (int col = 0; col < totalColumns; col++)
                Positioned(
                  left:
                      BoardGridMetrics.pixelX(col, width: cellWidth) -
                      BoardGridMetrics.gap / 2,
                  top: BoardGridMetrics.gridY(row) - BoardGridMetrics.gap / 2,
                  width: cellWidth + BoardGridMetrics.gap,
                  height: BoardGridMetrics.cellHeight + BoardGridMetrics.gap,
                  child: DropCell(showHover: _draggedPin == null),
                ),
          if (addSlot != null &&
              addSlot.y >= firstRow &&
              addSlot.y < lastRow &&
              activeMoveForBoard == null &&
              activeResizeForBoard == null)
            Positioned(
              left: BoardGridMetrics.pixelX(addSlot.x, width: cellWidth),
              top: BoardGridMetrics.gridY(addSlot.y),
              width: BoardGridMetrics.pixelW(2, width: cellWidth),
              height: BoardGridMetrics.cellHeight,
              child: Center(
                child: TextButton.icon(
                  key: const Key('board-canvas-add-tool'),
                  onPressed: widget.onOpenPalette,
                  icon: Icon(
                    Icons.add_circle,
                    size: 22,
                    color: context.upeg.accent,
                  ),
                  label: Text(t(ref, 'board.canvas.add_tool')),
                  style: TextButton.styleFrom(
                    foregroundColor: context.upeg.accent,
                  ),
                ),
              ),
            ),
          // Top layer: each placement positioned by `(x, y)` and sized
          // by `(w, h)` so multi-unit pins span correctly.
          for (final (:placement, :x, :y, :w, :h) in gridPins)
            if ((y < lastRow && y + h > firstRow) ||
                placement.pinId == focusedPin?.value ||
                placement.pinId == _draggedPin?.value ||
                running.contains((
                  widget.boardKey,
                  PinId.parse(placement.pinId),
                )) ||
                persistentToolIds.contains(placement.toolId))
              Positioned(
                key: ValueKey<PinKey>((
                  widget.boardKey,
                  PinId.parse(placement.pinId),
                )),
                left: BoardGridMetrics.pixelX(x, width: cellWidth),
                top: BoardGridMetrics.pixelY(y),
                width: BoardGridMetrics.pixelW(w, width: cellWidth),
                height: BoardGridMetrics.pixelH(h) + PegMountMetrics.inset,
                child: PinWithLabel(
                  placement: placement,
                  enableArrangement: canArrange,
                  dragging: placement.pinId == _draggedPin?.value,
                  boardKey: widget.boardKey,
                  columns: widget.columns,
                  cellWidth: cellWidth,
                  onTap: widget.onPinTap,
                  onEditColor: widget.onEditPinColor,
                  onOpenModal: widget.onOpenModal,
                  gridKey: _gridKey,
                  onDragStarted: () => setState(
                    () => _draggedPin = PinId.parse(placement.pinId),
                  ),
                  onDragFinished: _resetDragExpansion,
                  onDragRowUpdate: _expandForHoveredRow,
                  highlightKey: _highlightKey,
                  verticalScrollController: widget.verticalScrollController,
                ),
              ),
          // The preview stays visible above cards and leaves their
          // pointer handlers reachable.
          if (canArrange)
            DropHighlightLayer(
              key: _highlightKey,
              boardKey: widget.boardKey,
              placements: widget.placements,
              cellWidth: cellWidth,
            ),
          // F16 — preview overlay layer. Only mounts when move-mode is
          // Active AND the FRB returned a non-empty projection. The
          // typed `activeMove` parameter makes the precondition
          // unforgeable at compile time.
          if (activeMoveForBoard != null && previewPlacements.isNotEmpty)
            Positioned.fill(
              key: const Key('board-canvas-push-preview'),
              child: PushPreviewOverlay(
                previewPlacements: previewPlacements,
                currentPlacements: widget.placements,
                activeToolId: activeMoveForBoard.toolId,
                cellWidth: cellWidth,
              ),
            ),
          // Pin-resize preview overlay: the target span rect at the
          // pin's current anchor (accent, or warn when committing
          // would push a neighbour), plus the same displaced-pin
          // labels move-mode paints. Only mounts when the FRB
          // projection is non-empty (empty == invalid span).
          if (activeResizeForBoard != null &&
              resizeAnchor != null &&
              resizePreviewPlacements.isNotEmpty) ...[
            ResizeSpanHighlight(
              anchor: resizeAnchor,
              cellWidth: cellWidth,
              activeResize: activeResizeForBoard,
              previewPlacements: resizePreviewPlacements,
              currentPlacements: widget.placements,
            ),
            Positioned.fill(
              key: const Key('board-canvas-resize-preview'),
              child: PushPreviewOverlay(
                previewPlacements: resizePreviewPlacements,
                currentPlacements: widget.placements,
                activeToolId: activeResizeForBoard.toolId,
                cellWidth: cellWidth,
              ),
            ),
          ],
        ],
      ),
    );
    return KeyedSubtree(
      key: _gridKey,
      child: DragTarget<PinDragPayload>(
        onWillAcceptWithDetails: (details) =>
            canArrange && details.data.pinKey.$1 == widget.boardKey,
        onAcceptWithDetails: _onDrop,
        builder: (_, _, _) => grid,
      ),
    );
  }

  ({int x, int y})? _findAddToolSlot(int columns) {
    final lastOccupiedRow = maxPlacementRow(widget.placements);
    for (var y = 0; y <= lastOccupiedRow; y++) {
      final occupied = widget.placements.where(
        (pin) => pin.y <= y && pin.y + pin.h > y,
      );
      for (var x = 0; x < columns - 1; x++) {
        if (!occupied.any((pin) => pin.x < x + 2 && pin.x + pin.w > x)) {
          return (x: x, y: y);
        }
      }
    }
    return null;
  }
}
