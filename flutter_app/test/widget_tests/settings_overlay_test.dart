/// Widget tests for [showSettingsOverlay].
///
/// Settings modal shell contract:
/// title strip + a close button that dismisses the dialog. The
/// underlying [TweaksForm] is tested separately — we only care that the
/// modal shell renders + the close button pops the route.
library;

import 'dart:async';
import 'dart:ui' show PointerDeviceKind, SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../shared/fake_image_file_bridge.dart';
import '../test_helpers/popup_page_harness.dart';
import 'package:flutter/foundation.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/pages/popup_page.dart';
import 'package:upeg/src/platform/desktop_update.dart';
import 'package:upeg/src/platform/app_lifecycle.dart';
import 'package:upeg/src/platform/file_picker_bridge.dart';
import 'package:upeg/src/rust/api/i18n.dart' show LocaleDto;
import 'package:upeg/src/rust/api/palette.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/rust/api/tweaks.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/desktop_update_provider.dart';
import 'package:upeg/src/state/diagnostics_provider.dart';
import 'package:upeg/src/state/project_context_provider.dart';
import 'package:upeg/src/state/tweaks_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/desktop_app_commands.dart';
import 'package:upeg/src/widgets/notification_results_dialog.dart';
import 'package:upeg/src/widgets/settings_overlay.dart';
import 'package:upeg/src/widgets/tweaks_form.dart';

class _FakeProjectApi implements ProjectContextApi {
  const _FakeProjectApi();

  @override
  Future<ProjectOpenResult> open(
    String root,
    Map<String, ProjectToolChoice> choices,
  ) => throw UnimplementedError();

  @override
  Future<ProjectDefinition?> current() async => null;

  @override
  Future<ProjectDefinition> validateRoot(String root) =>
      throw UnimplementedError();

  @override
  Future<ProjectActivation> activate(String root) => throw UnimplementedError();

  @override
  Future<ProjectActivation> setToolChoice({
    required String root,
    required String toolId,
    required ProjectToolChoice choice,
  }) => throw UnimplementedError();

  @override
  Future<void> close() => throw UnimplementedError();
}

class _DelayedProjectApi extends _FakeProjectApi {
  _DelayedProjectApi();
  final Completer<ProjectOpenResult> pending = Completer<ProjectOpenResult>();
  @override
  Future<ProjectOpenResult> open(
    String root,
    Map<String, ProjectToolChoice> choices,
  ) => pending.future;
}

class _DelayedDirectoryPicker extends FakeImageFileBridge {
  final Completer<String?> pending = Completer<String?>();
  @override
  Future<String?> pickDirectoryPath({String dialogTitle = 'Pick a folder'}) =>
      pending.future;
}

class _FakeDiagnosticsApi implements DiagnosticsApi {
  final List<DiagnosticSummary> items = [];

  @override
  Future<List<DiagnosticSummary>> list({required int limit}) async =>
      items.take(limit).toList();

  @override
  Future<DiagnosticReport?> show(String id) => throw UnimplementedError();

  @override
  Future<String> export(String id, {required bool debug}) =>
      throw UnimplementedError();
}

const TweaksDto _defaultDto = TweaksDto(
  theme: 'Dark',
  accent: 'Green',
  showHoles: true,
  locale: 'En',
  localHttpHost: false,
);

