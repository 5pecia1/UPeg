import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/pages/board_page.dart';
import 'package:upeg/src/rust/api/i18n.dart';
import 'package:upeg/src/rust/api/palette.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/pin_activation.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/pin_provider.dart';
import 'package:upeg/src/state/board_edit_mode.dart';
import 'package:upeg/src/state/move_mode_provider.dart';
import 'package:upeg/src/state/resize_mode_provider.dart';
import 'package:upeg/src/state/resize_preview_provider.dart';
import 'package:upeg/src/state/tag_provider.dart';
import 'package:upeg/src/widgets/board_canvas.dart';
import 'package:upeg/src/widgets/board_canvas/absolute_grid.dart';

import '../test_helpers/board_page_harness.dart';
import '../test_helpers/fake_keyboard_resolver.dart';
import '../test_helpers/tool_fixture.dart';

const _boards = [
  BoardDto(key: 'dev', title: 'Development board with a very long name'),
  BoardDto(key: 'other', title: 'Another very long board name'),
];
const _pins = [
  PlacementDto(toolId: 'fixture.tool', pinId: 'first', x: 0, y: 0, w: 1, h: 1),
  PlacementDto(toolId: 'fixture.tool', pinId: 'second', x: 5, y: 0, w: 1, h: 1),
];
const _otherPins = [
  PlacementDto(
    toolId: 'fixture.tool',
    pinId: 'other-pin',
    x: 0,
    y: 0,
    w: 1,
    h: 1,
  ),
];
const _hit = PaletteHit(
  id: 'fixture.tool',
  label: 'Example Tool',
  description: '',
  score: 1,
  pinKind: PinKindDto.inline,
);

class WorkspaceRobot {
  WorkspaceRobot(this.tester);
  final WidgetTester tester;
  int activations = 0;
  int mutations = 0;
  final savedNames = <String>[];

  ProviderContainer get container =>
      ProviderScope.containerOf(tester.element(find.byType(BoardPage)));

