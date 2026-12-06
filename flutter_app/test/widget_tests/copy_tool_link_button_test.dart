import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/widgets/copy_to_clipboard_button.dart';
import 'package:upeg/src/widgets/copy_tool_link_button.dart';
import 'package:upeg/src/widgets/expanded_modal/modal_chrome.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

import '../shared/controlled_clipboard_writer.dart';
import '../test_helpers/i18n_test_catalog.dart';
import '../test_helpers/tool_fixture.dart';

void main() {
  testWidgets('copies the published URL with keyboard and reports success', (
    tester,
  ) async {
    final writer = ControlledClipboardWriter();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...i18nTestOverrides,
          clipboardWriterProvider.overrideWithValue(writer),
          publicToolUrlProvider.overrideWithValue(
            (id) => id == 'num.hex_to_decimal'
                ? 'https://upeg.5pecia1.dev/tools/num/hex-to-decimal/'
                : null,
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: CopyToolLinkButton(toolId: 'num.hex_to_decimal'),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(writer.writes, [
      'https://upeg.5pecia1.dev/tools/num/hex-to-decimal/',
    ]);
    writer.succeed();
    await tester.pump();
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  testWidgets('hides unpublished tool and reports clipboard failure', (
    tester,
  ) async {
    final writer = ControlledClipboardWriter();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...i18nTestOverrides,
          clipboardWriterProvider.overrideWithValue(writer),
          publicToolUrlProvider.overrideWithValue(
            (id) =>
                id == 'public' ? 'https://upeg.5pecia1.dev/tools/test/' : null,
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                CopyToolLinkButton(toolId: 'private'),
                CopyToolLinkButton(toolId: 'public'),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('copy-tool-link')), findsOneWidget);
    await tester.tap(find.byKey(const Key('copy-tool-link')));
    writer.fail();
    await tester.pump();
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });
  for (final width in [390.0, 900.0]) {
    testWidgets(
      'public modal header keeps actions reachable at $width pixels',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 700);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final tool = fixtureToolDto(
          id: 'num.hex_to_decimal',
          label: 'Hex to Decimal Converter',
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ...i18nTestOverrides,
              publicToolUrlProvider.overrideWithValue(
                (_) => 'https://upeg.5pecia1.dev/tools/num/hex-to-decimal/',
              ),
            ],
            child: MaterialApp(
              theme: UpegTheme.darkTheme(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ExpandedModalHeader(
                    tokens: context.upeg,
                    tool: tool,
                    onClose: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        final link = tester.getRect(find.byKey(const Key('copy-tool-link')));
        final close = tester.getRect(
          find.byKey(const Key('expanded-modal-close-btn')),
        );
        expect(link.left, greaterThanOrEqualTo(0));
        expect(close.right, lessThanOrEqualTo(width));
        expect(link.right, lessThanOrEqualTo(close.left));
      },
    );
  }
}
