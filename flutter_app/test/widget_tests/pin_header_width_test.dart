import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

import '../test_helpers/pin_header_robot.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader(upegUiFontFamily)
      ..addFont(rootBundle.load('fonts/SUIT-Variable.ttf'));
    await fonts.load();
  });

  for (final light in [false, true]) {
    for (final operation in ['encode', 'decode']) {
      testWidgets(
        'should distinguish Base64 $operation at 168 pixels in ${light ? "light" : "dark"} mode',
        (tester) async {
          final robot = PinHeaderRobot(tester);
          final id = 'convert.base64_$operation';
          final title = 'Base64 $operation';
          await robot.pumpHeader(
            width: 168,
            label: title,
            id: id,
            light: light,
          );

          robot.expectTitleFits(title);
          robot.expectToolkitNotVisible(id);
        },
      );
    }
  }
  for (final name in [
    'Binary → Decimal',
    'Decimal → Binary',
    'Base64 디코딩',
    'Base64 인코딩',
  ]) {
    testWidgets('should show $name in a one-column pin', (tester) async {
      final robot = PinHeaderRobot(tester);
      await robot.pumpHeader(
        width: 166,
        label: name,
        id: 'convert.example',
        showMoveHandle: true,
        onOpen: () {},
      );
      robot.expectTitleFits(name);
    });
  }

  testWidgets('should keep the toolkit in the tooltip of a wider pin', (
    tester,
  ) async {
    final robot = PinHeaderRobot(tester);
    await robot.pumpHeader(
      width: 220,
      label: 'Base64 decode',
      id: 'convert.base64_decode',
    );

    robot.expectTitleFits('Base64 decode');
    robot.expectToolkitNotVisible('convert.base64_decode');
  });

  for (final operation in ['encode', 'decode']) {
    testWidgets(
      'should keep Base64 $operation visible with an open title and move handle',
      (tester) async {
        final robot = PinHeaderRobot(tester);
        await robot.pumpHeader(
          width: 168,
          label: 'Base64 $operation',
          id: 'convert.base64_$operation',
          showMoveHandle: true,
          onOpen: () {},
        );

        robot.expectTitleFits('Base64 $operation');
      },
    );
  }
}