  Future<void> pump({
    required Size size,
    LocaleDto locale = LocaleDto.en,
    double scale = 1,
    bool empty = false,
  }) async {
    tester.view.resetPhysicalSize();
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
        child: boardPageHarness(
          boards: _boards,
          locale: locale,
          tagOptions: const ['all', 'hidden'],
          tools: [fixtureToolDto(id: 'fixture.tool', label: 'Example Tool')],
          layoutLoader: (query) => LayoutSnapshotDto(
            boardKey: query.boardKey.value,
            boardCols: 6,
            placements: empty || query.tagForFrb != null
                ? const []
                : (query.boardKey.value == 'dev' ? _pins : _otherPins),
          ),
          resolver: fakeKeyboardResolver,
          pinActivation: ({required toolId, required argsJson}) {
            activations++;
            return PinActivationDto_OpenEmbed(toolId: toolId.value);
          },
          pinMutator: (_, _) => mutations++,
          extraOverrides: [
            resizePreviewLoaderProvider.overrideWithValue(
              (_, _, _, _) => const <PlacementDto>[],
            ),
            boardCreatorProvider.overrideWithValue((title) {
              savedNames.add(title);
              return 'other';
            }),
            boardRenamerProvider.overrideWithValue((id, title) {
              savedNames.add('$id=$title');
            }),
            addPinMutatorProvider.overrideWithValue((_, _) {
              mutations++;
              return 'new-pin';
            }),
            paletteSearcherProvider.overrideWithValue(
              (query) =>
                  query.isEmpty || 'example tool'.contains(query.toLowerCase())
                  ? [_hit]
                  : [],
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> editBoardAcrossResize({required bool rename}) async {
    if (rename) {
      await tester.longPress(find.byKey(const ValueKey('board-tab-dev')));
      await tester.pumpAndSettle();
      await tapKey('board-menu-rename-dev');
    } else {
      await tapKey('add-board-btn');
    }
    final action = rename ? 'rename' : 'create';
    await tester.enterText(find.byKey(Key('$action-board-field')), 'Weekly');
    tester.view.physicalSize = const Size(900, 800);
    await tester.pumpAndSettle();
    await tapKey('$action-board-submit');
  }

  void expectSavedName({required bool rename}) {
    expect(savedNames, [rename ? 'dev=Weekly' : 'Weekly']);
    expect(tester.takeException(), isNull);
  }

  Future<void> tapKey(String value) async {
    await tester.tap(find.byKey(Key(value)));
    await tester.pumpAndSettle();
  }

  Future<void> selectHiddenTag() async {
    container.read(selectedTagProvider.notifier).select('hidden');
    await tester.pumpAndSettle();
  }

  Future<void> openPinSearch() async {
    await tapKey('open-palette-btn');
    await tapKey('palette-board-pins-chip');
    await tester.enterText(
      find.byKey(const Key('palette-query-field')),
      'example',
    );
    await tester.pumpAndSettle();
  }

  Future<void> switchToSecondBoard() async {
    container
        .read(currentBoardKeyProvider.notifier)
        .select(BoardKey.parse('other'));
    await tester.pumpAndSettle();
  }

  void expectSecondTabReachable() {
    expect(
      find.byKey(const ValueKey('board-tab-other')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }

  Future<void> showAllPins() async {
    await tester.tap(find.text('Show all pins'));
    await tester.pumpAndSettle();
  }

  Future<void> press(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> beginPreview({required bool resize}) async {
    final board = BoardKey.parse('dev');
    final pin = PinId.parse('first');
    if (resize) {
      container
          .read(resizeModeProvider.notifier)
          .start(
            boardKey: board,
            toolId: pin,
            baseCols: 1,
            baseRows: 1,
            manifestCols: 1,
            manifestRows: 1,
            maxCols: 6,
          );
    } else {
      container
          .read(moveModeProvider.notifier)
          .start(boardKey: board, toolId: pin, originX: 0, originY: 0, maxX: 5);
    }
    await tester.pumpAndSettle();
  }

  void expectReadingMode() {
    expect(container.read(boardEditingProvider), isFalse);
    expect(container.read(moveModeProvider), isA<MoveModeIdle>());
    expect(container.read(resizeModeProvider), isA<ResizeModeIdle>());
    expect(find.byKey(boardCanvasReadingGridKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  void expectWorkbench({required bool editing}) {
    expect(find.byKey(const Key('workbench-palette')), findsOneWidget);
    expect(find.byKey(const Key('board-rail')), findsNothing);
    expect(find.byKey(const Key('tag-chip-row')), findsNothing);
    expect(find.byKey(const Key('workbench-edit')), findsOneWidget);
    expect(
      find.byKey(boardCanvasMobileListKey),
      editing ? findsNothing : findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }

  void expectLayout({required bool mobile}) {
    expect(find.byKey(const Key('board-header')), findsOneWidget);
    expect(find.byKey(const Key('board-rail')), findsNothing);
    expect(find.byKey(const Key('workbench-palette')), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const Key('board-header'))).bottom,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const Key('workbench-palette'))).top,
      ),
    );
    expect(
      find.byKey(boardCanvasMobileListKey),
      mobile ? findsOneWidget : findsNothing,
    );
    if (!mobile) {
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      if (width < 1173) {
        expect(find.byKey(boardCanvasReadingGridKey), findsOneWidget);
      } else {
        expect(
          tester.widget<AbsoluteGrid>(find.byType(AbsoluteGrid)).columns,
          6,
        );
      }
    }
    expect(tester.takeException(), isNull);
  }

  void expectBoard(String key) {
    expect(container.read(currentBoardKeyProvider), BoardKey.parse(key));
    final semantics = tester.widgetList<Semantics>(
      find.descendant(
        of: find.byKey(ValueKey('board-tab-$key')),
        matching: find.byType(Semantics),
      ),
    );
    expect(
      semantics.any((widget) => widget.properties.selected == true),
      isTrue,
    );
  }

  void expectGridFocus() =>
      expect(boardGridFocus(tester).hasPrimaryFocus, isTrue);
  void expectPin(String id) =>
      expect(container.read(focusedPinProvider), PinId.parse(id));
  void expectSearchRows() {
    expect(find.byKey(const Key('palette-open-pin-first')), findsOneWidget);
    expect(find.byKey(const Key('palette-open-pin-second')), findsOneWidget);
    expect(find.byKey(const Key('palette-open-fixture.tool')), findsNothing);
    expect(find.byKey(const Key('palette-open-pin-other-pin')), findsNothing);
  }

  void expectPinActions(String id) {
    expect(
      find.byKey(Key('palette-reveal-pin-$id')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('palette-add-pin-$id')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }

  void expectPinCreated() {
    expect(activations, 0);
    expect(mutations, 1);
    expectPin('new-pin');
    expect(find.byKey(const Key('palette-pin-feedback')), findsOneWidget);
  }

  void expectNoEffects() {
    expect(activations, 0);
    expect(mutations, 0);
  }

  void expectFilterEmpty() {
    expect(find.text('No pins match this tag'), findsOneWidget);
    expect(find.byKey(const Key('empty-board-card')), findsNothing);
  }

  void expectEmptyBoard() {
    expect(find.byKey(const Key('empty-board-card')), findsOneWidget);
    expect(find.text('No pins match this tag'), findsNothing);
  }

  void expectFiltersOpen() {
    expect(find.byKey(const Key('tag-chip-row')), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  void expectAllTags() =>
      expect(container.read(selectedTagProvider), isA<TagAll>());
  void expectNoOverflow() => expect(tester.takeException(), isNull);
  void expectMenu(String label) => expect(find.text(label), findsOneWidget);
}

void main() {
  for (final resize in [true, false]) {
    testWidgets(
      'should leave layout editing when Done is pressed during a ${resize ? 'resize' : 'move'} preview',
      (tester) async {
        final robot = WorkspaceRobot(tester);
        await robot.pump(size: const Size(900, 740));
        await robot.tapKey('workbench-edit');
        await robot.beginPreview(resize: resize);
        await robot.tapKey('workbench-edit');
        robot.expectReadingMode();
      },
    );
  }
  testWidgets(
    'should let the toolbar edit a narrow board and return to reading with Escape',
    (tester) async {
      final robot = WorkspaceRobot(tester);
      await robot.pump(size: const Size(390, 844));
      robot.expectWorkbench(editing: false);
      await robot.tapKey('workbench-edit');
      robot.expectWorkbench(editing: true);
      await robot.press(LogicalKeyboardKey.escape);
      robot.expectWorkbench(editing: false);
      await robot.tapKey('workbench-filter');
      robot.expectFiltersOpen();
      await robot.tapKey('workbench-filter');
      robot.expectWorkbench(editing: false);
    },
  );

  for (final rename in [false, true]) {
    testWidgets(
      'should keep a board ${rename ? "rename" : "creation"} dialog working across a resize',
      (tester) async {
        final robot = WorkspaceRobot(tester);
        await robot.pump(size: const Size(1280, 800));

        await robot.editBoardAcrossResize(rename: rename);

        robot.expectSavedName(rename: rename);
      },
    );
  }
  testWidgets(
    'should keep the board tabs above the grid and compact phone list',
    (tester) async {
      final robot = WorkspaceRobot(tester);
      await robot.pump(size: const Size(1280, 800));
      robot.expectLayout(mobile: false);
      robot.expectBoard('dev');
      await robot.tapKey('board-tab-other');
      robot.expectBoard('other');
      await robot.tapKey('board-tab-dev');
      robot.expectBoard('dev');
      await robot.pump(size: const Size(1279, 800));
      robot.expectLayout(mobile: false);
      robot.expectBoard('dev');
      await robot.pump(size: const Size(800, 800));
      robot.expectLayout(mobile: false);
      await robot.pump(size: const Size(320, 800));
      robot.expectLayout(mobile: true);
    },
  );

  testWidgets(
    'should reveal the active tab at 320 pixels and double-size text',
    (tester) async {
      final robot = WorkspaceRobot(tester);
      await robot.pump(size: const Size(320, 568), scale: 2);
      await robot.switchToSecondBoard();
      robot.expectSecondTabReachable();
      await robot.tapKey('open-palette-btn');
      robot.expectNoOverflow();
    },
  );

  for (final locale in [LocaleDto.en, LocaleDto.ko]) {
    testWidgets(
      'should keep menus accessible with long names and large text in $locale',
      (tester) async {
        final robot = WorkspaceRobot(tester);
        await robot.pump(
          size: const Size(320, 800),
          locale: locale,
          scale: 1.4,
        );
        await robot.tapKey('board-more-actions-btn');
        robot.expectMenu(locale == LocaleDto.ko ? '설정' : 'Settings');
        robot.expectNoOverflow();
      },
    );
  }

  testWidgets(
    'should offer both reveal and pin again when browsing a saved tool',
    (tester) async {
      final robot = WorkspaceRobot(tester);
      await robot.pump(size: const Size(320, 640), locale: LocaleDto.ko);

      await robot.tapKey('open-palette-btn');
      robot.expectPinActions('first');
      await robot.tapKey('palette-add-pin-first');

      robot.expectPinCreated();
      robot.expectNoOverflow();
    },
  );

  for (final keyboard in [false, true]) {
    testWidgets(
      'should reveal the exact current-board pin without running it using ${keyboard ? 'Enter' : 'tap'}',
      (tester) async {
        final robot = WorkspaceRobot(tester);
        await robot.pump(size: const Size(1280, 800));
        await robot.selectHiddenTag();
        robot.expectFilterEmpty();
        await robot.openPinSearch();
        robot.expectSearchRows();
        if (keyboard) {
          await robot.press(LogicalKeyboardKey.arrowDown);
          await robot.press(LogicalKeyboardKey.enter);
        } else {
          await robot.tapKey('palette-open-pin-second');
        }
        robot.expectPin('second');
        robot.expectGridFocus();
        robot.expectBoard('dev');
        robot.expectAllTags();
        robot.expectNoEffects();
      },
    );
  }

  testWidgets(
    'should distinguish a filtered empty board and restore all pins',
    (tester) async {
      final robot = WorkspaceRobot(tester);
      await robot.pump(size: const Size(1280, 800));
      await robot.selectHiddenTag();
      robot.expectFilterEmpty();
      await robot.showAllPins();
      robot.expectAllTags();
      robot.expectLayout(mobile: false);
      await robot.pump(size: const Size(1280, 800), empty: true);
      robot.expectEmptyBoard();
    },
  );
}
