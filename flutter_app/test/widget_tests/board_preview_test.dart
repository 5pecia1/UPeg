import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_tabs.dart';
import 'package:upeg/src/widgets/board_tabs/board_preview.dart';

import '../test_helpers/fake_keyboard_resolver.dart';
import '../test_helpers/i18n_test_catalog.dart';
import '../test_helpers/pegboard_selection_overrides.dart';

void main() {
  testWidgets('should fetch an unfiltered preview only for the hovered tab', (
    tester,
  ) async {
    final calls = <LayoutQuery>[];
    final boards = List.generate(
      50,
      (i) => BoardDto(key: 'board$i', title: 'Board $i'),
    );
    const placement = PlacementDto(
      pinId: 'secret',
      toolId: 'tool',
      x: 1,
      y: 2,
      w: 2,
      h: 1,
      argsPresetJson: '{"value":"private"}',
    );
    final container = ProviderContainer(
      overrides: [
        ...pegboardSelectionOverrides(boardKey: 'board0'),
        ...i18nTestOverrides,
        fakeKeyboardResolverOverride,
        boardsLoaderProvider.overrideWithValue(() => boards),
        layoutLoaderProvider.overrideWithValue((query) {
          calls.add(query);
          return LayoutSnapshotDto(
            boardKey: query.boardKey.value,
            boardCols: 6,
            placements: const [placement],
          );
        }),
      ],
    );
    addTearDown(container.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 700);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: UpegTheme.darkTheme(),
          home: Scaffold(
            body: BoardTabs(
              onOpenToolDirectory: () {},
              onOpenPalette: () {},
              onOpenSettings: () {},
              workspace: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.byType(BoardPreview), findsNothing);
    tester.view.physicalSize = const Size(1400, 700);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('board-tab-board0'))),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(calls.length, lessThan(boards.length));
    expect(calls.every((q) => q.tagForFrb == null), isTrue);
    final painter = tester
        .widgetList<CustomPaint>(
          find.descendant(
            of: find.byType(BoardPreview).first,
            matching: find.byType(CustomPaint),
          ),
        )
        .map((w) => w.painter)
        .whereType<BoardPreviewPainter>()
        .single;
    expect(painter.snapshot!.placements.single, placement);
    expect(find.textContaining('private'), findsNothing);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    container
        .read(currentBoardKeyProvider.notifier)
        .select(BoardKey.parse('board49'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('board-tab-board49')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
