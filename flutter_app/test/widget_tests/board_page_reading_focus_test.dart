import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/pages/board_page.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/state/board_edit_mode.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/widgets/board_canvas.dart';

import '../test_helpers/board_page_harness.dart';
import '../test_helpers/fake_keyboard_resolver.dart';

class _BoardReadingKeyboardRobot extends BoardKeyboardRobot {
  _BoardReadingKeyboardRobot(super.tester);

  ProviderContainer get _container => ProviderScope.containerOf(
    tester.element(find.byType(BoardPage)),
    listen: false,
  );

  Future<void> pumpBoard({required double width, required int focused}) async {
    tester.view.physicalSize = Size(width, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      boardPageHarness(
        focusedToolId: 'pin-$focused',
        resolver: fakeKeyboardResolver,
        layoutLoader: (query) => LayoutSnapshotDto(
          boardKey: query.boardKey.value,
          boardCols: 6,
          placements: [
            for (var col = 0; col < 6; col++)
              PlacementDto(
                toolId: 'fixture.pin',
                pinId: 'pin-$col',
                x: col,
                y: 0,
                w: 1,
                h: 1,
              ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> enterArrangement() async {
    _container.read(boardEditingProvider.notifier).toggle();
    await tester.pumpAndSettle();
  }

  void expectReading(bool expected) => expect(
    find.byKey(boardCanvasReadingGridKey),
    expected ? findsOneWidget : findsNothing,
  );

  void expectSelected(int pin) =>
      expect(_container.read(focusedPinProvider), PinId.parse('pin-$pin'));
}

void main() {
  testWidgets('should follow the next row of the two-column reading grid', (
    tester,
  ) async {
    final robot = _BoardReadingKeyboardRobot(tester);
    await robot.pumpBoard(width: 700, focused: 1);
    robot.expectReading(true);

    await robot.press(LogicalKeyboardKey.arrowRight);
    robot.expectSelected(1);
    await robot.press(LogicalKeyboardKey.arrowDown);
    robot.expectSelected(3);
    await robot.press(LogicalKeyboardKey.arrowUp);

    robot.expectSelected(1);
  });

  testWidgets('should follow the next row of the four-column reading grid', (
    tester,
  ) async {
    final robot = _BoardReadingKeyboardRobot(tester);
    await robot.pumpBoard(width: 1000, focused: 0);
    robot.expectReading(true);

    await robot.press(LogicalKeyboardKey.arrowDown);

    robot.expectSelected(4);
  });

  testWidgets('should use the saved columns when editing at a reading width', (
    tester,
  ) async {
    final robot = _BoardReadingKeyboardRobot(tester);
    await robot.pumpBoard(width: 700, focused: 1);
    await robot.enterArrangement();
    robot.expectReading(false);

    await robot.press(LogicalKeyboardKey.arrowRight);
    await robot.press(LogicalKeyboardKey.arrowDown);

    robot.expectSelected(2);
  });

  for (final width in [500.0, 1280.0]) {
    testWidgets(
      'should preserve saved-position navigation at ${width.toInt()}px',
      (tester) async {
        final robot = _BoardReadingKeyboardRobot(tester);
        await robot.pumpBoard(width: width, focused: 1);
        robot.expectReading(false);

        await robot.press(LogicalKeyboardKey.arrowRight);
        await robot.press(LogicalKeyboardKey.arrowDown);

        robot.expectSelected(2);
      },
    );
  }
}
