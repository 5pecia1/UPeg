import 'package:upeg/src/rust/api/i18n.dart';

String directoryTestTranslation(String key, LocaleDto locale) => switch (key) {
  'directory.title' => 'All tools',
  'directory.search' => 'Search tools',
  'directory.empty' => 'No tools found',
  'directory.back' => 'Back',
  'directory.close' => 'Close',
  'directory.pin' => 'Add to board',
  'directory.pin_short' => 'Pin',
  'directory.open_short' => switch (locale) {
    LocaleDto.en => 'Open',
    LocaleDto.ko => '열기',
  },
  'directory.unavailable' => 'Not available on desktop',
  'directory.requires_host' => 'Requires a host',
  'directory.tools_count' => 'Tools · {count}',
  'directory.categories' => 'Tool categories',
  'directory.search_within' => 'Search {category}',
  'directory.pin_target' => 'Pin to {board}',
  'directory.pin_named' => 'Pin {tool} to {board}',
  'directory.pin_destination' => 'New pins go to {board}',
  'directory.pinned' => 'Pinned {tool} to {board}',
  'directory.show_pin' => 'Show pin',
  'directory.palette_title' => 'Find tools',
  'directory.board_pins' => switch (locale) {
    LocaleDto.en => 'Pins on {board}',
    LocaleDto.ko => '{board} 보드의 핀',
  },
  'directory.toolbox_results' => 'Tools',
  'directory.no_pins_found' => 'No pins on {board} match your search.',
  'directory.pin_results' => 'Pins · {count}',
  'directory.host_connected' => 'Runs through the connected host',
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