const Map<String, Map<LocaleDto, String>> _fakeCatalog = {
  'settings.title': {LocaleDto.en: 'settings', LocaleDto.ko: '설정'},
  'settings.close': {LocaleDto.en: 'close', LocaleDto.ko: '닫기'},
  'settings.section.theme': {LocaleDto.en: 'theme', LocaleDto.ko: '테마'},
  'settings.section.layout': {LocaleDto.en: 'layout', LocaleDto.ko: '레이아웃'},
  'settings.section.language': {LocaleDto.en: 'language', LocaleDto.ko: '언어'},
  'settings.radio.mode': {LocaleDto.en: 'mode', LocaleDto.ko: '모드'},
  'settings.radio.accent': {LocaleDto.en: 'accent', LocaleDto.ko: '강조색'},
  'settings.radio.locale': {LocaleDto.en: 'locale', LocaleDto.ko: '언어'},
  'settings.radio.pin_handle': {LocaleDto.en: 'handle', LocaleDto.ko: '손잡이'},
  'settings.pin_handle.peg': {LocaleDto.en: 'Peg', LocaleDto.ko: '페그'},
  'settings.pin_handle.dots': {LocaleDto.en: '6 dots', LocaleDto.ko: '점 6개'},
  'settings.toggle.peg_holes': {
    LocaleDto.en: 'peg holes',
    LocaleDto.ko: '페그 구멍',
  },
  'settings.toggle.on': {LocaleDto.en: 'on', LocaleDto.ko: '켬'},
  'settings.toggle.off': {LocaleDto.en: 'off', LocaleDto.ko: '끔'},
  'settings.section.host': {LocaleDto.en: 'host', LocaleDto.ko: '호스트'},
  'settings.toggle.local_http_host': {
    LocaleDto.en: 'local HTTP host',
    LocaleDto.ko: '로컬 HTTP host',
  },
  'settings.toggle.local_http_host_help': {
    LocaleDto.en: 'serve the REST/MCP host from this app; restart to apply',
    LocaleDto.ko: '이 앱이 REST/MCP host가 된다. 적용하려면 재시작한다',
  },
  // BackupSection mounts inside TweaksForm — the buttons must resolve
  // to short labels or the key-as-marker fallback overflows the row.
  'settings.backup.export': {LocaleDto.en: 'export', LocaleDto.ko: '보내기'},
  'settings.backup.import': {LocaleDto.en: 'import', LocaleDto.ko: '가져오기'},
};

String _fakeTranslate(String key, LocaleDto locale) {
  return _fakeCatalog[key]?[locale] ?? key;
}

String _fakeTranslateArgs(
  String key,
  LocaleDto locale,
  List<String> argKeys,
  List<String> argVals,
) {
  // The Services section's loaded-count uses `{n}`; the parity test
  // doesn't care about the exact substitution, so a trivial template
  // returns the key (no widget assertion depends on the rendered text
  // here — only on the toggle / buttons).
  var out = _fakeCatalog[key]?[locale] ?? key;
  for (var i = 0; i < argKeys.length; i++) {
    out = out.replaceAll('{${argKeys[i]}}', argVals[i]);
  }
  return out;
}

