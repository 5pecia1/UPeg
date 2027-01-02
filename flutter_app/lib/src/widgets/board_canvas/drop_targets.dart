/// The board canvas's empty-cell hover borders and drop preview.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/state/push_preview_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_canvas/board_grid_metrics.dart';
import 'package:upeg/src/widgets/board_canvas/pin_drag.dart';

/// Fallback span (in cells) for the drop-target hover highlight when the
/// dragged tool isn't found among the current placements (shouldn't
/// happen in practice — the payload always originates from a rendered
/// pin — but the spec calls for an explicit 1×1 fallback rather than a
/// crash).
const int _dropHighlightFallbackSpan = 1;

/// Fill alpha for the drop-target hover highlight (accent/warn tint).
const double dropHighlightFillAlpha = 0.18;

/// Border width for the drop-target hover highlight.
const double dropHighlightBorderWidth = 2.0;

/// (w, h) span, in cells, that the drop-target hover highlight should
/// cover — the dragged pin's real footprint, or [_dropHighlightFallbackSpan]
/// if the dragged tool can't be found among the current placements.
({int w, int h}) _dropHighlightSpan(PlacementDto? draggedPlacement) => (
  w: draggedPlacement?.w ?? _dropHighlightFallbackSpan,
  h: draggedPlacement?.h ?? _dropHighlightFallbackSpan,
);

/// Drop-target verdict for the hover highlight: [reject] when the FRB
/// preview came back empty (anchor out of range / unknown tool — see
/// `pushPreviewLoaderProvider` doc), [push] when committing here would
/// displace some OTHER placement's (x, y), [accept] otherwise.
enum DropVerdict { accept, push, reject }

DropVerdict dropVerdict(
  List<PlacementDto> preview,
  PinId draggedToolId,
  List<PlacementDto> current,
) {
  if (preview.isEmpty) return DropVerdict.reject;
  final currentByPinId = {for (final p in current) p.pinId: p};
  for (final previewPlacement in preview) {
    if (previewPlacement.pinId == draggedToolId.value) continue;
    final original = currentByPinId[previewPlacement.pinId];
    if (original == null ||
        original.x != previewPlacement.x ||
        original.y != previewPlacement.y) {
      return DropVerdict.push;
    }
  }
  return DropVerdict.accept;
}

/// Drop-target hover highlight layer. Owns its OWN small piece of state
/// (the hovered cell + memoized push-preview projection) instead of
/// living on `AbsoluteGridState`, and is updated IMPERATIVELY via
/// [AbsoluteGridState._highlightKey] from `PinWithLabel._onDragUpdate`
/// rather than through a prop passed down and lifted back up. This
/// isolation is load-bearing, not a style choice: an update here only
/// rebuilds this one small widget, instead of `AbsoluteGridState`'s
/// entire `Stack` (every `DropCell` + pin) on nearly every pointer
/// move — which was empirically found to desync the row-expansion
/// lookahead math driven by the SAME `_onDragUpdate` dispatch
/// (regression across three `board_canvas_test.dart` drag-expansion
/// cases before this was split out).
class DropHighlightLayer extends ConsumerStatefulWidget {
  const DropHighlightLayer({
    required this.boardKey,
    required this.placements,
    required this.cellWidth,
    super.key,
  });

  final BoardKey boardKey;
  final List<PlacementDto> placements;
  final double cellWidth;

  @override
  ConsumerState<DropHighlightLayer> createState() => DropHighlightLayerState();
}

class DropHighlightLayerState extends ConsumerState<DropHighlightLayer> {
  ({int col, int row, PinDragPayload data, List<PlacementDto> preview})? _hover;

  /// The input anchor used by the preview and the Rust move operation.
  /// The rendered mount can differ when Rust clamps the pin's footprint.
  ({int x, int y})? dropAnchor(PinDragPayload data) {
    final hover = _hover;
    if (hover == null ||
        hover.data.pinKey != data.pinKey ||
        hover.preview.isEmpty) {
      return null;
    }
    final dragged = findPlacementByPinId(widget.placements, data.pinKey.$2);
    if (dragged == null || (dragged.x == hover.col && dragged.y == hover.row)) {
      return null;
    }
    return (x: hover.col, y: hover.row);
  }

