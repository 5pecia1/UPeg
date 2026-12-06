part of 'palette_overlay_test.dart';

const _discoveryTranslations = <String, Map<LocaleDto, String>>{
  'desktop.tab.add_tool': {LocaleDto.en: '+ pin', LocaleDto.ko: '+ 핀'},
  'palette.pin_named': {
    LocaleDto.en: 'Pin {tool}',
    LocaleDto.ko: '{tool} 핀 추가',
  },
};

void _paletteDiscoveryCases() {
  testWidgets(
    'empty palette prioritizes distinct saved placements over catalogue hits',
    (tester) async {
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'Hex',
          description: '',
          score: 1,
          pinKind: PinKindDto.inline,
        ),
        PaletteHit(
          id: 'convert.base64_decode',
          label: 'Base64',
          description: '',
          score: 0.5,
          pinKind: PinKindDto.inline,
        ),
      ];
      const placements = [
        PlacementDto(
          pinId: 'ordinary',
          toolId: 'num.hex_to_decimal',
          x: 0,
          y: 0,
          w: 1,
          h: 1,
        ),
        PlacementDto(
          pinId: 'preset',
          toolId: 'num.hex_to_decimal',
          x: 1,
          y: 0,
          w: 1,
          h: 1,
          argsPresetJson: '{"hex":"CAFE"}',
        ),
      ];
      PinKey? picked;
      await tester.pumpWidget(
        _harness(
          hits: hits,
          placements: placements,
          currentBoardKey: 'dev',
          onPick: (_) {},
          onPickWithPin: (_, pin) => picked = pin,
          childBuilder: (onPick) => _PaletteDialogButton(onPick: onPick),
        ),
      );
      await tester.tap(find.byKey(const Key('open-palette-dialog')));
      await tester.pumpAndSettle();
      final preset = find.byKey(const ValueKey('palette-pin-preset'));
      final ordinary = find.byKey(const ValueKey('palette-pin-ordinary'));
      final catalogue = find.byKey(
        const ValueKey('palette-hit-convert.base64_decode'),
      );
      expect(
        tester.getTopLeft(preset).dy,
        lessThan(tester.getTopLeft(ordinary).dy),
      );
      expect(
        tester.getTopLeft(ordinary).dy,
        lessThan(tester.getTopLeft(catalogue).dy),
      );
      // The saved input is never copied into the search list.
      expect(find.textContaining('CAFE'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(picked, (BoardKey.parse('dev'), PinId.parse('preset')));
      // Typed queries still match canonical tool entries rather than
      // silently choosing a saved placement.
      await tester.tap(find.byKey(const Key('open-palette-dialog')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'num.hex_to_decimal');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('palette-hit-num.hex_to_decimal')),
        findsOneWidget,
      );
      expect(preset, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(picked, isNull);
    },
  );

  testWidgets(
    'open and pin are separate keyboard and semantic actions on compact screens',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const hit = PaletteHit(
        id: 'num.hex_to_decimal',
        label: 'Hex',
        description: 'Convert hex strings to decimal numbers',
        score: 1,
        pinKind: PinKindDto.inline,
      );
      await tester.pumpWidget(
        _harness(
          hits: const [hit],
          currentBoardKey: 'dev',
          onPick: (_) {},
          childBuilder: (onPick) => _PaletteDialogButton(onPick: onPick),
        ),
      );
      final robot = _PaletteKeyboardRobot(tester);
      await robot.open();
      final open = find.byKey(const Key('palette-open-num.hex_to_decimal'));
      final pin = find.byKey(const Key('palette-add-num.hex_to_decimal'));
      expect(
        tester.getSemantics(open),
        isSemantics(isButton: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(pin),
        isSemantics(isButton: true, hasTapAction: true, label: '+ pin · Hex'),
      );
      await robot.press(LogicalKeyboardKey.tab);
      expect(
        find.ancestor(
          of: find.byElementPredicate(
            (element) => element == FocusManager.instance.primaryFocus?.context,
          ),
          matching: open,
        ),
        findsOneWidget,
      );
      await robot.press(LogicalKeyboardKey.tab);
      expect(
        find.ancestor(
          of: find.byElementPredicate(
            (element) => element == FocusManager.instance.primaryFocus?.context,
          ),
          matching: pin,
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );
}
