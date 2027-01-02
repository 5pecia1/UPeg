import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/state/board_edit_mode.dart';
import 'package:upeg/src/state/pin_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_canvas.dart';
import 'package:upeg/src/widgets/board_canvas/peg_mount.dart';
import 'package:upeg/src/widgets/pin.dart'
    show pinChromeContainerKey, pinMoveHandleKey;

import 'board_canvas_harness.dart';

class BoardCanvasNavigationRobot {
  BoardCanvasNavigationRobot(this.tester);

  final WidgetTester tester;

  static const snapshot = LayoutSnapshotDto(
    boardKey: 'dev',
    boardCols: 6,
    placements: [
      PlacementDto(
        toolId: 'convert.base64_encode',
        pinId: 'base64',
        x: 1,
        y: 0,
        w: 1,
        h: 1,
      ),
      PlacementDto(
        toolId: 'convert.json_format',
        pinId: 'json',
        x: 2,
        y: 0,
        w: 1,
        h: 1,
      ),
    ],
  );

  static const wideSnapshot = LayoutSnapshotDto(
    boardKey: 'dev',
    boardCols: 6,
    placements: [
      PlacementDto(
        toolId: 'convert.base64_encode',
        pinId: 'first',
        x: 0,
        y: 0,
        w: 1,
        h: 1,
      ),
    ],
  );

  Future<void> pumpNarrowBoard() async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(boardCanvasHarness(snapshot: snapshot));
    await tester.pumpAndSettle();
  }

  Future<void> pumpWideBoard() async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(boardCanvasHarness(snapshot: wideSnapshot));
    await tester.pumpAndSettle();
  }

  ({int col, int row})? _droppedCell;
  int _paletteOpenCount = 0;

  Future<void> pumpFittedBoard() async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      boardCanvasHarness(
        snapshot: wideSnapshot,
        pushPreviewLoader: singlePinMovePreview('convert.base64_encode'),
        onOpenPalette: () => _paletteOpenCount++,
        onMovePin:
            ({
              required boardKey,
              required pinId,
              required anchorX,
              required anchorY,
            }) {
              _droppedCell = (col: anchorX, row: anchorY);
            },
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> dragMountAcrossFirstRow() async {
    final card = tester.getRect(find.byKey(pinChromeContainerKey));
    final mount = tester.getTopLeft(find.byKey(pinMoveHandleKey));
    final grip =
        mount + const Offset(PegMountMetrics.width / 2, PegMountMetrics.dotY);
    expect(grip.dx, closeTo(card.center.dx, .001));
    expect(grip.dy, lessThan(card.top));

    final scrollbar = tester.widget<Scrollbar>(
      find.byKey(boardCanvasHorizontalScrollbarKey),
    );
    expect(scrollbar.controller!.position.maxScrollExtent, 0);

    // This part of the final slot would map to column 4 at the nominal width.
    final lastSlotLeft = card.left + 5 * (card.width + UpegSizing.pinGap);
    final delta = Offset(lastSlotLeft + 4 - grip.dx, 0);
    final gesture = await tester.startGesture(grip);
    for (var index = 0; index < 6; index++) {
      await gesture.moveBy(delta / 6);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  void expectDropAt({required int col, required int row}) =>
      expect(_droppedCell, (col: col, row: row));

  Future<void> openPaletteFromVacantSlot() async {
    final button = find.byKey(const Key('board-canvas-add-tool'));
    final card = tester.getRect(find.byKey(pinChromeContainerKey));
    final slotCenterX =
        card.left +
        2 * (card.width + UpegSizing.pinGap) -
        UpegSizing.pinGap / 2;
    expect(tester.getCenter(button).dx, closeTo(slotCenterX, .001));
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  void expectPaletteOpened() => expect(_paletteOpenCount, 1);

  void expectFirstTileCentered() {
    final first = find.byKey(
      ValueKey<PinKey>((BoardKey.parse('dev'), PinId.parse('first'))),
    );
    expect(
      tester.getTopLeft(first).dx,
      (1440 - BoardGridMetrics.pixelW(6)) / 2,
    );
  }

  Finder get _jsonPin => find.byKey(
    ValueKey<PinKey>((BoardKey.parse('dev'), PinId.parse('json'))),
  );

  void expectMobileList() {
    expect(find.byKey(boardCanvasMobileListKey), findsOneWidget);
    expect(find.byKey(boardCanvasHorizontalScrollbarKey), findsNothing);
  }

  void expectJsonVisible() {
    expect(tester.getTopLeft(_jsonPin).dx, lessThan(390));
  }

  Future<void> enterMobileEditGrid() async {
    ProviderScope.containerOf(
      tester.element(find.byKey(boardCanvasMobileListKey)),
      listen: false,
    ).read(boardEditingProvider.notifier).toggle();
    await tester.pumpAndSettle();
  }

  Future<void> returnToMobileList() async {
    ProviderScope.containerOf(
      tester.element(find.byKey(boardCanvasHorizontalScrollbarKey)),
      listen: false,
    ).read(boardEditingProvider.notifier).finish();
    await tester.pumpAndSettle();
  }

  double get jsonLeft => tester.getTopLeft(_jsonPin).dx;

  void expectJsonClipped() => expect(jsonLeft, greaterThan(370));

  void expectJsonReached() => expect(jsonLeft, lessThan(300));

  Future<void> wheelOnBase64() async {
    final gridOrigin = tester.getTopLeft(
      find.byKey(boardCanvasHorizontalScrollbarKey),
    );
    tester.binding.handlePointerEvent(
      PointerScrollEvent(
        position: gridOrigin + const Offset(210, 205),
        scrollDelta: const Offset(450, 0),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectHorizontalScrollbarVisible() {
    final bar = tester.widget<Scrollbar>(
      find.byKey(boardCanvasHorizontalScrollbarKey),
    );
    expect(bar.thumbVisibility, isTrue);
    expect(bar.trackVisibility, isTrue);
    final finder = find.byKey(boardCanvasHorizontalScrollbarKey);
    final theme = ScrollbarTheme.of(tester.element(finder));
    final thumb = theme.thumbColor!.resolve({})!;
    final track = theme.trackColor!.resolve({})!;
    expect(UpegTokens.contrastRatio(thumb, track), greaterThanOrEqualTo(3));
    expect(theme.crossAxisMargin, greaterThanOrEqualTo(8));
    expect(bar.thickness, greaterThanOrEqualTo(8));
    final grid = find.byKey(const Key('board-canvas-grid'));
    expect(
      tester.getBottomLeft(grid).dy,
      lessThanOrEqualTo(
        tester.getBottomLeft(finder).dy -
            bar.thickness! -
            theme.crossAxisMargin!,
      ),
    );
  }

  Future<void> dragHorizontalScrollbarToEnd() async {
    final finder = find.byKey(boardCanvasHorizontalScrollbarKey);
    final rect = tester.getRect(finder);
    final theme = ScrollbarTheme.of(tester.element(finder));
    final center =
        rect.bottom -
        theme.crossAxisMargin! -
        tester.widget<Scrollbar>(finder).thickness! / 2;
    await tester.dragFrom(
      Offset(rect.left + 50, center),
      Offset(rect.width - 100, 0),
    );
    await tester.pumpAndSettle();
  }
}