  /// Called by `PinWithLabel._onDragUpdate` with the cell currently
  /// under the drag pointer. Memoized: recomputes the push-preview
  /// projection only when the (col, row, tool) anchor actually changes,
  /// per the drag-race note in feedback_dragend_race.md — [data] is a
  /// snapshot built at the call site, never a re-read of ambient drag
  /// state.
  void updateHover(int col, int row, PinDragPayload data) {
    final hover = _hover;
    if (hover != null &&
        hover.col == col &&
        hover.row == row &&
        hover.data.pinKey == data.pinKey) {
      return;
    }
    final load = ref.read(pushPreviewLoaderProvider);
    final preview = load(widget.boardKey, data.pinKey.$2, col, row);
    setState(() => _hover = (col: col, row: row, data: data, preview: preview));
  }

  /// Called when the pointer moves outside the addressable grid during
  /// drag, or the drag ends/cancels — there's no cell to highlight.
  void clearHover() {
    if (_hover != null) setState(() => _hover = null);
  }

  @override
  void didUpdateWidget(covariant DropHighlightLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A fresh placements/board snapshot invalidates any memoized
    // preview computed against the old layout.
    if (widget.boardKey != oldWidget.boardKey ||
        widget.placements != oldWidget.placements) {
      _hover = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final hover = _hover;
    if (hover == null) return const SizedBox.shrink();
    final pinId = hover.data.pinKey.$2;
    final tokens = context.upeg;
    final draggedPlacement = findPlacementByPinId(widget.placements, pinId);
    final projected = findPlacementByPinId(hover.preview, pinId);
    final span = _dropHighlightSpan(projected ?? draggedPlacement);
    final verdict = dropVerdict(hover.preview, pinId, widget.placements);
    final color = verdict == DropVerdict.accept ? tokens.accent : tokens.warn;
    final width = widget.cellWidth;
    return Positioned(
      left: BoardGridMetrics.pixelX(projected?.x ?? hover.col, width: width),
      top: BoardGridMetrics.gridY(projected?.y ?? hover.row),
      width: BoardGridMetrics.pixelW(span.w, width: width),
      height: BoardGridMetrics.pixelH(span.h),
      child: IgnorePointer(
        key: const Key('board-canvas-drop-highlight'),
        child: MountProjection(verdict: verdict, color: color),
      ),
    );
  }
}

/// A footprint and a mount marker centered on the same hole as the pin.
/// The icon distinguishes clear, displaced and invalid destinations.
class MountProjection extends StatelessWidget {
  const MountProjection({
    required this.verdict,
    required this.color,
    super.key,
  });

  final DropVerdict verdict;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final anchor = PegMountMetrics.anchor(constraints.biggest);
        final icon = switch (verdict) {
          DropVerdict.accept => Icons.check,
          DropVerdict.push => Icons.swap_horiz,
          DropVerdict.reject => Icons.close,
        };
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color.withValues(alpha: dropHighlightFillAlpha),
                  border: Border.all(
                    color: color,
                    width: dropHighlightBorderWidth,
                  ),
                  borderRadius: BorderRadius.circular(UpegSizing.radius2),
                ),
              ),
            ),
            Positioned(
              left: anchor.dx - 9,
              top: anchor.dy - 9,
              child: Container(
                key: const Key('board-canvas-mount-target'),
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: context.upeg.bg,
                  shape: BoxShape.circle,
                  border: Border.all(color: color, width: 2),
                ),
                child: Icon(icon, size: 12, color: color),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Border width for the empty-cell mouse-hover affordance.
const double _cellHoverBorderWidth = 1.0;

/// A hover border for an empty cell, beneath the pin layer.
class DropCell extends StatefulWidget {
  const DropCell({required this.showHover, super.key});

  final bool showHover;

  @override
  State<DropCell> createState() => _DropCellState();
}

class _DropCellState extends State<DropCell> {
  bool _mouseHover = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    return MouseRegion(
      onEnter: (_) => setState(() => _mouseHover = true),
      onExit: (_) => setState(() => _mouseHover = false),
      child: _mouseHover && widget.showHover
          ? Padding(
              padding: const EdgeInsets.all(BoardGridMetrics.gap / 2),
              child: DecoratedBox(
                key: const Key('board-canvas-cell-hover'),
                decoration: BoxDecoration(
                  color: tokens.accent.withValues(alpha: 0.04),
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.55),
                    width: _cellHoverBorderWidth,
                  ),
                  borderRadius: BorderRadius.circular(UpegSizing.radius2),
                ),
              ),
            )
          : const SizedBox.expand(),
    );
  }
}
