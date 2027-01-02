/// Widget tests for [EmptyBoard].
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:upeg/src/widgets/empty_board.dart';
import 'package:upeg/src/widgets/board_canvas.dart';

import '../test_helpers/i18n_test_catalog.dart';

Widget _harness(VoidCallback onOpenPalette) {
  return ProviderScope(
    overrides: [...i18nTestOverrides],
    child: MaterialApp(
      home: Scaffold(body: EmptyBoard(onOpenPalette: onOpenPalette)),
    ),
  );
}

void main() {
  group('EmptyBoard', () {
    testWidgets('EmptyBoard_shows_hint_text_and_a_CTA_button', (tester) async {
      await tester.pumpWidget(_harness(() {}));

      expect(find.byKey(const Key('empty-board-card')), findsOneWidget);
      expect(find.text(i18nEn(emptyBoardHintTextKey)), findsOneWidget);
      expect(find.byKey(const Key('empty-board-cta')), findsOneWidget);
      expect(find.text(i18nEn(emptyBoardCtaLabelKey)), findsOneWidget);
    });

    testWidgets(
      'first pin placeholder follows the board grid and opens search',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var taps = 0;
        await tester.pumpWidget(_harness(() => taps++));
        final ghost = find.byKey(const Key('empty-board-first-pin'));
        expect(tester.getTopLeft(ghost), const Offset(24, 24));
        expect(
          tester.getSize(ghost),
          Size(
            BoardGridMetrics.fitCellWidth(1200, 6),
            boardCanvasPinCellHeight,
          ),
        );
        await tester.tap(ghost);
        expect(taps, 1);
      },
    );

    testWidgets('narrow board keeps search available at large text sizes', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 400);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var taps = 0;
      await tester.pumpWidget(_harness(() => taps++));
      expect(
        tester.getTopLeft(find.byKey(const Key('empty-board-first-pin'))),
        const Offset(16, 16),
      );
      await tester.ensureVisible(find.byKey(const Key('empty-board-cta')));
      await tester.tap(find.byKey(const Key('empty-board-cta')));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EmptyBoard_CTA_invokes_the_callback', (tester) async {
      int taps = 0;
      await tester.pumpWidget(_harness(() => taps += 1));

      await tester.tap(find.byKey(const Key('empty-board-cta')));
      await tester.pumpAndSettle();

      expect(taps, 1);
    });
  });
}
