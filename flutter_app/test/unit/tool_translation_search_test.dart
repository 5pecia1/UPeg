import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/rust/api/i18n.dart';
import 'package:upeg/src/rust/api/palette.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/locale_provider.dart';
import 'package:upeg/src/state/palette_provider.dart';
import 'package:upeg/src/state/tools_provider.dart';

import '../test_helpers/tool_fixture.dart';

void main() {
  test(
    'author fields fall back independently and search across locales',
    () async {
      final tool = fixtureToolDto(
        id: 'demo.tool',
        label: 'Source',
        description: 'Original',
        translations: const ToolTranslationsDto(
          en: ToolTranslationDto(
            displayLabel: 'English name',
            inputs: {'a.b': ToolFieldTranslationDto(label: 'Input')},
            outputs: {},
          ),
          ko: ToolTranslationDto(
            displayLabel: '한국 이름',
            inputs: {},
            outputs: {},
          ),
        ),
      );
      String translate(String key, LocaleDto locale) => '???';
      expect(
        toolMetadataForLocale(
          tool,
          LocaleDto.ko,
          translate,
          key: 'description',
          fallback: tool.description,
        ),
        'Original',
      );
      expect(
        toolMetadataForLocale(
          tool,
          LocaleDto.ko,
          translate,
          key: 'label',
          fieldKey: 'a.b',
          fallback: 'Raw input',
        ),
        'Raw input',
      );
      const hit = PaletteHit(
        id: 'demo.tool',
        label: 'Source',
        description: 'Original',
        score: 1,
        pinKind: PinKindDto.inline,
      );
      final container = ProviderContainer(
        overrides: [
          toolsLoaderProvider.overrideWithValue(() => [tool]),
          localeProvider.overrideWithValue(LocaleDto.ko),
          i18nTranslateOverride.overrideWithValue(translate),
          paletteSearcherProvider.overrideWithValue(
            (query) => query.isEmpty ? [hit] : [],
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(toolsProvider.future);
      container.read(paletteQueryProvider.notifier).state = 'English';
      final hits = await container.read(paletteResultsProvider.future);
      expect(hits.single.label, '한국 이름');
      expect(hits.single.id, 'demo.tool');
    },
  );
}
