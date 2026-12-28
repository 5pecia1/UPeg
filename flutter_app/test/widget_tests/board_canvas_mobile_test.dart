import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/capability.dart';
import 'package:upeg/src/rust/api/palette.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/pin_activation.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/capability_provider.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/palette_provider.dart';
import 'package:upeg/src/state/pin_provider.dart' show PinKey;
import 'package:upeg/src/widgets/board_canvas.dart';
import 'package:upeg/src/widgets/board_canvas/resize_affordance.dart';
import 'package:upeg/src/widgets/pin.dart';
import 'package:upeg/src/widgets/pin_color_dialog.dart';

import '../test_helpers/board_canvas_harness.dart';
import '../test_helpers/board_page_harness.dart';
import '../test_helpers/fake_keyboard_resolver.dart';
import '../test_helpers/i18n_test_catalog.dart';
import '../test_helpers/tool_fixture.dart';

const _mobileSnapshot = LayoutSnapshotDto(
  boardKey: 'dev',
  boardCols: 6,
  placements: [
    PlacementDto(
      toolId: 'fixture.first',
      pinId: 'fixture.first',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
    ),
    PlacementDto(
      toolId: 'fixture.second',
      pinId: 'fixture.second',
      x: 5,
      y: 0,
      w: 1,
      h: 1,
    ),
    PlacementDto(
      toolId: 'fixture.last',
      pinId: 'fixture.last',
      x: 2,
      y: 12,
      w: 1,
      h: 1,
    ),
  ],
);

const _embedHit = PaletteHit(
  id: 'fixture.embed',
  label: 'Fixture Embed',
  description: '',
  score: 1,
  pinKind: PinKindDto.embed,
);
const _lastPinId = 'fixture.second';
const _lastPinColor = '#336699';
const _paletteButton = Key('open-palette-btn');
const _paletteQuery = Key('palette-query-field');
const _lastPalettePin = ValueKey('palette-pin-$_lastPinId');

LayoutSnapshotDto _mixedHeightSnapshot({required bool tallFirstRows}) =>
    LayoutSnapshotDto(
      boardKey: 'dev',
      boardCols: 6,
      placements: [
        _mobileSnapshot.placements.first,
        for (var index = 1; index < 30; index++)
          PlacementDto(
            toolId: 'fixture.row$index',
            pinId: 'fixture.row$index',
            x: 0,
            y: index * 5,
            w: 1,
            h: index == 1 && tallFirstRows
                ? 5
                : (index < 5 ? 1 : 2 + index % 3),
          ),
        // Right of the first pin in stored coordinates, but last in this list.
        const PlacementDto(
          toolId: 'fixture.embed',
          pinId: _lastPinId,
          x: 5,
          y: 0,
          w: 1,
          h: 1,
          color: _lastPinColor,
        ),
      ],
    );

class _MobileFocusRobot extends BoardKeyboardRobot {
  _MobileFocusRobot(super.tester);

  Finder get list => find.byKey(boardCanvasMobileListKey);

  Finder row(String id) =>
      find.byKey(ValueKey<PinKey>((BoardKey.parse('dev'), PinId.parse(id))));

