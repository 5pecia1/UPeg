import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/state/pin_provider.dart' show PinKey;
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/widgets/board_canvas/drop_targets.dart';
import 'package:upeg/src/widgets/pin.dart';

import '../test_helpers/board_canvas_harness.dart';
import '../test_helpers/tool_fixture.dart';

class SparseBoardRobot {
  SparseBoardRobot(this.tester);
  final WidgetTester tester;
  Future<void> pumpBoard() async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      boardCanvasHarness(
        initiallyEditing: true,
        snapshot: const LayoutSnapshotDto(
          boardKey: 'dev',
          boardCols: 6,
          placements: [
            PlacementDto(
              toolId: 'test.pin',
              pinId: 'test.pin',
              x: 0,
              y: 999,
              w: 1,
              h: 1,
            ),
          ],
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> pumpLiveBoard(VoidCallback onRun) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    final live = fixtureToolDto(
      id: 'test.live',
      pinKind: PinKindDto.live,
      source: SourceDto.timer(intervalMs: BigInt.from(1000)),
    );
    await tester.pumpWidget(
      genericInlineHarness(
        tools: [live],
        snapshot: const LayoutSnapshotDto(
          boardKey: 'dev',
          boardCols: 6,
          placements: [
            PlacementDto(
              toolId: 'test.live',
              pinId: 'test.live',
              x: 0,
              y: 0,
              w: 1,
              h: 1,
            ),
            PlacementDto(
              toolId: 'test.pin',
              pinId: 'test.pin',
              x: 0,
              y: 100,
              w: 1,
              h: 1,
            ),
          ],
        ),
        dispatch: ({pinKey, required toolId, required args}) async {
          onRun();
          return const CanonicalToolResult(ok: true, outputs: []);
        },
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> pumpDenseBoard() async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      boardCanvasHarness(
        initiallyEditing: true,
        snapshot: LayoutSnapshotDto(
          boardKey: 'dev',
          boardCols: 6,
          placements: [
            for (var i = 0; i < 1000; i++)
              PlacementDto(
                toolId: 'test.pin',
                pinId: 'test.pin-$i',
                x: 0,
                y: i,
                w: 1,
                h: 1,
              ),
          ],
        ),
      ),
    );
    await tester.pump();
  }

  void expectBoundedPins() => expect(
    find.byType(Pin, skipOffstage: false).evaluate().length,
    lessThan(20),
  );
  void expectBoundedCells() {
    expect(
      find.byType(DropCell, skipOffstage: false).evaluate().length,
      lessThan(100),
    );
  }

  Future<void> scrollToEnd() async {
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).last,
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pump();
  }

  void expectPinVisible() => expect(find.byType(Pin), findsOneWidget);
  void expectDenseLastPin() => expect(
    find.byKey(
      ValueKey<PinKey>((BoardKey.parse('dev'), PinId.parse('test.pin-999'))),
    ),
    findsOneWidget,
  );
}

void main() {
  testWidgets('a live pin keeps polling after scrolling off screen', (
    tester,
  ) async {
    var calls = 0;
    final robot = SparseBoardRobot(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await robot.pumpLiveBoard(() => calls++);
    await tester.pump(const Duration(seconds: 1));
    final before = calls;
    await robot.scrollToEnd();
    await tester.pump(const Duration(seconds: 1));
    expect(calls, greaterThan(before));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('large desktop board lazily mounts pins while scrolling', (
    tester,
  ) async {
    final robot = SparseBoardRobot(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await robot.pumpDenseBoard();
    robot.expectBoundedCells();
    robot.expectBoundedPins();
    await robot.scrollToEnd();
    robot.expectBoundedCells();
    robot.expectBoundedPins();
    robot.expectDenseLastPin();
  });

  testWidgets(
    'sparse desktop board builds viewport cells and reveals its last pin',
    (tester) async {
      final robot = SparseBoardRobot(tester);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await robot.pumpBoard();
      robot.expectBoundedCells();
      await robot.scrollToEnd();
      robot.expectBoundedCells();
      robot.expectPinVisible();
    },
  );
}
