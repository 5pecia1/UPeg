/// The perforated work surface behind the mounted tools.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/state/tweaks_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_canvas/board_grid_metrics.dart';
import 'package:upeg/src/widgets/board_canvas/board_read_layout.dart';

@visibleForTesting
class BoardCanvasPegboardForTesting extends StatelessWidget {
  const BoardCanvasPegboardForTesting({
    required this.tokens,
    required this.child,
    this.paintDots = true,
    this.arranging = false,
    super.key,
  });

  final UpegTokens tokens;
  final Widget child;
  final bool paintDots;
  final bool arranging;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const columns = 6;
      final cellWidth = BoardGridMetrics.fitCellWidth(
        constraints.maxWidth,
        columns,
      );
      final gridWidth = BoardGridMetrics.pixelW(columns, width: cellWidth);
      return PegboardSheet(
        paintDots:
            paintDots &&
            constraints.maxWidth >= boardCanvasMobileBreakpoint &&
            (arranging || boardReadingColumns(constraints.maxWidth) == null),
        gridOriginX: math.max(
          UpegSizing.pegboardPadding,
          (constraints.maxWidth - gridWidth) / 2,
        ),
        slotSize: Size(
          cellWidth + BoardGridMetrics.gap,
          PegboardDotsPainter.slotPitchY,
        ),
        child: child,
      );
    },
  );
}

/// The empty board and the pinned launcher have no scrolling cell layer.
class PegboardSheet extends ConsumerWidget {
  const PegboardSheet({
    required this.child,
    this.scrollController,
    this.slotSize,
    this.gridOriginX = UpegSizing.pegboardPadding,
    this.gridOriginY = UpegSizing.pegboardPadding,
    this.paintDots = true,
    super.key,
  });

  final Widget child;
  final ScrollController? scrollController;
  final Size? slotSize;
  final bool paintDots;
  final double gridOriginX;
  final double gridOriginY;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    return ColoredBox(
      color: tokens.bg,
      child: paintDots
          ? CustomPaint(
              painter: PegboardDotsPainter(
                hole: tokens.hole,
                shadow: tokens.holeDeep,
                showHoles: ref.watch(showHolesProvider),
                scrollController: scrollController,
                slotSize: slotSize,
                gridOriginX: gridOriginX,
                gridOriginY: gridOriginY,
              ),
              child: child,
            )
          : child,
    );
  }
}

/// Paints a viewport-sized board inside the scroll content, so the holes
/// follow the cells while covering space around a small grid. The pin grid
/// stays top-centred inside its original padding; the painter receives that
/// grid origin to keep each hole on a cell-gap intersection.
class PegboardGridDots extends ConsumerWidget {
  const PegboardGridDots({
    required this.tokens,
    required this.viewportSize,
    required this.gridSize,
    required this.cellWidth,
    required this.paintDots,
    required this.child,
    super.key,
  });

  final UpegTokens tokens;
  final Size viewportSize;
  final Size gridSize;
  final double cellWidth;
  final bool paintDots;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showHoles = paintDots && ref.watch(showHolesProvider);
    const padding = UpegSizing.pegboardPadding;
    final paintSize = Size(
      gridSize.width + 2 * padding > viewportSize.width
          ? gridSize.width + 2 * padding
          : viewportSize.width,
      gridSize.height + 2 * padding > viewportSize.height
          ? gridSize.height + 2 * padding
          : viewportSize.height,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: paintSize.width,
        minHeight: paintSize.height,
      ),
      child: CustomPaint(
        key: const Key('board-canvas-grid-dots'),
        painter: paintDots
            ? PegboardDotsPainter(
                hole: tokens.hole,
                shadow: tokens.holeDeep,
                slotSize: Size(
                  cellWidth + BoardGridMetrics.gap,
                  PegboardDotsPainter.slotPitchY,
                ),
                showHoles: showHoles,
                gridOriginX: (paintSize.width - gridSize.width) / 2,
                gridOriginY: padding,
              )
            : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            padding,
            padding - PegMountMetrics.inset,
            padding,
            padding,
          ),
          child: Align(alignment: Alignment.topCenter, child: child),
        ),
      ),
    );
  }
}

