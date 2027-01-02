/// Geometry and scroll behavior of the board perforations.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_canvas.dart';
import 'package:upeg/src/widgets/board_canvas/peg_mount.dart';

import '../test_helpers/i18n_test_catalog.dart';
import '../test_helpers/board_canvas_harness.dart'
    show boardEditingTestOverride;

Widget _harness({required LayoutSnapshotDto snapshot, bool editing = true}) {
  return ProviderScope(
    overrides: [
      ...i18nTestOverrides,
      if (editing) boardEditingTestOverride,
      toolsLoaderProvider.overrideWith(
        (ref) =>
            () => const <ToolDto>[],
      ),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: debugBoardCanvasGrid(snapshot: snapshot, onPinTap: (_) {}),
      ),
    ),
  );
}

void main() {
  group('PegboardDotsPainter pitch', () {
    test('two hole intervals span each stored slot', () {
      expect(
        PegboardDotsPainter.pitchX * 2,
        UpegSizing.pinCellWidth + UpegSizing.pinGap,
      );
      expect(
        PegboardDotsPainter.pitchY * 2,
        boardCanvasPinCellHeight + UpegSizing.pinGap,
      );
    });

    test('perforations align with single and multi-column mounts', () {
      for (int width = 1; width <= 6; width++) {
        for (int col = 0; col <= 6 - width; col++) {
          final size = Size(
            BoardGridMetrics.pixelW(width),
            BoardGridMetrics.cellHeight,
          );
          final mount = PegMountMetrics.anchor(size);
          final x = BoardGridMetrics.pixelX(col) + mount.dx;
          expect(
            x,
            PegboardDotsPainter.holeX(0) +
                (2 * col + width) * PegboardDotsPainter.pitchX,
          );
        }
      }
    });
  });

  group('BoardCanvas dot scroll coherence', () {
    testWidgets('dots_are_visible_even_on_an_empty_board', (tester) async {
      await tester.pumpWidget(
        _harness(
          snapshot: const LayoutSnapshotDto(
            boardKey: 'dev',
            boardCols: 6,
            placements: <PlacementDto>[],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final paint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(BoardCanvasPegboardForTesting),
          matching: find.byType(CustomPaint),
        ),
      );
      final painter = paint.painter! as PegboardDotsPainter;
      expect(painter.showHoles, isTrue);
    });

    testWidgets(
      'on_a_board_with_pins_the_dots_layer_sits_inside_the_scroll_content',
      (tester) async {
        await tester.pumpWidget(
          _harness(
            snapshot: const LayoutSnapshotDto(
              boardKey: 'dev',
              boardCols: 6,
              placements: [
                PlacementDto(
                  toolId: 'num.hex_to_decimal',
                  pinId: 'num.hex_to_decimal',
                  x: 0,
                  y: 0,
                  w: 1,
                  h: 1,
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The dots layer must be a DESCENDANT of the vertical scroll view
        // (so it scrolls with the cells) — not a sibling/ancestor painting
        // at fixed viewport coordinates.
        final dotsFinder = find.byKey(const Key('board-canvas-grid-dots'));
        expect(dotsFinder, findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('board-canvas-vertical-scroll')),
            matching: dotsFinder,
          ),
          findsOneWidget,
        );

        final paint = tester.widget<CustomPaint>(dotsFinder);
        final painter = paint.painter! as PegboardDotsPainter;
        expect(painter.showHoles, isTrue);

        // The scrolling painter is the only perforation layer.
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint && widget.painter is PegboardDotsPainter,
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('the mobile list keeps mounts without background holes', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 422);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _harness(
          editing: false,
          snapshot: const LayoutSnapshotDto(
            boardKey: 'dev',
            boardCols: 6,
            placements: [
              PlacementDto(
                toolId: 'num.hex_to_decimal',
                pinId: 'pin-1',
                x: 0,
                y: 0,
                w: 1,
                h: 1,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PegMount), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint && widget.painter is PegboardDotsPainter,
        ),
        findsNothing,
      );
    });

    testWidgets('a_small_populated_grid_paints_the_whole_viewport', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          snapshot: const LayoutSnapshotDto(
            boardKey: 'dev',
            boardCols: 1,
            placements: [
              PlacementDto(
                toolId: 'num.hex_to_decimal',
                pinId: 'num.hex_to_decimal',
                x: 0,
                y: 0,
                w: 1,
                h: 1,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final dots = find.byKey(const Key('board-canvas-grid-dots'));
      expect(tester.getSize(dots), const Size(800, 600));
      final painter =
          tester.widget<CustomPaint>(dots).painter! as PegboardDotsPainter;
      expect(painter.gridOriginX, (800 - UpegSizing.pinCellWidth) / 2);
      expect(painter.gridOriginY, UpegSizing.pegboardPadding);
    });
  });
}
