/// RED test for the modal header / footer cosmetic batch.
///
/// - Header gains a `KindBadge` chip that reads `tool.pinKind` and a
///   tool-kind-aware icon from `iconForTool(...)`.
/// - Footer gains an `invokerLabel(tool.invoker)` line ("function" /
///   "external" / "http" / …).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/pages/expanded_modal_page.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/rust/api/i18n.dart' show LocaleDto;
import 'package:upeg/src/state/locale_provider.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/expanded_modal/kind_badge.dart';
import 'package:upeg/src/state/dispatch_stream_provider.dart';

import '../test_helpers/tool_fixture.dart';

import '../test_helpers/i18n_test_catalog.dart';
import '../test_helpers/dispatch_stream_fixture.dart';

Widget _harness({required ToolDto tool, bool korean = false}) {
  return ProviderScope(
    overrides: [
      if (!korean) ...i18nTestOverrides,
      if (korean) ...[
        i18nTranslateArgsOverride.overrideWithValue(i18nTestTranslateArgs),
        localeProvider.overrideWithValue(LocaleDto.ko),
        i18nTranslateOverride.overrideWithValue(
          (key, locale) => switch (key) {
            'tool.time.cron_inspect.label' => 'cron 검사',
            'tool.time.cron_inspect.description' => '다음 실행 시각을 UTC로 보여줍니다.',
            _ => '???',
          },
        ),
      ],
      dispatchStreamFnProvider.overrideWithValue(
        stubDispatchStream(
          ({required toolId, required args, required approve}) async =>
              const CanonicalToolResult(ok: true, outputs: []),
        ),
      ),
    ],
    child: MaterialApp(
      theme: UpegTheme.darkTheme(),
      home: ExpandedModalPage(tool: tool),
    ),
  );
}

void main() {
  testWidgets('native detail localizes built-in metadata in Korean', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        korean: true,
        tool: fixtureToolDto(
          id: 'time.cron_inspect',
          label: 'Inspect cron',
          description: 'Explain cron.',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('cron 검사'), findsOneWidget);
    expect(find.text('다음 실행 시각을 UTC로 보여줍니다.'), findsOneWidget);
  });

  testWidgets(
    'native detail keeps custom metadata when translation is missing',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          korean: true,
          tool: fixtureToolDto(
            id: 'custom.example',
            label: 'Custom title',
            description: 'Custom description',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Custom title'), findsOneWidget);
      expect(find.text('Custom description'), findsOneWidget);
    },
  );

  group('ExpandedModalPage header chrome', () {
    testWidgets(
      'the_modal_header_shows_a_kindbadge_matching_the_tool_pinkind',
      (tester) async {
        final tool = fixtureToolDto(
          id: 'fixture.embed',
          label: 'EmbedTool',
          pinKind: PinKindDto.embed,
        );
        await tester.pumpWidget(_harness(tool: tool));
        expect(find.byType(KindBadge), findsOneWidget);
        // The label is the uppercased pinKind name.
        expect(find.text('EMBED'), findsOneWidget);
      },
    );

    testWidgets('the_modal_header_shows_the_icon_from_icon_for_tool', (
      tester,
    ) async {
      final inline = fixtureToolDto(
        id: 'inline.tool',
        label: 'inline',
        pinKind: PinKindDto.inline,
      );
      await tester.pumpWidget(_harness(tool: inline));
      // inline → Icons.flash_on (per iconForTool mapping).
      expect(find.byIcon(iconForTool(inline)), findsOneWidget);
      // The old hard-coded icon is gone.
      expect(find.byIcon(Icons.crop_square_outlined), findsNothing);
    });
  });

  group('ExpandedModalPage footer chrome', () {
    testWidgets('the_modal_footer_shows_the_invoker_label', (tester) async {
      final tool = fixtureToolDto(
        id: 'fixture.http',
        label: 'HttpTool',
        invoker: InvokerDto.http,
      );
      await tester.pumpWidget(_harness(tool: tool));
      expect(find.text('invoker: http'), findsNothing);
      await tester.tap(find.byKey(const Key('expanded-modal-tool-info-btn')));
      await tester.pump();
      expect(find.text('invoker: http'), findsOneWidget);
    });
  });
}
