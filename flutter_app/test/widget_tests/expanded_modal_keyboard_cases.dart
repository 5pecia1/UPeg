part of 'expanded_modal_page_test.dart';

void _keyboardCases() {
  for (final tool in [_fixtureTool, _hexTool]) {
    testWidgets('${tool.id} Run is a named disabled then enabled button', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          _harness(
            tool: tool,
            dispatch: ({required toolId, required args}) => _emptySuccess,
          ),
        );
        await tester.pump();
        final run = find.byType(FilledButton);
        expect(run, findsOneWidget);
        final disabled = tester.getSemantics(run).getSemanticsData();
        expect(disabled.label, contains('Run'));
        expect(disabled.flagsCollection.isButton, isTrue);
        expect(disabled.flagsCollection.isEnabled, Tristate.isFalse);
        final field = tester.widget<EditableText>(
          find.byType(EditableText).first,
        );
        expect(
          tester.getSemantics(find.byWidget(field)).label,
          isNot(contains('Run')),
        );
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '0xff',
            selection: TextSelection.collapsed(offset: 4),
          ),
        );
        await tester.pump();
        final enabled = tester.getSemantics(run).getSemanticsData();
        expect(enabled.label, contains('Run'));
        expect(enabled.flagsCollection.isButton, isTrue);
        expect(enabled.flagsCollection.isEnabled, Tristate.isTrue);
      } finally {
        semantics.dispose();
      }
    });
    testWidgets('${tool.id} keyboard-first run and exact copy', (tester) async {
      final writer = _RecordingClipboardWriter();
      var runs = 0;
      await tester.pumpWidget(
        _harness(
          tool: tool,
          clipboardWriter: writer,
          dispatch: ({required toolId, required args}) {
            runs++;
            return _textSuccess(' exact output ');
          },
        ),
      );
      await tester.pump();
      final field = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(field.focusNode.hasPrimaryFocus, isTrue);
      // Type into the already-focused field without tapping.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '0xff',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f1);
      await tester.pumpAndSettle();
      expect(runs, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pump();
      expect(writer.text, ' exact output ');
    });
    testWidgets('${tool.id} Tab and Enter activate the Run button', (
      tester,
    ) async {
      var runs = 0;
      await tester.pumpWidget(
        _harness(
          tool: tool,
          dispatch: ({required toolId, required args}) {
            runs++;
            return _emptySuccess;
          },
        ),
      );
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '0xff',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(primaryFocusIsEditableText(), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(runs, 1);
    });
    testWidgets('${tool.id} composition prevents run and close', (
      tester,
    ) async {
      var runs = 0;
      await tester.pumpWidget(
        _harness(
          tool: tool,
          dispatch: ({required toolId, required args}) {
            runs++;
            return _emptySuccess;
          },
        ),
      );
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ff',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await tester.pump();
      for (final key in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.f1,
        LogicalKeyboardKey.escape,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(runs, 0);
        expect(find.byType(ExpandedModalPage), findsOneWidget);
      }
    });
  }

  testWidgets('Tool info opens via keyboard, Escape returns focus', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(dispatch: ({required toolId, required args}) => _emptySuccess),
    );
    await tester.pump();
    expect(find.text('invoker: function'), findsNothing);
    // Empty input disables Run, so Tab moves directly to Tool info.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final info = tester.widget<TextButton>(
      find.byKey(const Key('expanded-modal-tool-info-btn')),
    );
    expect(info.focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('invoker: function'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(info.focusNode!.hasPrimaryFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('invoker: function'), findsNothing);
    expect(info.focusNode!.hasPrimaryFocus, isTrue);
    expect(find.byType(ExpandedModalPage), findsOneWidget);
  });
  testWidgets(
    'should show the child share link when opening a public nested search hit',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          dispatch: ({required toolId, required args}) => _emptySuccess,
          tools: [_fixtureTool, _hexTool],
          paletteHits: [_paletteHitFor(_hexTool)],
          publicToolUrl: (id) => id == _hexTool.id
              ? 'https://upeg.5pecia1.dev/tools/num/hex-to-decimal/'
              : null,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CopyToolLinkButton), findsNothing);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('palette-hit-num.hex_to_decimal')),
      );
      await tester.pumpAndSettle();

      final link = tester.widget<CopyToolLinkButton>(
        find.byType(CopyToolLinkButton),
      );
      expect(link.toolId, _hexTool.id);
    },
  );
}