Widget _hostHarness({
  TweaksDto initial = _defaultDto,
  void Function(TweaksDto value)? onSave,
  DiagnosticsApi? diagnosticsApi,
  ProjectContextApi? projectApi,
  FilePickerBridge? picker,
  Widget? home,
  DesktopUpdateService? updateService,
  Future<String?> Function()? dismissedUpdate,
  Future<void> Function()? quitApp,
  Future<void> Function(String)? dismissWriter,
}) {
  return ProviderScope(
    overrides: [
      ...basePopupOverrides(),
      if (quitApp != null) quitAppProvider.overrideWithValue(quitApp),
      if (dismissWriter != null)
        updateDismissalWriterProvider.overrideWithValue(dismissWriter),
      if (updateService != null)
        desktopUpdateServiceProvider.overrideWithValue(updateService),
      if (dismissedUpdate != null)
        updateDismissalReaderProvider.overrideWithValue(dismissedUpdate),
      boardsLoaderProvider.overrideWith(
        (ref) =>
            () => const <BoardDto>[],
      ),
      toolsLoaderProvider.overrideWith(
        (ref) =>
            () => const <ToolDto>[],
      ),
      paletteSearcherProvider.overrideWith(
        (ref) =>
            (_) => const <PaletteHit>[],
      ),
      tweaksLoaderProvider.overrideWith(
        (ref) =>
            () => initial,
      ),
      tweaksSaverProvider.overrideWith(
        (ref) =>
            (TweaksDto value) => onSave?.call(value),
      ),
      supportedLocalesProvider.overrideWith(
        (ref) =>
            () => const <String>['En', 'Ko'],
      ),
      supportedThemesProvider.overrideWith(
        (ref) =>
            () => const <String>['Dark', 'Light'],
      ),
      supportedAccentsProvider.overrideWith(
        (ref) =>
            () => const <String>['Green', 'Amber'],
      ),
      i18nTranslateOverride.overrideWithValue(_fakeTranslate),
      i18nTranslateArgsOverride.overrideWithValue(_fakeTranslateArgs),
      // The status bar reads this — the FRB-defaulted version would
      // crash because the dylib never loads in widget tests.
      projectContextApiProvider.overrideWithValue(
        projectApi ?? const _FakeProjectApi(),
      ),
      if (picker != null) filePickerBridgeProvider.overrideWithValue(picker),
      diagnosticsApiProvider.overrideWithValue(
        diagnosticsApi ?? _FakeDiagnosticsApi(),
      ),
    ],
    child: MaterialApp(
      navigatorKey: notificationResultsNavigatorKey,
      builder: (context, child) => DesktopAppCommands(child: child!),
      theme: UpegTheme.darkTheme(),
      home:
          home ??
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const Key('open-settings-btn'),
                  onPressed: () => showSettingsOverlay(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
    ),
  );
}

class _UpdateSettingsRobot {
  _UpdateSettingsRobot(this.tester);
  final WidgetTester tester;
  Finder get check => find.text('desktop.update.check');
  Future<void> open({String button = 'desktop.update.check'}) async {
    await tester.tap(find.byKey(const Key('open-settings-btn')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(button));
    await tester.pumpAndSettle();
  }

  Future<void> tapCheck() async {
    await tester.tap(check);
    await tester.pump();
  }

  Future<void> tap(String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
  }

  Future<void> tapDialog(String label) async {
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text(label)),
    );
    await tester.pump();
  }

  void expectProgress() {
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  }

  void expectVisible(String key) => expect(find.text(key), findsOneWidget);
  void expectAbsent(String key) => expect(find.text(key), findsNothing);
  void expectCheckingIndicator() =>
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
  void expectNoCheckingIndicator() =>
      expect(find.byType(CircularProgressIndicator), findsNothing);
}

class _CloseSemanticsRobot {
  _CloseSemanticsRobot(this.tester);
  final WidgetTester tester;

  Future<void> openAndExpect(String label) async {
    await tester.tap(find.byKey(const Key('open-settings-btn')));
    await tester.pumpAndSettle();
    final close = find.byKey(const Key('settings-close-btn'));
    final data = tester.getSemantics(close).getSemanticsData();
    expect(data.label, label);
    expect(data.tooltip, isEmpty);
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(find.bySemanticsLabel(label), findsOneWidget);
    expect(find.byTooltip(label), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(close));
    await tester.pumpAndSettle();
    expect(find.text(label), findsOneWidget);
    await mouse.removePointer();
  }
}

