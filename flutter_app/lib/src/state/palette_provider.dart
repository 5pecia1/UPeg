/// Palette query state + FRB-backed search results.
///
/// `paletteQueryProvider` holds the live text input; `paletteResultsProvider`
/// reacts to it and returns matches from `palette.searchTools`. Empty query is
/// intentionally forwarded to Rust so the palette can browse and pin tools
/// before the user types.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:upeg/src/rust/api/palette.dart';
import 'package:upeg/src/rust/api/i18n.dart' show LocaleDto;
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/state/locale_provider.dart';
import 'package:upeg/src/state/tools_provider.dart';

typedef PaletteSearcher = List<PaletteHit> Function(String query);

final paletteSearcherProvider = Provider<PaletteSearcher>(
  (ref) =>
      (query) => searchTools(query: query),
);

final paletteQueryProvider = StateProvider<String>((ref) => '');

typedef _LocalizedTool = ({
  String? label,
  String? description,
  List<String> names,
});

final _paletteCatalogueProvider = Provider<List<PaletteHit>>((ref) {
  // The active project can replace the underlying desktop catalogue.
  ref.watch(toolsProvider);
  return ref.watch(paletteSearcherProvider)('');
});

final _paletteTranslationsProvider = Provider<Map<String, _LocalizedTool>>((
  ref,
) {
  final locale = ref.watch(localeProvider);
  final translate = ref.watch(i18nTranslateOverride);
  final tools = ref.watch(toolsProvider).value ?? [];
  return {
    for (final tool in tools)
      tool.id: (
        label: toolMetadataOverrideForLocale(
          tool,
          locale,
          translate,
          key: 'label',
        ),
        description: toolMetadataOverrideForLocale(
          tool,
          locale,
          translate,
          key: 'description',
        ),
        names: [
          for (final lang in LocaleDto.values)
            toolMetadataForLocale(
              tool,
              lang,
              translate,
              key: 'label',
              fallback: tool.label,
            ).toLowerCase(),
        ],
      ),
  };
});

final paletteResultsProvider = FutureProvider<List<PaletteHit>>((ref) async {
  final query = ref.watch(paletteQueryProvider);
  final search = ref.watch(paletteSearcherProvider);
  final catalogue = ref.watch(_paletteCatalogueProvider);
  final translations = ref.watch(_paletteTranslationsProvider);
  final hits = query.isEmpty ? catalogue : search(query);
  PaletteHit localize(PaletteHit hit) {
    final value = translations[hit.id];
    if (value == null) return hit;
    return PaletteHit(
      id: hit.id,
      label: value.label ?? hit.label,
      description: value.description ?? hit.description,
      score: hit.score,
      pinKind: hit.pinKind,
    );
  }

  final result = hits.map(localize).toList();
  final needle = query.trim().toLowerCase();
  if (needle.isNotEmpty) {
    final seen = hits.map((hit) => hit.id).toSet();
    for (final hit in catalogue) {
      final value = translations[hit.id];
      if (value != null &&
          !seen.contains(hit.id) &&
          value.names.any((name) => name.contains(needle))) {
        result.add(localize(hit));
      }
    }
  }
  return result;
});