/// Divide each stored placement slot into two intervals per axis.
class PegboardDotsPainter extends CustomPainter {
  PegboardDotsPainter({
    required this.hole,
    required this.showHoles,
    this.shadow,
    this.gridOriginX = 0,
    this.gridOriginY = 0,
    this.scrollController,
    this.slotSize,
  }) : super(repaint: scrollController);

  final Color hole;
  final Color? shadow;
  final bool showHoles;
  final double gridOriginX;
  final double gridOriginY;
  final ScrollController? scrollController;

  /// Actual slot size on responsive boards and in the launcher.
  final Size? slotSize;

  static const double slotPitchX =
      BoardGridMetrics.cellWidth + BoardGridMetrics.gap;
  static const double slotPitchY =
      BoardGridMetrics.cellHeight + BoardGridMetrics.gap;
  static const double pitchX = slotPitchX / 2;
  static const double pitchY = slotPitchY / 2;
  static const double holeRadius = 2.5;
  static double holeX(int slot) => slot * slotPitchX - BoardGridMetrics.gap / 2;
  static double holeY(int slot) =>
      slot * slotPitchY + PegMountMetrics.top + PegMountMetrics.dotY;

  @override
  void paint(Canvas canvas, Size size) {
    if (!showHoles || size.isEmpty) return;
    final clip = canvas.getLocalClipBounds().intersect(Offset.zero & size);
    if (clip.isEmpty) return;
    final scroll = scrollController;
    final dx = gridOriginX + holeX(0);
    final dy =
        gridOriginY +
        holeY(0) -
        (scroll != null && scroll.hasClients
            ? scroll.positions.last.pixels
            : 0.0);
    final slot = slotSize;
    final stepX = slot == null ? pitchX : slot.width / 2;
    final stepY = slot == null ? pitchY : slot.height / 2;
    final firstCol = ((clip.left - dx - 4) / stepX).ceil();
    final lastCol = ((clip.right - dx + 4) / stepX).floor();
    final firstRow = ((clip.top - dy - 4) / stepY).ceil();
    final lastRow = ((clip.bottom - dy + 4) / stepY).floor();
    if (lastCol < firstCol || lastRow < firstRow) return;

    // Batch by visible rows so tall boards allocate only what they paint.
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final paint = Paint()..strokeCap = StrokeCap.round;
    final columns = lastCol - firstCol + 1;
    const rowsPerBatch = 64;
    for (var start = firstRow; start <= lastRow; start += rowsPerBatch) {
      final end = math.min(start + rowsPerBatch - 1, lastRow);
      final points = Float32List(columns * (end - start + 1) * 2);
      int index = 0;
      for (var row = start; row <= end; row++) {
        for (var col = firstCol; col <= lastCol; col++) {
          points[index++] = dx + col * stepX;
          points[index++] = dy + row * stepY;
        }
      }
      void layer(double offset, double radius, Color ink) {
        canvas.save();
        canvas.translate(0, offset);
        canvas.drawRawPoints(
          ui.PointMode.points,
          points,
          paint
            ..color = ink
            ..strokeWidth = radius * 2,
        );
        canvas.restore();
      }

      layer(0, holeRadius, shadow ?? Color.lerp(hole, Colors.black, .15)!);
      layer(.45, holeRadius - .45, hole);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PegboardDotsPainter old) =>
      old.hole != hole ||
      old.slotSize != slotSize ||
      old.shadow != shadow ||
      old.showHoles != showHoles ||
      old.scrollController != scrollController ||
      old.gridOriginX != gridOriginX ||
      old.gridOriginY != gridOriginY;
}
