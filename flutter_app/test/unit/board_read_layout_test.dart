import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/widgets/board_canvas/board_read_layout.dart';

PlacementDto _pin(
  String id, {
  required int x,
  required int y,
  int w = 1,
  int h = 1,
}) => PlacementDto(toolId: id, pinId: id, x: x, y: y, w: w, h: h);

void main() {
  test(
    'should use two or four reading columns at the approved viewport sizes',
    () {
      expect(
        <double>[599.9, 600, 785.9, 786, 1172.9, 1173].map(boardReadingColumns),
        [null, 2, 2, 4, 4, null],
      );
    },
  );

  test('should wrap saved row order around tall pins without overlaps', () {
    final first = _pin('first', x: 2, y: 0, w: 2, h: 2);
    final second = _pin('second', x: 5, y: 0);
    final third = _pin('third', x: 1, y: 4);
    final fourth = _pin('fourth', x: 2, y: 4, w: 3);
    final fifth = _pin('fifth', x: 5, y: 4, h: 3);
    final saved = [fifth, first, fourth, second, third];

    final projected = projectBoardReadLayout(saved, columns: 4);

    expect(
      projected.map((pin) => (pin.placement.pinId, pin.x, pin.y, pin.w, pin.h)),
      [
        ('first', 0, 0, 2, 2),
        ('second', 2, 0, 1, 1),
        ('third', 3, 0, 1, 1),
        ('fourth', 0, 2, 3, 1),
        ('fifth', 3, 2, 1, 3),
      ],
    );
    expect(projected.first.placement, same(first));
    expect((first.x, first.y, fourth.x, fourth.y), (2, 0, 2, 4));
    expect(saved, [fifth, first, fourth, second, third]);
  });

  test(
    'should fit a wide pin into two reading columns and keep its saved span',
    () {
      final wide = _pin('wide', x: 0, y: 0, w: 6, h: 900);
      final next = _pin('next', x: 5, y: 901);

      final projected = projectBoardReadLayout([wide, next], columns: 2);

      expect(projected.first, (placement: wide, x: 0, y: 0, w: 2, h: 900));
      expect(projected.last, (placement: next, x: 0, y: 900, w: 1, h: 1));
      expect(wide.w, 6);
    },
  );

  test('should return no projections for an empty board', () {
    expect(projectBoardReadLayout([], columns: 4), isEmpty);
  });
}
