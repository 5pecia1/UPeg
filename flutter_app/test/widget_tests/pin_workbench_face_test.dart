import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/rust/api/tools/input_field.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/copy_to_clipboard_button.dart';
import 'package:upeg/src/widgets/inline/generic_inline_pin_body.dart';

import '../shared/controlled_clipboard_writer.dart';
import '../shared/fake_pin_persistence.dart';
import '../test_helpers/dispatch_stream_fixture.dart';
import '../test_helpers/i18n_test_catalog.dart';
import '../test_helpers/pegboard_selection_overrides.dart';
import '../test_helpers/tool_fixture.dart';

class _PinFaceRobot {
  _PinFaceRobot(this.tester);

  final WidgetTester tester;
  final writer = ControlledClipboardWriter();
  final _field = find.byKey(const Key('field-input'));
  final _copy = find.byKey(inlineCopyResultButtonKey);
  final _display = find.byKey(inlineOutputValueKey('result'));

  Future<void> run({
    required String toolId,
    required Size size,
    required String input,
    required CanonicalOutputValue Function(String) dispatch,
    bool mobile = false,
  }) async {
    final tool = fixtureToolDto(
      id: toolId,
      toolkit: toolId.split('.').first,
      inputFields: const [
        InputFieldDto(
          key: 'input',
          label: 'Input',
          fieldType: InputFieldType.text(),
          required_: true,
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...i18nTestOverrides,
          ...pegboardSelectionOverrides(boardKey: 'dev'),
          ...FakePinPersistence().overrides,
          clipboardWriterProvider.overrideWithValue(writer),
          ...dispatchOverrides(({
            pinKey,
            required toolId,
            required args,
          }) async {
            return CanonicalToolResult(
              ok: true,
              primaryOutputId: 'result',
              outputs: [
                CanonicalOutputEntry(
                  id: 'result',
                  kind: 'result',
                  value: dispatch(args['input']! as String),
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: UpegTheme.lightTheme(),
          home: Scaffold(
            body: SizedBox.fromSize(
              size: size,
              child: GenericInlinePinBody(
                tool: tool,
                pinKey: (BoardKey.parse('dev'), PinId.parse('fixture')),
                compactBoard: mobile,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(_field, input);
    await tester.pump(inlineRunDebounce);
    await tester.pumpAndSettle();
  }

  void expectResultGeometry({required bool mobile}) {
    final field = tester.getRect(_field);
    final result = tester.getRect(_display);
    final copy = tester.getRect(_copy);
    expect(find.text('Q29mZmVl'), findsOneWidget);
    expect(field.height, greaterThanOrEqualTo(40));
    expect(copy.left, greaterThanOrEqualTo(result.right));
    expect(copy.height, greaterThanOrEqualTo(48));
    expect(_copy.hitTestable(), findsOneWidget);
    expectAccessibleCopy();
    if (mobile) {
      expect(field.right, lessThan(result.left));
      expect(result.center.dy, inInclusiveRange(field.top, field.bottom));
    } else {
      expect(field.bottom, lessThan(result.top));
    }
  }

  void expectAccessibleCopy() {
    final semantics = tester.ensureSemantics();
    try {
      expect(
        tester.getSemantics(_copy).getSemanticsData().label,
        'Copy result',
      );
    } finally {
      semantics.dispose();
    }
  }

  Future<void> expectPreviousResultRemainsClear() async {
    await tester.enterText(_field, 'New input');
    await tester.pump();
    final notice = find.byKey(const Key('inline-result-stale'));
    expect(notice, findsOneWidget);
    final scroll = find.ancestor(
      of: notice,
      matching: find.byType(SingleChildScrollView),
    );
    final visible = tester.getRect(scroll);
    final warning = tester.getRect(notice);
    expect(warning.top, greaterThanOrEqualTo(visible.top));
    expect(warning.bottom, lessThanOrEqualTo(visible.bottom));
    expect(_copy.hitTestable(), findsOneWidget);
    await tester.pump(inlineRunDebounce);
    await tester.pumpAndSettle();
  }

  Future<void> expectJsonAndCopy(String formatted) async {
    expectAccessibleCopy();
    final output = tester.widget<Text>(_display);
    final code = output.textSpan! as TextSpan;
    expect(code.toPlainText(), formatted);
    expect(code.children?.any((span) => span.style?.color != null), isTrue);
    expect(output.maxLines, isNull);
    final preview = tester
        .element(_display)
        .findAncestorWidgetOfExactType<SingleChildScrollView>();
    final fieldBeforeScroll = tester.getRect(_field);
    final copyBeforeScroll = tester.getRect(_copy);
    final codeBeforeScroll = tester.getTopLeft(_display).dy;
    await tester.drag(find.byWidget(preview!), const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_display).dy, lessThan(codeBeforeScroll));
    expect(tester.getRect(_field), fieldBeforeScroll);
    expect(tester.getRect(_copy), copyBeforeScroll);
    await tester.tap(_copy);
    await tester.pump();
    expect(writer.writes, [formatted]);
    writer.succeed();
    await tester.pumpAndSettle();
  }
}

void main() {
  for (final mobile in [false, true]) {
    testWidgets(
      'should place Base64 output ${mobile ? 'beside' : 'below'} its input',
      (tester) async {
        final robot = _PinFaceRobot(tester);
        await robot.run(
          toolId: 'convert.base64_encode',
          size: mobile ? const Size(358, 72) : const Size(198, 136),
          input: 'Coffee',
          dispatch: (input) => CanonicalOutputValue.string(
            value: base64Encode(utf8.encode(input)),
          ),
          mobile: mobile,
        );
        robot.expectResultGeometry(mobile: mobile);
        if (mobile) await robot.expectPreviousResultRemainsClear();
      },
    );
  }

  testWidgets(
    'should display and copy multiline JSON without changing numeric tokens',
    (tester) async {
      final numbers = List.generate(24, (i) => i);
      final source =
          '{"large":90071992547409931,"empty":{},"numbers":${jsonEncode(numbers)}}';
      final items = numbers.map((value) => '    $value').join(',\n');
      final formatted =
          '{\n  "large": 90071992547409931,\n  "empty": {},\n  "numbers": [\n$items\n  ]\n}';
      final robot = _PinFaceRobot(tester);
      await robot.run(
        toolId: 'convert.json_format',
        size: const Size(416, 338),
        input: source,
        dispatch: (input) => CanonicalOutputValue.json(value: input),
      );
      await robot.expectJsonAndCopy(formatted);
    },
  );
}
