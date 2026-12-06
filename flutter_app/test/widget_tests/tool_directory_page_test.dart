import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/pages/tool_directory_page.dart';
import 'package:upeg/src/rust/api/i18n.dart';
import 'package:upeg/src/rust/api/palette.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/locale_provider.dart';

import '../test_helpers/tool_fixture.dart';
import '../shared/directory_translations.dart';
import '../test_helpers/pegboard_selection_overrides.dart';
import 'package:upeg/src/state/pin_provider.dart';

class DirectoryRobot {
  DirectoryRobot(this.tester);
  final WidgetTester tester;
  Future<void> search(String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  void visible(String text) => expect(find.text(text), findsOneWidget);
  void absent(String text) => expect(find.text(text), findsNothing);
  Future<void> composeAndEscape() async {
    await tester.tap(find.byType(TextField));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '정',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
  }

  Future<void> pin() async {
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
  }

  Future<void> tap(String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('should search Korean descriptions and block unavailable tools', (
    tester,
  ) async {
    final tools = [
      fixtureToolDto(
        id: 'text.regex',
        toolkit: 'text',
        label: 'Regex',
        description: 'Match patterns',
      ),
      fixtureToolDto(id: 'text.cli', toolkit: 'text', label: 'CLI only'),
    ];
    String? opened;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          toolsLoaderProvider.overrideWithValue(() => tools),
          paletteSearcherProvider.overrideWithValue(
            (query) => [
              const PaletteHit(
                id: 'text.regex',
                label: 'Regex',
                description: '',
                score: 1,
                pinKind: PinKindDto.inline,
              ),
            ],
          ),
          localeProvider.overrideWithValue(LocaleDto.en),
          i18nTranslateOverride.overrideWithValue(
            (key, locale) =>
                key == 'tool.text.regex.description' && locale == LocaleDto.ko
                ? '정규식 검사'
                : directoryTestTranslation(key, locale) == key
                ? '???'
                : directoryTestTranslation(key, locale),
          ),
          i18nTranslateArgsOverride.overrideWithValue(
            directoryTestTranslationArgs,
          ),
        ],
        child: MaterialApp(
          home: ToolDirectoryPage(
            onOpenTool: (id) async {
              opened = id;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final robot = DirectoryRobot(tester);
    robot.visible('text');
    await robot.tap('text');
    await robot.composeAndEscape();
    robot.visible('text');
    await robot.search('정규식');
    robot.visible('Regex');
    robot.absent('CLI only');
    await robot.tap('Regex');
    expect(opened, 'text.regex');
    await robot.search('CLI');
    robot.visible('Not available on desktop');
    await robot.tap('CLI only');
    expect(opened, 'text.regex');
  });
  testWidgets(
    'should pin on the selected board and refresh after project change',
    (tester) async {
      var items = [
        fixtureToolDto(id: 'old.one', toolkit: 'old', label: 'Old tool'),
      ];
      final pinned = <String>[];
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(boardKey: 'dev'),
          toolsLoaderProvider.overrideWithValue(() => items),
          paletteSearcherProvider.overrideWithValue(
            (query) => [
              for (final item in items)
                PaletteHit(
                  id: item.id,
                  label: item.label,
                  description: '',
                  score: 1,
                  pinKind: PinKindDto.inline,
                ),
            ],
          ),
          addPinMutatorProvider.overrideWithValue((board, tool) {
            pinned.add('${board.value}:${tool.value}');
            return 'pin-1';
          }),
          localeProvider.overrideWithValue(LocaleDto.en),
          i18nTranslateOverride.overrideWithValue(directoryTestTranslation),
          i18nTranslateArgsOverride.overrideWithValue(
            directoryTestTranslationArgs,
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: ToolDirectoryPage(onOpenTool: (_) async {})),
        ),
      );
      await tester.pumpAndSettle();
      container
          .read(currentBoardKeyProvider.notifier)
          .select(BoardKey.parse('dev'));
      await tester.pumpAndSettle();
      final robot = DirectoryRobot(tester);
      await robot.tap('old');
      robot.visible('Old tool');
      await robot.pin();
      expect(pinned, ['dev:old.one']);
      items = [
        fixtureToolDto(id: 'new.one', toolkit: 'new', label: 'New tool'),
      ];
      container.invalidate(toolsProvider);
      await tester.pumpAndSettle();
      robot.visible('new');
      robot.absent('Old tool');
    },
  );
}
