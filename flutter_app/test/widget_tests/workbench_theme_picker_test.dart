import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/rust/api/tweaks.dart';
import 'package:upeg/src/state/accent.dart';
import 'package:upeg/src/state/theme_mode_provider.dart';
import 'package:upeg/src/state/tweaks_provider.dart';
import 'package:upeg/src/state/workbench_palette_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/theme/workbench_palette.dart';
import 'package:upeg/src/widgets/workbench_theme_picker.dart';

import '../test_helpers/i18n_test_catalog_workspace.dart';

const _initialTweaks = TweaksDto(
  theme: 'Light',
  accent: 'Cyan',
  showHoles: false,
  locale: 'Ko',
  localHttpHost: true,
  pinHandleStyle: PinHandleStyleDto.dots,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader(upegUiFontFamily)
      ..addFont(rootBundle.load('fonts/SUIT-Variable.ttf'));
    await fonts.load();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'should render the palette labels with the bundled interface font',
    (tester) async {
      final robot = _ThemePickerRobot(tester);
      await robot.pumpScreen(compact: false);
      robot.expectOfflineLabels();
    },
  );

  testWidgets('should open a compact menu and repaint the same board', (
    tester,
  ) async {
    final robot = _ThemePickerRobot(tester);
    await robot.pumpScreen(compact: true);
    await robot.enterDraft();
    robot.expectMenuClosed();
    robot.expectTriggerFits();

    await robot.openMenu();
    robot.expectMenuOpen();
    await robot.select(WorkbenchPalette.paper);

    robot.expectMenuClosed();
    robot.expectPalette(WorkbenchPalette.paper);
    robot.expectDraftKept();
  });

  testWidgets('should traverse the choices with arrows and dismiss on Escape', (
    tester,
  ) async {
    final robot = _ThemePickerRobot(tester);
    await robot.pumpScreen(compact: true);
    await robot.openMenu();
    robot.expectMenuOpen();
    await robot.sendKey(LogicalKeyboardKey.arrowRight);
    robot.expectPalette(WorkbenchPalette.citrus);
    robot.expectMenuOpen();

    await robot.sendKey(LogicalKeyboardKey.escape);
    robot.expectMenuClosed();
    robot.expectTriggerFocused();
  });

  testWidgets(
    'should keep six choices inline and preserve tweaks when toggling mode',
    (tester) async {
      final robot = _ThemePickerRobot(tester);
      await robot.pumpScreen(compact: false);
      robot.expectInlineChoices();
      robot.expectInlineWidth();

      await robot.select(WorkbenchPalette.mint);
      robot.expectPalette(WorkbenchPalette.mint);
      await robot.switchMode();

      robot.expectDarkModeWithSavedTweaks();
    },
  );
}

class _ThemePickerRobot {
  _ThemePickerRobot(this.tester);

  final WidgetTester tester;
  static const _draft = 'Input typed before selecting a theme';
  late final ProviderContainer container;
  TweaksDto? savedTweaks;

  Finder get _trigger => find.byKey(kWorkbenchThemeTriggerKey);
  Finder get _close => find.byKey(kWorkbenchThemeCloseKey);
  Finder get _mode => find.byKey(kWorkbenchThemeModeKey);
  Finder _choice(WorkbenchPalette palette) =>
      find.byKey(ValueKey<WorkbenchPalette>(palette));

  Future<void> pumpScreen({required bool compact}) async {
    if (compact) {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
    container = ProviderContainer(
      overrides: [
        i18nTranslateOverride.overrideWithValue(
          (key, locale) => workspaceTestCatalog[key]?[locale] ?? key,
        ),
        tweaksLoaderProvider.overrideWithValue(() => _initialTweaks),
        tweaksSaverProvider.overrideWithValue((value) => savedTweaks = value),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            final palette = ref.watch(workbenchPaletteProvider);
            final accent = ref.watch(accentProvider);
            return MaterialApp(
              theme: UpegTheme.forWorkbench(
                palette,
                accent: accent,
                brightness: Brightness.light,
              ),
              darkTheme: UpegTheme.forWorkbench(
                palette,
                accent: accent,
                brightness: Brightness.dark,
              ),
              themeMode: ref.watch(themeModeProvider),
              home: Scaffold(
                body: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    WorkbenchThemePicker(compact: compact),
                    const TextField(),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openMenu() async {
    await tester.tap(_trigger);
    await tester.pumpAndSettle();
  }

  Future<void> select(WorkbenchPalette palette) async {
    await tester.tap(_choice(palette));
    await tester.pumpAndSettle();
  }

  Future<void> sendKey(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> switchMode() async {
    await tester.tap(_mode);
    await tester.pumpAndSettle();
  }

  Future<void> enterDraft() async {
    await tester.enterText(find.byType(TextField), _draft);
    await tester.pumpAndSettle();
  }

  void expectDraftKept() => expect(find.text(_draft), findsOneWidget);

  void expectTriggerFits() =>
      expect(tester.getSize(_trigger).width, lessThanOrEqualTo(110));

  void expectTriggerFocused() {
    final trigger = tester.widget<TextButton>(_trigger);
    expect(trigger.focusNode?.hasFocus, isTrue);
  }

  void expectMenuOpen() {
    expect(_close, findsOneWidget);
    expectInlineChoices();
  }

  void expectMenuClosed() {
    expect(_close, findsNothing);
    expect(_choice(WorkbenchPalette.paper), findsNothing);
  }

  void expectInlineChoices() {
    for (final palette in WorkbenchPalette.values) {
      expect(_choice(palette), findsOneWidget);
    }
    expect(_mode, findsOneWidget);
  }

  void expectOfflineLabels() {
    for (final palette in WorkbenchPalette.values) {
      final text = find.descendant(
        of: _choice(palette),
        matching: find.byType(Text),
      );
      final context = tester.element(text);
      expect(DefaultTextStyle.of(context).style.fontFamily, upegUiFontFamily);
      expect(tester.getSize(_choice(palette)).height, greaterThanOrEqualTo(38));
    }
  }

  void expectInlineWidth() {
    expect(
      tester.getSize(find.byType(WorkbenchThemePicker)).width,
      lessThanOrEqualTo(584),
    );
  }

  void expectPalette(WorkbenchPalette palette) {
    expect(container.read(workbenchPaletteProvider), palette);
    final context = tester.element(find.byType(Scaffold));
    final paint = palette.colors(Theme.of(context).brightness);
    expect(context.upeg.bg, paint.canvas);
    expect(
      context.upeg.accent,
      UpegTheme.accentPaletteColor(Accent.cyan, Theme.of(context).brightness),
    );
  }

  void expectDarkModeWithSavedTweaks() {
    final context = tester.element(find.byType(Scaffold));
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(savedTweaks?.theme, 'Dark');
    expect(savedTweaks?.accent, _initialTweaks.accent);
    expect(savedTweaks?.locale, _initialTweaks.locale);
    expect(savedTweaks?.localHttpHost, _initialTweaks.localHttpHost);
    expect(savedTweaks?.pinHandleStyle, _initialTweaks.pinHandleStyle);
    expect(savedTweaks?.showHoles, _initialTweaks.showHoles);
  }
}
