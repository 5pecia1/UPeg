import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/features/host_attach/host_attach_config.dart';
import 'package:upeg/src/features/host_attach/host_attach_config_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/pages/board_page.dart';
import 'package:upeg/src/rust/api/i18n.dart' show LocaleDto;
import 'package:upeg/src/pages/expanded_modal_page.dart';
import 'package:upeg/src/platform/web_tool_entry.dart';
import 'package:upeg/src/rust/api/keyboard.dart';
import 'package:upeg/src/state/dispatch_stream_provider.dart';
import 'package:upeg/src/state/palette_provider.dart';
import 'package:upeg/src/pages/tool_directory_page.dart';

import '../test_helpers/board_page_harness.dart';
import '../test_helpers/tool_fixture.dart';

const _tool = WebToolEntry(
  id: 'num.hex_to_decimal',
  title: 'Hex to Decimal Converter',
  description: 'Convert a hexadecimal value to decimal.',
);

KeyboardCommandDto? _noKeyboardCommands({
  required String key,
  required bool ctrl,
  required bool meta,
  required bool shift,
  required bool alt,
  required KeyboardScopeDto scope,
  required bool hasToolFocus,
}) => null;

void main() {
  testWidgets('shows a message if the tool is unavailable', (tester) async {
    await tester.pumpWidget(
      boardPageHarness(resolver: _noKeyboardCommands, initialWebTool: _tool),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BoardPage), findsOneWidget);
    expect(
      find.textContaining('unknown tool: num.hex_to_decimal'),
      findsOneWidget,
    );
  });

  testWidgets('shows host guidance if the host tool is unavailable', (
    tester,
  ) async {
    await tester.pumpWidget(
      boardPageHarness(
        resolver: _noKeyboardCommands,
        initialWebTool: const WebToolEntry(
          id: 'net.status',
          title: 'Network status',
          description: 'Check the host network.',
          requiresHost: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BoardPage), findsOneWidget);
    expect(find.textContaining('attach'), findsOneWidget);
  });

  testWidgets('host guidance disappears after pairing', (tester) async {
    const entry = WebToolEntry(
      id: 'net.status',
      title: 'Network status',
      description: 'Check the host network.',
      requiresHost: true,
    );
    await tester.pumpWidget(
      boardPageHarness(
        resolver: _noKeyboardCommands,
        initialWebTool: entry,
        tools: [fixtureToolDto(id: entry.id, label: entry.title)],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('attach'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(BoardPage)),
    );
    container
        .read(hostAttachConfigProvider.notifier)
        .save(const HostAttachConfig(baseUrl: 'http://host', token: 'token'));
    await tester.pumpAndSettle();
    expect(find.textContaining('attach'), findsNothing);
  });

  testWidgets(
    'opens the published tool once above the same board without running it',
    (tester) async {
      await tester.pumpWidget(
        boardPageHarness(
          resolver: _noKeyboardCommands,
          initialWebTool: _tool,
          tools: [fixtureToolDto(id: _tool.id, label: 'Hex to Dec')],
          pinActivation: ({required toolId, required argsJson}) =>
              throw StateError(
                'A direct entry must not use normal activation.',
              ),
          extraOverrides: [
            dispatchStreamFnProvider.overrideWithValue(
              ({
                pinKey,
                required toolId,
                required args,
                required approve,
                required runId,
              }) => throw StateError('A direct entry must not run a tool.'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final board = tester.state(find.byType(BoardPage));
      expect(find.byType(ExpandedModalPage), findsOneWidget);
      expect(find.text(_tool.title), findsOneWidget);
      expect(find.text(_tool.description), findsOneWidget);

      await tester.tap(find.byKey(const Key('expanded-modal-close-btn')));
      await tester.pumpAndSettle();

      expect(find.byType(ExpandedModalPage), findsNothing);
      expect(tester.state(find.byType(BoardPage)), same(board));
    },
  );

  testWidgets(
    'tapping outside the published tool dismisses it to the same board',
    (tester) async {
      await tester.pumpWidget(
        boardPageHarness(
          resolver: _noKeyboardCommands,
          initialWebTool: _tool,
          tools: [fixtureToolDto(id: _tool.id, label: 'Hex to Dec')],
        ),
      );
      await tester.pumpAndSettle();

      final board = tester.state(find.byType(BoardPage));
      await tester.tap(find.text(_tool.title));
      await tester.pumpAndSettle();
      expect(find.byType(ExpandedModalPage), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(ExpandedModalPage), findsNothing);
      expect(tester.state(find.byType(BoardPage)), same(board));
    },
  );

  testWidgets('published tool displays Korean title and description', (
    tester,
  ) async {
    await tester.pumpWidget(
      boardPageHarness(
        resolver: _noKeyboardCommands,
        initialWebTool: _tool,
        tools: [fixtureToolDto(id: _tool.id, label: 'Hex to Dec')],
        locale: LocaleDto.ko,
        translate: (key, locale) => switch (key) {
          'tool.num.hex_to_decimal.label' => 'Hex → 10진수',
          'tool.num.hex_to_decimal.description' => '16진수 값을 10진수로 변환합니다.',
          _ => '???',
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hex → 10진수'), findsOneWidget);
    expect(find.text('16진수 값을 10진수로 변환합니다.'), findsOneWidget);
    expect(find.text(_tool.title), findsNothing);
  });

  testWidgets('unknown custom tool retains its source metadata in Korean', (
    tester,
  ) async {
    const custom = WebToolEntry(
      id: 'custom.example',
      title: 'Custom title',
      description: 'Custom description',
    );
    await tester.pumpWidget(
      boardPageHarness(
        resolver: _noKeyboardCommands,
        initialWebTool: custom,
        tools: [fixtureToolDto(id: custom.id, label: custom.title)],
        locale: LocaleDto.ko,
        translate: (key, locale) => '???',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(custom.title), findsOneWidget);
    expect(find.text(custom.description), findsOneWidget);
  });

  testWidgets('opens the initial directory above the same board', (
    tester,
  ) async {
    final robot = _DirectoryRouteRobot(tester);
    await tester.pumpWidget(
      boardPageHarness(
        resolver: _noKeyboardCommands,
        openToolDirectory: true,
        extraOverrides: [paletteSearcherProvider.overrideWithValue((_) => [])],
      ),
    );
    await tester.pumpAndSettle();

    final board = robot.boardState;
    robot.expectDirectory(visible: true);
    await robot.closeDirectory();

    robot.expectDirectory(visible: false);
    expect(robot.boardState, same(board));
  });
}

class _DirectoryRouteRobot {
  const _DirectoryRouteRobot(this.tester);

  final WidgetTester tester;

  State get boardState =>
      tester.state(find.byType(BoardPage, skipOffstage: false));

  void expectDirectory({required bool visible}) {
    expect(
      find.byType(ToolDirectoryPage),
      visible ? findsOneWidget : findsNothing,
    );
  }

  Future<void> closeDirectory() async {
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
  }
}
