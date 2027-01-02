/// Widget tests for K04 — `showHoles` propagation to the pegboard
/// dots painter. Toggling `tweaks.showHoles` must flip the
/// `_PegboardDotsPainter.showHoles` field; the painter must skip
/// drawing entirely when the flag is `false`.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/rust/api/tweaks.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/tweaks_provider.dart';
import 'package:upeg/src/widgets/board_canvas.dart';

import '../test_helpers/i18n_test_catalog.dart';
import '../test_helpers/board_canvas_harness.dart'
    show boardEditingTestOverride;

const TweaksDto _holesOn = TweaksDto(
  theme: 'Dark',
  accent: 'Green',
  showHoles: true,
  locale: 'En',
  localHttpHost: false,
);

const TweaksDto _holesOff = TweaksDto(
  theme: 'Dark',
  accent: 'Green',
  showHoles: false,
  locale: 'En',
  localHttpHost: false,
);

const LayoutSnapshotDto _emptySnapshot = LayoutSnapshotDto(
  boardKey: 'dev',
  boardCols: 6,
  placements: <PlacementDto>[],
);

Widget _harness({required TweaksDto tweaks}) {
  return ProviderScope(
    overrides: [
      ...i18nTestOverrides,
      boardEditingTestOverride,
      tweaksLoaderProvider.overrideWith(
        (ref) =>
            () => tweaks,
      ),
      toolsLoaderProvider.overrideWith(
        (ref) =>
            () => const <ToolDto>[],
      ),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: debugBoardCanvasGrid(snapshot: _emptySnapshot, onPinTap: (_) {}),
      ),
    ),
  );
}

PegboardDotsPainter _painterFor(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(BoardCanvasPegboardForTesting),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as PegboardDotsPainter;
}

/// Record the batched perforations without depending on the renderer.
class _CallCountCanvas implements Canvas {
  @override
  Rect getLocalClipBounds() => const Rect.fromLTWH(0, 0, 10000, 10000);

  int batches = 0;
  final centers = <Offset>[];
  final radii = <double>[];
  final colors = <Color>[];

  @override
  void drawRawPoints(ui.PointMode mode, Float32List points, Paint paint) {
    expect(mode, ui.PointMode.points);
    expect(paint.strokeCap, StrokeCap.round);
    batches++;
    for (var i = 0; i < points.length; i += 2) {
      centers.add(Offset(points[i], points[i + 1]));
    }
    radii.add(paint.strokeWidth / 2);
    colors.add(paint.color);
  }

  @override
  void noSuchMethod(Invocation invocation) {}
}

void main() {
  group('PegboardDotsPainter', () {
    test('PegboardDotsPainter_paint_is_a_no_op_when_showHoles_is_false', () {
      final painter = PegboardDotsPainter(
        hole: const Color(0xFFAAAAAA),
        showHoles: false,
      );
      final canvas = _CallCountCanvas();
      painter.paint(canvas, const Size(64, 64));
      expect(canvas.batches, 0);
    });

    test('PegboardDotsPainter_draws_dots_when_showHoles_is_true', () {
      final painter = PegboardDotsPainter(
        hole: const Color(0xFFAAAAAA),
        showHoles: true,
      );
      final canvas = _CallCountCanvas();
      painter.paint(canvas, const Size(240, 220));
      // A visible slot-intersection pattern must paint at least one dot.
      expect(canvas.batches, greaterThan(0));
    });

    test('recessed holes keep the padded grid origin at finer intervals', () {
      final painter = PegboardDotsPainter(
        hole: const Color(0xFFD0CEC7),
        showHoles: true,
        gridOriginX: 24,
        gridOriginY: 24,
      );
      final canvas = _CallCountCanvas();
      painter.paint(canvas, const Size(400, 360));

      final x = 24 + PegboardDotsPainter.holeX(0);
      final y = 24 + PegboardDotsPainter.holeY(0);
      expect(canvas.centers, contains(Offset(x, y)));
      expect(
        canvas.centers,
        contains(Offset(x + PegboardDotsPainter.pitchX, y)),
      );
      expect(
        canvas.centers,
        contains(Offset(x, y + PegboardDotsPainter.pitchY)),
      );
      expect(canvas.centers.toSet(), hasLength(16));
      expect(canvas.batches, 2);
      expect(canvas.radii.first, closeTo(PegboardDotsPainter.holeRadius, .001));
      expect(canvas.radii.last, lessThan(canvas.radii.first));
      expect(canvas.colors.toSet(), hasLength(2));
      expect(canvas.colors.last.toARGB32(), 0xFFD0CEC7);
    });

    test('PegboardDotsPainter_repaints_when_showHoles_changes', () {
      final a = PegboardDotsPainter(
        hole: const Color(0xFFAAAAAA),
        showHoles: true,
      );
      final b = PegboardDotsPainter(
        hole: const Color(0xFFAAAAAA),
        showHoles: false,
      );
      expect(b.shouldRepaint(a), isTrue);
    });
  });

  group('BoardCanvas showHoles wiring', () {
    testWidgets(
      'BoardCanvas_sets_painter_showHoles_false_when_showHoles_is_false',
      (tester) async {
        await tester.pumpWidget(_harness(tweaks: _holesOff));
        await tester.pumpAndSettle();
        final painter = _painterFor(tester);
        expect(painter.showHoles, isFalse);
      },
    );

    testWidgets(
      'BoardCanvas_sets_painter_showHoles_true_when_showHoles_is_true',
      (tester) async {
        await tester.pumpWidget(_harness(tweaks: _holesOn));
        await tester.pumpAndSettle();
        final painter = _painterFor(tester);
        expect(painter.showHoles, isTrue);
      },
    );
  });
}
