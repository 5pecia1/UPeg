import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/pin.dart';

import 'pin_handle_test_overrides.dart';
import 'i18n_test_catalog.dart';

class PinHeaderRobot {
  PinHeaderRobot(this.tester);
  final WidgetTester tester;

  Future<void> pumpHeader({
    required double width,
    required String label,
    required String id,
    bool light = false,
    bool showMoveHandle = false,
    VoidCallback? onOpen,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...pinHandleTestOverrides, ...i18nTestOverrides],
        child: MaterialApp(
          theme: light ? UpegTheme.lightTheme() : UpegTheme.darkTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                height: 181,
                child: Pin(
                  placement: PlacementDto(
                    toolId: id,
                    pinId: id,
                    x: 0,
                    y: 0,
                    w: 1,
                    h: 1,
                  ),
                  toolLabel: label,
                  toolkit: 'convert',
                  showMoveHandle: showMoveHandle,
                  onOpenModal: onOpen == null ? null : (_) => onOpen(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectTitleFits(String label) {
    final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  }

  void expectToolkitNotVisible(String id) {
    expect(find.text('CONVERT'), findsNothing);
    expect(find.byTooltip('$id · CONVERT'), findsOneWidget);
  }
}
