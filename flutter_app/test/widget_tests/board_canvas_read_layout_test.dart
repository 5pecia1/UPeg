import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/state/board_edit_mode.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/move_mode_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_canvas.dart';
import 'package:upeg/src/widgets/board_canvas/resize_affordance.dart';
import 'package:upeg/src/widgets/pin.dart';

import '../test_helpers/board_canvas_harness.dart';

const _wide = PlacementDto(
  toolId: 'fixture.wide',
  pinId: 'wide',
  x: 1,
  y: 2,
  w: 2,
  h: 2,
);
const _right = PlacementDto(
  toolId: 'fixture.right',
  pinId: 'right',
  x: 5,
  y: 2,
  w: 1,
  h: 1,
);
const _below = PlacementDto(
  toolId: 'fixture.below',
  pinId: 'below',
  x: 0,
  y: 7,
  w: 1,
  h: 1,
);
const _snapshot = LayoutSnapshotDto(
  boardKey: 'dev',
  boardCols: 6,
  placements: [_right, _below, _wide],
);

class _ReadingBoardRobot {
  _ReadingBoardRobot(this.tester);

  final WidgetTester tester;
  PlacementDto? _tapped;
  late ProviderContainer _container;

  Finder get _readingGrid => find.byKey(boardCanvasReadingGridKey);
  Finder get _horizontalBar => find.byKey(boardCanvasHorizontalScrollbarKey);

  Finder _pin(PlacementDto placement) => find.byWidgetPredicate(
    (widget) => widget is Pin && widget.placement.pinId == placement.pinId,
  );

  Rect _card(PlacementDto placement) => tester.getRect(
    find.descendant(
      of: _pin(placement),
      matching: find.byKey(pinChromeContainerKey),
    ),
  );

  Future<void> pumpBoard(
    double width, {
    LayoutSnapshotDto snapshot = _snapshot,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      boardCanvasHarness(
        snapshot: snapshot,
        onPinTap: (placement) => _tapped = placement,
      ),
    );
    await tester.pumpAndSettle();
    if (snapshot.placements.isNotEmpty) {
      _container = ProviderScope.containerOf(
        tester.element(_readingGrid),
        listen: false,
      );
    }
  }

