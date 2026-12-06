import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/rust/api/i18n.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/rust/api/tools/input_field.dart';
import 'package:upeg/src/state/locale_provider.dart';
import 'package:upeg/src/widgets/expanded_modal/generic_form.dart';
import 'package:upeg/src/widgets/expanded_modal/localized_fields.dart';
import '../test_helpers/fake_keyboard_resolver.dart';
import '../test_helpers/i18n_test_catalog.dart';

final _locale = StateProvider<LocaleDto>((ref) => LocaleDto.en);
const _tool = ToolDto(
  id: 'fixture.translations',
  toolkit: 'fixture',
  label: 'Original title',
  description: 'Original description',
  tags: [],
  inputFields: [
    InputFieldDto(
      key: 'input_key',
      label: 'Original input',
      fieldType: InputFieldType.text(),
      required_: false,
    ),
  ],
  outputFields: [
    OutputFieldDto(
      key: 'output_key',
      label: 'Original output',
      description: 'Original output help',
      fieldType: OutputFieldType.text(),
    ),
  ],
  pinKind: PinKindDto.inline,
  invoker: InvokerDto.function,
  pegboardUnits: PegboardUnitsDto.u1,
  source: SourceDto.userInput(),
  requiresApproval: false,
  approvalSurfaces: [],
  effect: ToolEffectDto.unknown,
  translations: ToolTranslationsDto(
    ko: ToolTranslationDto(
      inputs: {
        'input_key': ToolFieldTranslationDto(
          label: '입력',
          description: '입력 도움말',
        ),
      },
      outputs: {'output_key': ToolFieldTranslationDto(label: '출력')},
    ),
  ),
);

class _Robot {
  _Robot(this.tester);
  final WidgetTester tester;
  void visible(String value) => expect(find.text(value), findsOneWidget);
  void absent(String value) => expect(find.text(value), findsNothing);
  Future<void> enter(String value) =>
      tester.enterText(find.byType(TextField), value);
}

void main() {
  testWidgets(
    'should update field presentation while retaining keys and values when locale changes',
    (tester) async {
      final controller = GenericFormController();
      final container = ProviderContainer(
        overrides: [
          ...i18nTestOverrides,
          fakeKeyboardResolverOverride,
          localeProvider.overrideWith((ref) => ref.watch(_locale)),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  final output = localizedOutputFields(
                    ref,
                    _tool,
                    _tool.outputFields,
                  ).single;
                  return Column(
                    children: [
                      GenericFormWidget(
                        tool: _tool,
                        controller: controller,
                        onValidationChanged: (_) {},
                      ),
                      Text(output.label),
                      Text(output.description!),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
      final robot = _Robot(tester);
      await tester.pump();
      robot.visible('Original input');
      robot.visible('Original output');
      await robot.enter('hello');
      container.read(_locale.notifier).state = LocaleDto.ko;
      await tester.pump();
      robot.visible('입력');
      robot.visible('입력 도움말');
      robot.visible('출력');
      robot.visible('Original output help');
      robot.absent('Original input');
      expect(controller.snapshot().toJsonObject(), {'input_key': 'hello'});
    },
  );
}