void main() {
  group('showSettingsOverlay', () {
    for (final locale in ['En', 'Ko']) {
      testWidgets(
        'should expose one labeled close button when locale is $locale',
        (tester) async {
          final semantics = tester.ensureSemantics();
          try {
            await tester.pumpWidget(
              _hostHarness(
                initial: TweaksDto(
                  theme: 'Dark',
                  accent: 'Green',
                  showHoles: true,
                  locale: locale,
                  localHttpHost: false,
                ),
              ),
            );
            await tester.pumpAndSettle();
            await _CloseSemanticsRobot(
              tester,
            ).openAndExpect(locale == 'En' ? 'close' : '닫기');
          } finally {
            semantics.dispose();
          }
        },
      );
    }
    testWidgets(
      'should not open update dialog after settings is closed during check',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final gate = Completer<Uri?>();
        var calls = 0;
        final service = DesktopUpdateService(
          resolveLatest: () {
            calls++;
            return calls == 1
                ? Future.value(
                    Uri.parse(
                      'https://github.com/5pecia1/UPeg/releases/tag/v1.0.0',
                    ),
                  )
                : gate.future;
          },
        );
        await tester.pumpWidget(_hostHarness(updateService: service));
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('open-settings-btn'))),
        );
        await container.read(desktopUpdateProvider.notifier).check('1.0.0');
        final robot = _UpdateSettingsRobot(tester);
        await robot.open();
        await robot.tapCheck();
        await tester.tap(find.byKey(const Key('settings-close-btn')));
        await tester.pumpAndSettle();
        gate.complete(
          Uri.parse('https://github.com/5pecia1/UPeg/releases/tag/v2.0.0'),
        );
        await tester.pumpAndSettle();
        robot.expectAbsent('desktop.update.approve');
        expect(container.read(desktopUpdateProvider).version, '2.0.0');
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets('should hide manual update setting on unsupported platforms', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.pumpWidget(_hostHarness());
      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();
      _UpdateSettingsRobot(tester).expectAbsent('desktop.update.check');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('should open approval for a newer version without installing', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      var installs = 0;
      final service = DesktopUpdateService(
        resolveLatest: () async {
          return Uri.parse(
            'https://github.com/5pecia1/UPeg/releases/tag/v2.0.0',
          );
        },
        nativeUpdate: (_) async {
          installs++;
          return 'installed';
        },
      );
      await tester.pumpWidget(
        _hostHarness(
          updateService: service,
          dismissedUpdate: () async => '2.0.0',
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('open-settings-btn'))),
      );
      await container.read(desktopUpdateProvider.notifier).check('1.0.0');
      expect(container.read(desktopUpdateProvider).dismissed, isTrue);
      final robot = _UpdateSettingsRobot(tester);
      await robot.open();
      await robot.tapCheck();
      await tester.pumpAndSettle();
      robot.expectVisible('desktop.update.approve');
      robot.expectVisible('desktop.update.later');
      expect(installs, 0);
      Navigator.of(tester.element(find.text('desktop.update.later'))).pop();
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('should reopen restart failure from settings', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final installGate = Completer<String?>();
      var installations = 0;
      var quits = 0;
      final service = DesktopUpdateService(
        platform: TargetPlatform.macOS,
        resolveLatest: () async =>
            Uri.parse('https://github.com/5pecia1/UPeg/releases/tag/v2.0.0'),
        nativeUpdate: (_) {
          installations++;
          return installGate.future;
        },
      );
      await tester.pumpWidget(
        _hostHarness(
          updateService: service,
          dismissedUpdate: () async => null,
          dismissWriter: (_) async {},
          quitApp: () async {
            quits++;
            throw StateError('restart failed');
          },
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('open-settings-btn'))),
      );
      await container.read(desktopUpdateProvider.notifier).check('1.0.0');
      final robot = _UpdateSettingsRobot(tester);
      await robot.open();
      await robot.tapCheck();
      await tester.pumpAndSettle();
      robot.expectVisible('desktop.update.approve');
      await robot.tap('desktop.update.approve');
      robot.expectVisible('desktop.update.busy');
      robot.expectProgress();
      expect(installations, 1);
      installGate.complete('installed');
      await tester.pumpAndSettle();
      robot.expectVisible(
        'desktop.update.restart_failed\n\nBad state: restart failed',
      );
      expect(quits, 1);
      await robot.tap('desktop.update.later');
      await tester.pumpAndSettle();
      robot.expectVisible('desktop.update.restart_failed');
      robot.expectAbsent('desktop.update.available');
      robot.expectVisible('desktop.update.retry_restart');
      await robot.tap('desktop.update.retry_restart');
      await tester.pumpAndSettle();
      robot.expectVisible(
        'desktop.update.restart_failed\n\nBad state: restart failed',
      );
      await robot.tapDialog('desktop.update.retry_restart');
      await tester.pumpAndSettle();
      expect(installations, 1);
      expect(quits, 2);
      await robot.tap('desktop.update.later');
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('should show manual check progress and retry after failure', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final gate = Completer<Uri?>();
      var calls = 0;
      final service = DesktopUpdateService(
        resolveLatest: () {
          calls++;
          if (calls == 1) {
            return Future.value(
              Uri.parse('https://github.com/5pecia1/UPeg/releases/tag/v1.0.0'),
            );
          }
          if (calls == 2) return gate.future;
          return Future.value(
            Uri.parse('https://github.com/5pecia1/UPeg/releases/tag/v1.0.0'),
          );
        },
      );
      await tester.pumpWidget(_hostHarness(updateService: service));
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('open-settings-btn'))),
      );
      await container.read(desktopUpdateProvider.notifier).check('1.0.0');
      final robot = _UpdateSettingsRobot(tester);
      await robot.open();
      robot.expectVisible('desktop.update.installed');
      await robot.tapCheck();
      robot.expectVisible('desktop.update.checking');
      robot.expectCheckingIndicator();
      gate.completeError(Exception('offline'));
      await tester.pumpAndSettle();
      robot.expectAbsent('desktop.update.checking');
      robot.expectNoCheckingIndicator();
      robot.expectVisible('desktop.update.check_failed');
      await robot.tapCheck();
      await tester.pumpAndSettle();
      robot.expectAbsent('desktop.update.check_failed');
      robot.expectVisible('desktop.update.up_to_date');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('desktop shortcut and native menu open one settings dialog', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.pumpWidget(_hostHarness());
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('SETTINGS'), findsOneWidget);
      final data = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('settings'),
      );
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'upeg/app_commands',
        data,
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.text('SETTINGS'), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings-close-btn')));
      await tester.pumpAndSettle();
      expect(find.text('SETTINGS'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('macOS settings accepts Command and rejects Control', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await tester.pumpWidget(_hostHarness());
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('SETTINGS'), findsNothing);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(find.text('SETTINGS'), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings-close-btn')));
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('popup search and focus survive settings over an editable', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await tester.pumpWidget(_hostHarness(home: const PopupPage()));
      await tester.pumpAndSettle();
      final search = find.byKey(const Key('popup-search-field'));
      await tester.enterText(search, 'question?');
      await tester.tap(search);
      final originalFocus = FocusManager.instance.primaryFocus;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('SETTINGS'), findsOneWidget);
      final workEnvironment = find.byKey(
        const Key('settings-work-environment'),
      );
      await tester.ensureVisible(workEnvironment);
      await tester.tap(workEnvironment);
      await tester.pumpAndSettle();
      final path = find.byKey(const Key('project-context-root-input'));
      await tester.ensureVisible(path);
      await tester.tap(path);
      await tester.enterText(path, '/tmp/a,b');
      expect(tester.widget<TextField>(path).controller?.text, '/tmp/a,b');
      await tester.tap(find.byKey(const Key('settings-close-btn')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller?.text, 'question?');
      expect(FocusManager.instance.primaryFocus, originalFocus);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('settings unlocks after a project open completes', (
      tester,
    ) async {
      final api = _DelayedProjectApi();
      await tester.pumpWidget(_hostHarness(projectApi: api));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('settings-close-btn'))),
      );
      final opening = container
          .read(projectContextProvider.notifier)
          .open('/project', {});
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('settings-close-btn')))
            .onPressed,
        isNull,
      );
      api.pending.complete(
        const ProjectNeedsChoices(
          ProjectDefinition(
            root: '/project',
            name: 'Test',
            boardCount: 0,
            toolkits: [],
          ),
        ),
      );
      await opening;
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('settings-close-btn')))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const Key('settings-close-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-close-btn')), findsNothing);
    });

    testWidgets(
      'pending directory picker does not lock settings and late failure is handled',
      (tester) async {
        final picker = _DelayedDirectoryPicker();
        await tester.pumpWidget(_hostHarness(picker: picker));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('open-settings-btn')));
        await tester.pumpAndSettle();
        final workSection = find.byKey(const Key('settings-work-environment'));
        await tester.ensureVisible(workSection);
        await tester.pumpAndSettle();
        await tester.tap(workSection);
        await tester.pumpAndSettle();
        final browse = find.byKey(const Key('project-context-browse'));
        await tester.ensureVisible(browse);
        await tester.pumpAndSettle();
        await tester.tap(browse);
        await tester.pump();
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('settings-close-btn')))
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.byKey(const Key('settings-close-btn')));
        await tester.pumpAndSettle();
        picker.pending.completeError(StateError('picker failed'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('settings-close-btn')), findsNothing);
      },
    );

    testWidgets(
      'settings cannot close during a pending project change and unlocks on error',
      (tester) async {
        final api = _DelayedProjectApi();
        await tester.pumpWidget(_hostHarness(projectApi: api));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('open-settings-btn')));
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('settings-close-btn'))),
        );
        final opening = container
            .read(projectContextProvider.notifier)
            .open('/project', {});
        final failure = expectLater(opening, throwsStateError);
        await tester.pump();
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('settings-close-btn')))
              .onPressed,
          isNull,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(const Key('settings-close-btn')), findsOneWidget);
        await tester.tapAt(const Offset(5, 5));
        await tester.pump();
        expect(find.byKey(const Key('settings-close-btn')), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.byKey(const Key('settings-close-btn')), findsOneWidget);
        api.pending.completeError(StateError('open failed'));
        await failure;
        await tester.pump();
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('settings-close-btn')))
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.byKey(const Key('settings-close-btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings-close-btn')), findsNothing);
      },
    );

    testWidgets('settingsOverlay_renders_the_title_and_close_button', (
      tester,
    ) async {
      await tester.pumpWidget(_hostHarness());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();

      expect(find.text('SETTINGS'), findsOneWidget);
      expect(find.byKey(const Key('settings-close-btn')), findsOneWidget);
      expect(find.byTooltip('close'), findsOneWidget);
    });

    // Equivalent coverage migrated from the retired `settings_page_test`
    // (the orphaned `SettingsPage` was deleted): the production settings
    // surface is this overlay, so the form-body render assertion lives
    // here now.
    testWidgets('settingsOverlay_renders_the_TweaksForm', (tester) async {
      await tester.pumpWidget(_hostHarness());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();

      expect(find.byType(TweaksForm), findsOneWidget);
    });

    testWidgets('SettingsOverlay_shows_a_Korean_title_when_locale_is_Ko', (
      tester,
    ) async {
      const koDto = TweaksDto(
        theme: 'Dark',
        accent: 'Green',
        showHoles: true,
        locale: 'Ko',
        localHttpHost: false,
      );
      await tester.pumpWidget(_hostHarness(initial: koDto));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();

      // EN catalog 'settings' would have rendered 'SETTINGS' upper-cased;
      // KO catalog returns '설정' (Hangul has no case form).
      expect(find.text('SETTINGS'), findsNothing);
      expect(find.text('설정'), findsOneWidget);
      expect(find.byTooltip('닫기'), findsOneWidget);
    });

    testWidgets(
      'settingsOverlay_close_button_dismisses_the_modal_without_a_transition',
      (tester) async {
        await tester.pumpWidget(_hostHarness());
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open-settings-btn')));
        await tester.pump();
        expect(find.text('SETTINGS'), findsOneWidget);

        await tester.tap(find.byKey(const Key('settings-close-btn')));
        await tester.pump();

        expect(find.text('SETTINGS'), findsNothing);
      },
    );

    testWidgets('SettingsOverlay_dismisses_the_modal_with_the_q_key', (
      tester,
    ) async {
      await tester.pumpWidget(_hostHarness());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();
      expect(find.text('SETTINGS'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.pumpAndSettle();

      expect(find.text('SETTINGS'), findsNothing);
    });

    testWidgets('SettingsOverlay_consumes_path_slash_in_the_project_field', (
      tester,
    ) async {
      await tester.pumpWidget(_hostHarness());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();

      final workEnvironment = find.byKey(
        const Key('settings-work-environment'),
      );
      await tester.ensureVisible(workEnvironment);
      await tester.tap(workEnvironment);
      await tester.pumpAndSettle();
      final projectPath = find.byKey(const Key('project-context-root-input'));
      await tester.ensureVisible(projectPath);
      await tester.tap(projectPath);
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.pumpAndSettle();

      // The fake settings resolver maps `/` to Close. A focused editable
      // must consume it, as absolute project paths begin with this character.
      expect(find.byKey(const Key('settings-close-btn')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('project-context-root-input')),
        '/tmp/project',
      );
      final input = tester.widget<TextField>(
        find.byKey(const Key('project-context-root-input')),
      );
      expect(input.controller?.text, '/tmp/project');
      final priorFocus = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNot(priorFocus));
      expect(input.controller?.text, '/tmp/project');
      await tester.ensureVisible(workEnvironment);
      await tester.tap(workEnvironment);
      await tester.pumpAndSettle();
      await tester.ensureVisible(workEnvironment);
      await tester.tap(workEnvironment);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('project-context-root-input')),
            )
            .controller
            ?.text,
        '/tmp/project',
      );
    });

    testWidgets('SettingsOverlay_refreshes_recent_reports_when_reopened', (
      tester,
    ) async {
      final api = _FakeDiagnosticsApi();
      await tester.pumpWidget(_hostHarness(diagnosticsApi: api));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('diagnostic-d-2')), findsNothing);

      await tester.tap(find.byKey(const Key('settings-close-btn')));
      await tester.pumpAndSettle();
      api.items.add(
        const DiagnosticSummary(
          id: 'd-2',
          runId: 'run-2',
          occurredAtMs: 2,
          source: 'app',
          errorCode: 'APP_FAILED',
          errorMessage: 'after first open',
          status: 'failed',
        ),
      );

      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();
      final workEnvironment = find.byKey(
        const Key('settings-work-environment'),
      );
      await tester.ensureVisible(workEnvironment);
      await tester.tap(workEnvironment);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('diagnostic-d-2')), findsOneWidget);
    });

    testWidgets('SettingsOverlay_moves_focus_with_j_and_k', (tester) async {
      await tester.pumpWidget(_hostHarness());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();

      final themeContext = tester.element(
        find.byKey(const Key('tweaks-theme-radio-focus')),
      );
      final accentContext = tester.element(
        find.byKey(const Key('tweaks-accent-radio-focus')),
      );
      Focus.of(themeContext).requestFocus();
      await tester.pump();
      expect(Focus.of(themeContext).hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump();

      expect(Focus.of(accentContext).hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pump();

      expect(Focus.of(themeContext).hasPrimaryFocus, isTrue);
    });

    testWidgets('SettingsOverlay_changes_the_focused_setting_with_l_and_h', (
      tester,
    ) async {
      final saved = <TweaksDto>[];
      await tester.pumpWidget(_hostHarness(onSave: saved.add));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-settings-btn')));
      await tester.pumpAndSettle();

      final themeContext = tester.element(
        find.byKey(const Key('tweaks-theme-radio-focus')),
      );
      Focus.of(themeContext).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pumpAndSettle();

      expect(saved.last.theme, 'Light');
      expect(find.text('Light'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.pumpAndSettle();

      expect(saved.last.theme, 'Dark');
      expect(find.text('Dark'), findsOneWidget);
    });
  });
}
