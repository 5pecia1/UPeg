import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/pages/tool_directory_page.dart';
import 'package:upeg/src/rust/api/i18n.dart';
import 'package:upeg/src/rust/api/palette.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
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
    await tester.tap(find.byIcon(Icons.push_pin_outlined));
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
          boardsLoaderProvider.overrideWithValue(
            () => const [BoardDto(key: 'dev', title: 'Development')],
          ),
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

  testWidgets(
    'pin confirmation names the board and reveals the new placement',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final opened = <String>[];
      final revealed = <PinKey>[];
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(boardKey: 'dev'),
          boardsLoaderProvider.overrideWithValue(
            () => const [BoardDto(key: 'dev', title: 'Development')],
          ),
          toolsLoaderProvider.overrideWithValue(
            () => [
              fixtureToolDto(id: 'text.regex', toolkit: 'text', label: 'Regex'),
            ],
          ),
          paletteSearcherProvider.overrideWithValue(
            (_) => const [
              PaletteHit(
                id: 'text.regex',
                label: 'Regex',
                description: '',
                score: 1,
                pinKind: PinKindDto.inline,
              ),
            ],
          ),
          addPinMutatorProvider.overrideWithValue((board, tool) => 'regex-2'),
          localeProvider.overrideWithValue(LocaleDto.en),
          i18nTranslateOverride.overrideWithValue(directoryTestTranslation),
          i18nTranslateArgsOverride.overrideWithValue(
            directoryTestTranslationArgs,
          ),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(currentBoardKeyProvider.notifier)
          .select(BoardKey.parse('dev'));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => ToolDirectoryPage(
                        onOpenTool: (id) async => opened.add(id),
                        onRevealPin: revealed.add,
                      ),
                    ),
                  ),
                  child: const Text('Open directory'),
                ),
              ),
            ),
          ),
        ),
      );
      final robot = DirectoryRobot(tester);
      await robot.tap('Open directory');
      await robot.tap('text');
      await robot.pin();
      robot.visible('Pinned Regex to Development');
      await robot.tap('Show pin');
      robot.visible('Open directory');
      expect(revealed, [(BoardKey.parse('dev'), PinId.parse('regex-2'))]);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wide directory shows tools, scopes search and keeps separate pin actions',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1080, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final tools = [
        fixtureToolDto(
          id: 'hash.sha256',
          toolkit: 'hash',
          label: 'SHA-256',
          description: 'Hash text and files',
        ),
        fixtureToolDto(id: 'text.regex', toolkit: 'text', label: 'Regex match'),
      ];
      final opened = <String>[];
      final pinned = <ToolId>[];
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(boardKey: 'dev'),
          boardsLoaderProvider.overrideWithValue(
            () => const [BoardDto(key: 'dev', title: 'Development')],
          ),
          toolsLoaderProvider.overrideWithValue(() => tools),
          paletteSearcherProvider.overrideWithValue(
            (_) => [
              for (final tool in tools)
                PaletteHit(
                  id: tool.id,
                  label: tool.label,
                  description: tool.description,
                  score: 1,
                  pinKind: PinKindDto.inline,
                ),
            ],
          ),
          addPinMutatorProvider.overrideWithValue((board, tool) {
            pinned.add(tool);
            return 'pin-${pinned.length}';
          }),
          localeProvider.overrideWithValue(LocaleDto.en),
          i18nTranslateOverride.overrideWithValue(directoryTestTranslation),
          i18nTranslateArgsOverride.overrideWithValue(
            directoryTestTranslationArgs,
          ),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(currentBoardKeyProvider.notifier)
          .select(BoardKey.parse('dev'));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ToolDirectoryPage(onOpenTool: (id) async => opened.add(id)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final robot = DirectoryRobot(tester);
      final all = find.byKey(const Key('directory-all-categories'));
      final textCategory = find.byKey(const Key('directory-category-text'));
      final pin = find.byKey(const Key('directory-pin-hash.sha256'));
      expect(tester.widget<ListTile>(all).selected, isTrue);
      robot.visible('SHA-256');
      robot.visible('Hash text and files');
      robot.visible('Regex match');
      expect(
        find.descendant(of: pin, matching: find.text('Pin')),
        findsOneWidget,
      );

      await tester.tap(pin);
      await tester.pumpAndSettle();
      await tester.tap(pin);
      await tester.pumpAndSettle();
      expect(pinned, [
        ToolId.parse('hash.sha256'),
        ToolId.parse('hash.sha256'),
      ]);
      expect(opened, isEmpty);
      robot.visible('Pinned SHA-256 to Development');

      await tester.tap(textCategory);
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(textCategory).selected, isTrue);
      robot.absent('SHA-256');
      robot.visible('Regex match');
      robot.absent('Pinned SHA-256 to Development');
      await robot.search('sha');
      robot.visible('No tools found');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(all).selected, isTrue);
      expect(tester.widget<ListTile>(textCategory).focusNode!.hasFocus, isTrue);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'sha',
      );
      robot.visible('SHA-256');
      robot.absent('Regex match');
      await robot.tap('SHA-256');
      expect(opened, ['hash.sha256']);
      await robot.search('');
      robot.visible('Regex match');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow directory keeps long category and tool names usable at 200 percent text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const category =
          'Category with a very long name for text utilities and converters';
      const title =
          'A very long tool name for multiple text conversion operations';
      final tool = fixtureToolDto(
        id: 'text.long_name',
        toolkit: 'text',
        label: title,
        description: 'Run a series of conversions with a longer description.',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            toolsLoaderProvider.overrideWithValue(() => [tool]),
            paletteSearcherProvider.overrideWithValue(
              (_) => const [
                PaletteHit(
                  id: 'text.long_name',
                  label: title,
                  description: '',
                  score: 1,
                  pinKind: PinKindDto.inline,
                ),
              ],
            ),
            localeProvider.overrideWithValue(LocaleDto.en),
            i18nTranslateOverride.overrideWithValue(
              (key, locale) => key == 'toolkit.text.label'
                  ? category
                  : directoryTestTranslation(key, locale),
            ),
            i18nTranslateArgsOverride.overrideWithValue(
              directoryTestTranslationArgs,
            ),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: ToolDirectoryPage(onOpenTool: (_) async {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final robot = DirectoryRobot(tester);
      robot.visible(category);
      robot.absent(title);
      await robot.tap(category);
      robot.visible(title);
      expect(find.text('Open'), findsOneWidget);
      expect(
        find.byKey(const Key('directory-pin-text.long_name')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