  ScrollPosition get _position => tester
      .state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)).first,
      )
      .position;

  double get offset => _position.pixels;

  Future<void> pumpPage({
    String? focusedPin,
    bool tallFirstRows = false,
  }) async {
    tester.view.physicalSize = const Size(500, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      boardPageHarness(
        focusedToolId: focusedPin,
        layoutLoader: (_) => _mixedHeightSnapshot(tallFirstRows: tallFirstRows),
        tools: [
          fixtureToolDto(
            id: _embedHit.id,
            label: _embedHit.label,
            pinKind: PinKindDto.embed,
          ),
        ],
        resolveEmbed: ({required toolId, required args}) => null,
        pinActivation: ({required toolId, required argsJson}) =>
            PinActivationDto.openEmbed(toolId: toolId.value),
        resolver: fakeKeyboardResolver,
        extraOverrides: [
          paletteSearcherProvider.overrideWithValue((_) => [_embedHit]),
          toolCapabilityFnProvider.overrideWithValue(
            (_) => const DispatchCapabilityDto.supported(),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectUnmounted(String id) => expect(row(id), findsNothing);

  void expectFullyVisible(String id) {
    final viewport = tester.getRect(list);
    final target = tester.getRect(row(id));
    expect(target.top, greaterThanOrEqualTo(viewport.top));
    expect(target.bottom, lessThanOrEqualTo(viewport.bottom));
  }

  void expectFocused(String id) => expect(
    ProviderScope.containerOf(
      tester.element(list),
      listen: false,
    ).read(focusedPinProvider),
    PinId.parse(id),
  );

  void expectStationaryAt(double originalOffset) =>
      expect(offset, originalOffset);

  Future<void> tapRow(String id) async {
    await tester.tap(row(id));
    await tester.pumpAndSettle();
  }

  Future<void> longPressVisibleBody(String id) async {
    final viewport = tester.getRect(list);
    final target = tester.getRect(row(id));
    await tester.longPressAt(viewport.intersect(target).center);
    await tester.pumpAndSettle();
  }

  Future<void> scrollWithinTallRow() async {
    _position.jumpTo(420);
    await tester.pumpAndSettle();
  }

  Future<void> wheelToStart() async {
    tester.binding.handlePointerEvent(
      PointerScrollEvent(
        position: tester.getCenter(list),
        scrollDelta: Offset(0, -offset),
      ),
    );
    await tester.pumpAndSettle();
    expectStationaryAt(0);
  }

  Future<void> selectLastPalettePin() async {
    expectVisible(_paletteQuery, true);
    expectVisible(_lastPalettePin, true);
    await press(LogicalKeyboardKey.enter);
    expectVisible(_paletteQuery, false);
  }

  Future<void> expectLastPinMenuWorks() async {
    await chord(LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.f10);
    expectVisible(pinContextEditColorKey, true);
    await tester.tap(find.byKey(pinContextEditColorKey));
    await tester.pumpAndSettle();
    expectVisible(pinColorDialogKey, true);
    expect(
      tester.widget<PinColorDialog>(find.byType(PinColorDialog)).initialColor,
      _lastPinColor,
    );
  }
}

void main() {
  group('BoardCanvas mobile presentation', () {
    testWidgets('renders pins as full-width rows without desktop drag chrome', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: boardCanvasHarness(snapshot: _mobileSnapshot),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(boardCanvasMobileListKey), findsOneWidget);
      expect(find.byKey(boardCanvasHorizontalScrollbarKey), findsNothing);
      expect(find.byType(Pin), findsNWidgets(3));
      expect(find.byType(ResizeHandle), findsNothing);
      for (final pin in find.byType(Pin).evaluate()) {
        expect(tester.getSize(find.byWidget(pin.widget)).width, lessThan(390));
      }
    });

    testWidgets('reveals the focused row in the vertical list', (tester) async {
      tester.view.physicalSize = const Size(390, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: boardCanvasHarness(snapshot: _mobileSnapshot),
        ),
      );
      await tester.pumpAndSettle();
      final robot = _MobileFocusRobot(tester);
      expect(robot.offset, 0);

      final container = ProviderScope.containerOf(
        tester.element(find.byKey(boardCanvasMobileListKey)),
        listen: false,
      );
      container
          .read(focusedPinProvider.notifier)
          .focus(PinId.parse('fixture.last'));
      await tester.pumpAndSettle();

      expect(robot.offset, greaterThan(0));
      expect(
        tester
            .getTopLeft(
              find.byKey(
                ValueKey<PinKey>((
                  BoardKey.parse('dev'),
                  PinId.parse('fixture.last'),
                )),
              ),
            )
            .dy,
        greaterThanOrEqualTo(0),
      );
    });

    testWidgets('reveals an uncached mixed-height row on ArrowRight', (
      tester,
    ) async {
      final robot = _MobileFocusRobot(tester);
      await robot.pumpPage(focusedPin: 'fixture.first');
      robot.expectUnmounted('fixture.second');

      await robot.press(LogicalKeyboardKey.arrowRight);

      robot.expectFocused('fixture.second');
      robot.expectFullyVisible('fixture.second');
    });

    testWidgets('keeps a visible row stationary when tapped', (tester) async {
      final robot = _MobileFocusRobot(tester);
      await robot.pumpPage();
      robot.expectFullyVisible('fixture.first');
      final offset = robot.offset;

      await robot.tapRow('fixture.first');

      robot.expectFocused('fixture.first');
      robot.expectStationaryAt(offset);
    });

    testWidgets(
      'toolbar palette hands keyboard focus to the selected pin board',
      (tester) async {
        final robot = _MobileFocusRobot(tester);
        await robot.pumpPage();
        robot.expectUnmounted(_lastPinId);
        await robot.tabToControl(_paletteButton);
        await robot.press(LogicalKeyboardKey.enter);

        await robot.selectLastPalettePin();

        robot.expectFocused(_lastPinId);
        robot.expectFullyVisible(_lastPinId);
        robot.expectGridFocus(true);
        await robot.expectLastPinMenuWorks();
      },
    );

    testWidgets(
      'keyboard palette reveals a reselected pin after scrolling away',
      (tester) async {
        final robot = _MobileFocusRobot(tester);
        await robot.pumpPage(focusedPin: 'fixture.first');
        await robot.press(LogicalKeyboardKey.arrowRight);
        robot.expectFullyVisible(_lastPinId);
        await robot.wheelToStart();
        robot.expectUnmounted(_lastPinId);
        robot.expectFocused(_lastPinId);
        robot.expectGridFocus(true);
        await robot.chord(
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.keyK,
        );

        await robot.selectLastPalettePin();

        robot.expectFullyVisible(_lastPinId);
        robot.expectGridFocus(true);
        await robot.expectLastPinMenuWorks();
      },
    );

    testWidgets('keeps a tall pin stationary when opening its context menu', (
      tester,
    ) async {
      final robot = _MobileFocusRobot(tester);
      await robot.pumpPage(tallFirstRows: true);
      await robot.scrollWithinTallRow();
      final offset = robot.offset;

      await robot.longPressVisibleBody('fixture.row1');

      robot.expectFocused('fixture.row1');
      robot.expectVisible(pinContextEditColorKey, true);
      robot.expectStationaryAt(offset);
      await robot.press(LogicalKeyboardKey.escape);
      await robot.press(LogicalKeyboardKey.contextMenu);
      robot.expectVisible(pinContextEditColorKey, true);
      robot.expectStationaryAt(offset);
    });

    testWidgets('offers the canonical grid for mobile layout editing', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: boardCanvasHarness(snapshot: _mobileSnapshot),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('board-canvas-mobile-edit-button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(boardCanvasMobileListKey), findsNothing);
      expect(find.byKey(boardCanvasHorizontalScrollbarKey), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('board-canvas-mobile-list-button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(boardCanvasMobileListKey), findsOneWidget);
    });
  });
}
