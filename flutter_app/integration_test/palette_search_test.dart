/// Integration test — palette search (Cmd-K shortcut).
///
/// When the user types Cmd-K (or Ctrl-K on non-mac), the search palette
/// appears with a focused TextField. The actual filtering logic is
/// covered by widget tests; this test guards the route from key event
/// → overlay mount.
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/app.dart';
import 'package:upeg/src/rust/frb_generated.dart';
import 'package:upeg/src/widgets/palette_overlay.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
  });

  testWidgets('Cmd_K_shortcut_opens_PaletteOverlay', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: UpegApp()));
    await tester.pumpAndSettle(const Duration(seconds: 3));

    final modifier = defaultTargetPlatform == TargetPlatform.macOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    expect(find.byType(PaletteOverlay), findsNothing);
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();

    // A board can already have many editable pins before search opens.
    final palette = find.byType(PaletteOverlay);
    expect(palette, findsOneWidget);
    final query = tester.widget<EditableText>(
      find.descendant(of: palette, matching: find.byType(EditableText)),
    );
    expect(query.focusNode.hasPrimaryFocus, isTrue);
  });
}
