/// Board / tag selection commands driven by the keyboard.
///
/// Free functions over a [WidgetRef] rather than methods on the page
/// state: none of them touch the widget tree, so keeping them out of
/// `BoardPage` leaves the page with only the parts that genuinely need
/// a `BuildContext`.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/pages/board_page/directional_focus.dart';
import 'package:upeg/src/rust/api/keyboard.dart' show DirectionDto;
import 'package:upeg/src/rust/api/pegboard.dart'
    show BoardDto, LayoutSnapshotDto, PlacementDto;
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/pegboard_mutations_provider.dart';
import 'package:upeg/src/state/tag_provider.dart';
import 'package:upeg/src/widgets/board_canvas/board_read_layout.dart';

/// Highest board slot addressable by the number-row shortcuts (`1`..`9`).
const int maxBoardSlot = 9;

/// Cycle board selection forward / backward. Wraps around at the
/// list ends so the user can press `[` / `]` repeatedly without
/// landing on an invalid index.
void cycleBoard(WidgetRef ref, {required bool forward}) {
  final boards = ref.read(boardsProvider).value;
  if (boards == null || boards.isEmpty) return;
  final current = ref.read(currentBoardKeyProvider);
  final idx = current == null
      ? 0
      : boards
            .indexWhere((b) => b.key == current.value)
            .clamp(0, boards.length - 1);
  final delta = forward ? 1 : -1;
  final next = boards[(idx + delta + boards.length) % boards.length];
  ref.read(currentBoardKeyProvider.notifier).select(BoardKey.parse(next.key));
}

void clearBoardFilter(WidgetRef ref) {
  final boards = ref.read(boardsProvider).value;
  if (boards == null || boards.isEmpty) return;
  ref
      .read(currentBoardKeyProvider.notifier)
      .select(BoardKey.parse(boards.first.key));
}

void cycleTag(WidgetRef ref) {
  final boardKey = ref.read(currentBoardKeyProvider);
  final tags = ref.read(tagOptionsForBoardProvider(boardKey));
  if (tags.isEmpty) return;
  final current = ref.read(selectedTagProvider);
  final idx = tags.indexOf(current).clamp(0, tags.length - 1);
  final next = tags[(idx + 1) % tags.length];
  ref.read(selectedTagProvider.notifier).setSelection(next);
}

void switchBoardSlot(WidgetRef ref, int slot) {
  if (slot < 1 || slot > maxBoardSlot) return;
  final boards = ref.read(boardsProvider).value;
  if (boards == null) return;
  final idx = slot - 1;
  if (idx >= boards.length) return;
  ref
      .read(currentBoardKeyProvider.notifier)
      .select(BoardKey.parse(boards[idx].key));
}

BoardDto? currentBoard(WidgetRef ref) {
  final current = ref.read(currentBoardKeyProvider);
  if (current == null) return null;
  final boards = ref.read(boardsProvider).value;
  if (boards == null) return null;
  for (final board in boards) {
    if (board.key == current.value) return board;
  }
  return null;
}

Future<void> toggleFocusedPin(WidgetRef ref) async {
  final boardKey = ref.read(currentBoardKeyProvider);
  final pinId = ref.read(focusedPinProvider);
  if (boardKey == null || pinId == null) return;
  await ref.read(pegboardMutationsProvider).remove((boardKey, pinId));
}

LayoutQuery? _visibleLayoutQuery(WidgetRef ref) {
  final boardKey = ref.read(currentBoardKeyProvider);
  if (boardKey == null) return null;
  return LayoutQuery(boardKey: boardKey, tag: ref.read(selectedTagProvider));
}

List<PlacementDto> _rowMajorPlacements(LayoutSnapshotDto snapshot) =>
    [...snapshot.placements]..sort((a, b) {
      final row = a.y.compareTo(b.y);
      if (row != 0) return row;
      return a.x.compareTo(b.x);
    });

List<PlacementDto> visiblePlacementsForKeyboard(WidgetRef ref) {
  final query = _visibleLayoutQuery(ref);
  if (query == null) return const <PlacementDto>[];
  return _rowMajorPlacements(ref.read(layoutLoaderProvider)(query));
}

void moveKeyboardFocusLinear(WidgetRef ref, {required bool forward}) {
  _moveKeyboardFocusLinear(
    ref,
    visiblePlacementsForKeyboard(ref),
    forward: forward,
  );
}

void _moveKeyboardFocusLinear(
  WidgetRef ref,
  Iterable<PlacementDto> placements, {
  required bool forward,
}) {
  final ids = [
    for (final placement in placements) PinId.parse(placement.pinId),
  ];
  if (ids.isEmpty) return;
  final current = ref.read(focusedPinProvider);
  var idx = current == null ? -1 : ids.indexOf(current);
  if (idx < 0) {
    idx = forward ? ids.length - 1 : 0;
  }
  final nextIdx = forward
      ? (idx + 1) % ids.length
      : idx == 0
      ? ids.length - 1
      : idx - 1;
  ref.read(focusedPinProvider.notifier).focus(ids[nextIdx]);
}

void moveKeyboardFocus(
  WidgetRef ref,
  DirectionDto direction, {
  double? viewportWidth,
}) {
  final query = _visibleLayoutQuery(ref);
  if (query == null) return;
  final readingColumns = viewportWidth == null
      ? null
      : boardReadingColumns(viewportWidth);
  final Iterable<BoardGridPin> pins;
  if (readingColumns == null) {
    pins = _rowMajorPlacements(
      ref.read(layoutLoaderProvider)(query),
    ).map(savedGridPin);
  } else {
    // Navigate the same filtered snapshot the reading grid rendered.
    final snapshot = ref
        .read(layoutProvider(query))
        .whenOrNull(data: (snapshot) => snapshot);
    if (snapshot == null) return;
    pins = readingLayoutForBoard(snapshot, readingColumns).pins;
  }
  final currentId = ref.read(focusedPinProvider)?.value;
  final current = pins
      .where((pin) => pin.placement.pinId == currentId)
      .firstOrNull;
  if (current == null) {
    _moveKeyboardFocusLinear(
      ref,
      pins.map((pin) => pin.placement),
      forward:
          direction == DirectionDto.right || direction == DirectionDto.down,
    );
    return;
  }
  final next = spatialPlacementCandidate(pins, current, direction);
  if (next != null) {
    ref
        .read(focusedPinProvider.notifier)
        .focus(PinId.parse(next.placement.pinId));
  }
}