  void expectReading() {
    expect(_readingGrid, findsOneWidget);
    expect(_horizontalBar, findsNothing);
    expect(find.byType(ResizeHandle), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.painter is PegboardDotsPainter,
      ),
      findsNothing,
    );
    expect(tester.widget<Pin>(_pin(_wide)).placement, same(_wide));
    expect(tester.widget<Pin>(_pin(_right)).placement, same(_right));
    expectFullyVisible(_right);
  }

  void expectTwoColumns() {
    expectReading();
    final wide = _card(_wide);
    final right = _card(_right);
    final below = _card(_below);
    expect(wide.top, UpegSizing.pegboardPadding);
    expect(wide.height, BoardGridMetrics.pixelH(2));
    expect(wide.left, right.left);
    expect(right.top, wide.bottom + UpegSizing.pinGap);
    expect(below.top, right.top);
    expect(below.left, right.right + UpegSizing.pinGap);
    expect(wide.right, below.right);
  }

  void expectFourColumns() {
    expectReading();
    final wide = _card(_wide);
    final right = _card(_right);
    final below = _card(_below);
    expect(wide.top, right.top);
    expect(wide.top, below.top);
    expect(right.left, closeTo(wide.right + UpegSizing.pinGap, .001));
    expect(below.left, closeTo(right.right + UpegSizing.pinGap, .001));
    expect(below.right, closeTo(1000 - UpegSizing.pegboardPadding, .001));
  }

  Future<void> tapRight() async {
    await tester.tapAt(_card(_right).center);
    await tester.pumpAndSettle();
  }

  void expectOriginalTap() => expect(_tapped, same(_right));

  void expectFullyVisible(PlacementDto placement) {
    final bounds = _card(placement);
    final viewport = tester.getRect(
      _readingGrid.evaluate().isEmpty
          ? find.byKey(const Key('board-canvas-grid'))
          : _readingGrid,
    );
    expect(bounds.left, greaterThanOrEqualTo(viewport.left - .001));
    expect(bounds.top, greaterThanOrEqualTo(viewport.top - .001));
    expect(bounds.right, lessThanOrEqualTo(viewport.right + .001));
    expect(bounds.bottom, lessThanOrEqualTo(viewport.bottom + .001));
  }

  Future<void> toggleArrangement() async {
    _container.read(boardEditingProvider.notifier).toggle();
    await tester.pumpAndSettle();
  }

  Future<void> beginKeyboardMove() async {
    _container
        .read(moveModeProvider.notifier)
        .start(
          boardKey: BoardKey.parse(_snapshot.boardKey),
          toolId: PinId.parse(_right.pinId),
          originX: _right.x,
          originY: _right.y,
          maxX: _snapshot.boardCols - _right.w,
        );
    await tester.pumpAndSettle();
  }

  Future<void> cancelKeyboardMove() async {
    _container.read(moveModeProvider.notifier).cancel();
    await tester.pumpAndSettle();
  }

  void expectCanonicalArrangement() {
    expect(_readingGrid, findsNothing);
    expect(_horizontalBar, findsOneWidget);
    expect(
      find.byType(ResizeHandle),
      findsNWidgets(_snapshot.placements.length),
    );
    final scroll = tester.widget<Scrollbar>(_horizontalBar).controller!;
    expect(scroll.offset, greaterThan(0));
    expectFullyVisible(_right);
    expect(
      _card(_right).top,
      UpegSizing.pegboardPadding + BoardGridMetrics.pixelY(_right.y),
    );
    expect(_container.read(focusedPinProvider), PinId.parse(_right.pinId));
  }

  void expectEmpty() {
    expect(find.byKey(const Key('board-canvas-empty')), findsOneWidget);
    expect(_readingGrid, findsNothing);
    expect(_horizontalBar, findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.painter is PegboardDotsPainter,
      ),
      findsNothing,
    );
  }
}

void main() {
  testWidgets(
    'should fit two reading columns while preserving multi-cell height',
    (tester) async {
      final robot = _ReadingBoardRobot(tester);

      await robot.pumpBoard(700);

      robot.expectTwoColumns();
    },
  );

  testWidgets(
    'should expose the original placement from a fitted four-column card',
    (tester) async {
      final robot = _ReadingBoardRobot(tester);
      await robot.pumpBoard(1000);

      await robot.tapRight();

      robot.expectFourColumns();
      robot.expectOriginalTap();
    },
  );

  testWidgets(
    'should reveal the selected saved cell when switching to arrangement',
    (tester) async {
      final robot = _ReadingBoardRobot(tester);
      await robot.pumpBoard(700);
      await robot.tapRight();

      await robot.toggleArrangement();

      robot.expectCanonicalArrangement();
      await robot.toggleArrangement();
      robot.expectTwoColumns();
    },
  );

  testWidgets(
    'should use saved cells during a keyboard move from the reading grid',
    (tester) async {
      final robot = _ReadingBoardRobot(tester);
      await robot.pumpBoard(1000);
      await robot.tapRight();

      await robot.beginKeyboardMove();

      robot.expectCanonicalArrangement();
      await robot.cancelKeyboardMove();
      robot.expectFourColumns();
    },
  );

  testWidgets('should retain the empty message at a reading-grid width', (
    tester,
  ) async {
    final robot = _ReadingBoardRobot(tester);

    await robot.pumpBoard(
      700,
      snapshot: const LayoutSnapshotDto(
        boardKey: 'dev',
        boardCols: 6,
        placements: [],
      ),
    );

    robot.expectEmpty();
  });
}
