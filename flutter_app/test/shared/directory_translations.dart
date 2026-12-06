import 'package:upeg/src/rust/api/i18n.dart';

String directoryTestTranslation(String key, LocaleDto locale) => switch (key) {
  'directory.title' => 'All tools',
  'directory.search' => 'Search tools',
  'directory.empty' => 'No tools found',
  'directory.back' => 'Back',
  'directory.close' => 'Close',
  'directory.pin' => 'Add to board',
  'directory.unavailable' => 'Not available on desktop',
  'directory.requires_host' => 'Requires a host',
  'directory.tools_count' => 'Tools · {count}',
  _ => key,
};

String directoryTestTranslationArgs(
  String key,
  LocaleDto locale,
  List<String> keys,
  List<String> values,
) {
  var value = directoryTestTranslation(key, locale);
  for (var i = 0; i < keys.length; i++) {
    value = value.replaceAll('{${keys[i]}}', values[i]);
  }
  return value;
}
