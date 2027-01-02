import 'dart:math' as math;

import 'package:upeg/src/rust/api/pegboard.dart';

typedef BoardGridPin = ({PlacementDto placement, int x, int y, int w, int h});

BoardGridPin savedGridPin(PlacementDto placement) => (
  placement: placement,
  x: placement.x,
  y: placement.y,
  w: placement.w,
  h: placement.h,
);

/// Below this width the reading layout becomes a single vertical list.
const double boardCanvasMobileBreakpoint = 600;

int? boardReadingColumns(double viewportWidth) {
  if (viewportWidth < boardCanvasMobileBreakpoint || viewportWidth >= 1173) {
    return null;
  }
  return viewportWidth < 786 ? 2 : 4;
}

typedef BoardReadLayout = ({int columns, List<BoardGridPin> pins});

BoardReadLayout readingLayoutForBoard(
  LayoutSnapshotDto snapshot,
  int maxColumns,
) {
  final columns = math.min(math.max(1, snapshot.boardCols), maxColumns);
  return (
    columns: columns,
    pins: projectBoardReadLayout(snapshot.placements, columns: columns),
  );
}

/// Pack the saved row order without backfilling earlier rows. Each result
/// retains its original placement so actions still receive the saved cells.
List<BoardGridPin> projectBoardReadLayout(
  List<PlacementDto> placements, {
  required int columns,
}) {
  assert(columns > 0);
  final ordered = [...placements]
    ..sort((a, b) {
      final row = a.y.compareTo(b.y);
      if (row != 0) return row;
      final column = a.x.compareTo(b.x);
      return column == 0 ? a.pinId.compareTo(b.pinId) : column;
    });
  final occupiedUntil = List.filled(columns, 0);
  final result = <BoardGridPin>[];
  var row = 0;
  var cursor = 0;

  for (final placement in ordered) {
    final w = placement.w.clamp(1, columns);
    final h = math.max(1, placement.h);
    var x = 0;
    int? y;
    for (var col = 0; col <= columns - w; col++) {
      // A candidate left of the cursor starts on the next row. Find the
      // earliest row whose required columns are free, even for tall pins.
      var candidate = col < cursor ? row + 1 : row;
      for (var offset = 0; offset < w; offset++) {
        candidate = math.max(candidate, occupiedUntil[col + offset]);
      }
      if (y == null || candidate < y) {
        x = col;
        y = candidate;
      }
    }
    row = y!;
    cursor = x + w;
    occupiedUntil.fillRange(x, cursor, row + h);
    result.add((placement: placement, x: x, y: row, w: w, h: h));
  }
  return result;
}
