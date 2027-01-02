import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:upeg/src/state/workbench_palette_provider.dart';
import 'package:upeg/src/theme/workbench_palette.dart';

const _key = 'workbench_palette';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('should use Soda when no recognized choice has been saved', () async {
    SharedPreferences.setMockInitialValues({_key: 'retired_palette'});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(workbenchPaletteProvider), WorkbenchPalette.soda);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString(_key), 'retired_palette');
    expect(container.read(workbenchPaletteProvider), WorkbenchPalette.soda);
  });

  test('should restore the saved choice on startup', () async {
    SharedPreferences.setMockInitialValues({_key: 'berry'});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final restored = Completer<WorkbenchPalette>();
    container.listen(
      workbenchPaletteProvider,
      (_, value) => restored.complete(value),
    );

    expect(await restored.future, WorkbenchPalette.berry);
    expect(container.read(workbenchPaletteProvider), WorkbenchPalette.berry);
  });

  test('should save the latest choice when selected during restore', () async {
    SharedPreferences.setMockInitialValues({_key: 'berry'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(workbenchPaletteProvider.notifier);

    final first = notifier.select(WorkbenchPalette.mint);
    final last = notifier.select(WorkbenchPalette.paper);
    expect(container.read(workbenchPaletteProvider), WorkbenchPalette.paper);
    await Future.wait([first, last]);

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString(_key), 'paper');
    expect(container.read(workbenchPaletteProvider), WorkbenchPalette.paper);
  });
}
