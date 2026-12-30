import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/platform/app_lifecycle.dart';
import 'package:upeg/src/platform/desktop_update.dart';
import 'package:upeg/src/platform/tray.dart';
import 'package:upeg/src/rust/api/i18n.dart';
import 'package:upeg/src/state/desktop_update_provider.dart';
import 'package:upeg/src/state/accent.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/state/locale_provider.dart';
import 'package:upeg/src/widgets/desktop_update_button.dart';

class _UpdateDialogRobot {
  _UpdateDialogRobot(this.tester);
  final WidgetTester tester;
  BuildContext get context => tester.element(find.byType(DesktopUpdateButton));
  Future<void> openFromButton() async {
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
  }

  Future<void> tryOpen() => showDesktopUpdateDialog(context);
  void expectNoDialog() => expect(find.byType(AlertDialog), findsNothing);
  void expectChecking() {
    expect(find.text('desktop.update.checking'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  }

  void expectProgress(String status) {
    expect(find.text(status), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(
      tester.widget<TextButton>(find.byType(TextButton)).onPressed,
      isNull,
    );
    expect(tester.widget<PopScope>(find.byType(PopScope)).canPop, isFalse);
  }

  void expectAmberProgressStyle() {
    final progress = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    final context = tester.element(find.byType(LinearProgressIndicator));
    final colors = Theme.of(context).colorScheme;
    expect(MediaQuery.textScalerOf(context).scale(10), 14);
    expect(progress.value, isNull);
    expect(progress.color, colors.primary);
    expect(progress.backgroundColor, colors.onSurface.withValues(alpha: 0.12));
    expect(progress.color, isNot(progress.backgroundColor));
    expect(progress.minHeight, 6);
  }

  void expectNoProgress() =>
      expect(find.byType(LinearProgressIndicator), findsNothing);

  Future<void> tapLabel(String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
  }

  void expectLabel(String label) => expect(find.text(label), findsOneWidget);

  void expectCurrent() {
    expect(find.text('desktop.update.up_to_date'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  }

  Future<void> close() async {
    await tester.tap(find.text('settings.close'));
    await tester.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets(
    'should prevent stale dialog entry and remain closable if a refresh clears the version',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final first = Completer<Uri?>();
      final second = Completer<Uri?>();
      var checks = 0;
      var installs = 0;
      final container = ProviderContainer(
        overrides: [
          localeProvider.overrideWithValue(LocaleDto.en),
          i18nTranslateOverride.overrideWithValue((key, _) => key),
          i18nTranslateArgsOverride.overrideWithValue(
            (key, _, keys, values) => key,
          ),
          updateDismissalReaderProvider.overrideWithValue(() async => null),
          desktopUpdateServiceProvider.overrideWithValue(
            DesktopUpdateService(
              resolveLatest: () {
                checks++;
                if (checks == 1) {
                  return Future.value(
                    Uri.parse(
                      'https://github.com/5pecia1/UPeg/releases/tag/v2.0.0',
                    ),
                  );
                }
                return checks == 2 ? first.future : second.future;
              },
              nativeUpdate: (_) async {
                installs++;
                return 'installed';
              },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(desktopUpdateProvider.notifier);
      await notifier.check('1.0.0');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: DesktopUpdateButton())),
        ),
      );
      final robot = _UpdateDialogRobot(tester);
      final pending = notifier.checkManually();
      await tester.pump();
      await robot.tryOpen();
      robot.expectNoDialog();
      first.complete(
        Uri.parse('https://github.com/5pecia1/UPeg/releases/tag/v2.0.0'),
      );
      await pending;
      await tester.pump();
      await robot.openFromButton();
      final refresh = notifier.checkManually();
      await tester.pump();
      robot.expectChecking();
      second.complete(
        Uri.parse('https://github.com/5pecia1/UPeg/releases/tag/v1.0.0'),
      );
      await refresh;
      await tester.pumpAndSettle();
      robot.expectCurrent();
      expect(installs, 0);
      await robot.close();
      robot.expectNoDialog();
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'approval runs once, blocks duplicate dialogs, and quits after install',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(400, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final gate = Completer<String?>();
      var calls = 0;
      var quits = 0;
      final quitGate = Completer<void>();
      final container = ProviderContainer(
        overrides: [
          localeProvider.overrideWithValue(LocaleDto.en),
          i18nTranslateOverride.overrideWithValue((key, _) => key),
          i18nTranslateArgsOverride.overrideWithValue(
            (key, _, keys, values) => key,
          ),
          updateDismissalReaderProvider.overrideWithValue(() async => null),
          desktopUpdateServiceProvider.overrideWithValue(
            DesktopUpdateService(
              platform: TargetPlatform.linux,
              resolveLatest: () async => Uri.parse(
                'https://github.com/5pecia1/UPeg/releases/tag/v2.0.0',
              ),
              nativeUpdate: (_) {
                calls++;
                return gate.future;
              },
            ),
          ),
          quitAppProvider.overrideWithValue(() async {
            quits++;
            await quitGate.future;
          }),
        ],
      );
      addTearDown(container.dispose);
      await container.read(desktopUpdateProvider.notifier).check('1.0.0');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: UpegTheme.forAccent(
              Accent.amber,
              brightness: Brightness.light,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.4)),
              child: child!,
            ),
            home: const Scaffold(body: DesktopUpdateButton()),
          ),
        ),
      );
      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();
      final robot = _UpdateDialogRobot(tester);
      robot.expectNoProgress();
      await tester.tap(find.text('desktop.update.approve'));
      await tester.pump();
      expect(calls, 1);
      robot.expectProgress('desktop.update.busy');
      robot.expectAmberProgressStyle();
      final context = tester.element(find.byType(DesktopUpdateButton));
      await showDesktopUpdateDialog(context);
      expect(find.byType(AlertDialog), findsOneWidget);
      gate.complete('installed');
      await tester.pump();
      expect(quits, 1);
      robot.expectProgress('desktop.update.restarting');
      quitGate.complete();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('should allow retry after installation and restart errors', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    var installs = 0;
    var quits = 0;
    final container = ProviderContainer(
      overrides: [
        localeProvider.overrideWithValue(LocaleDto.en),
        i18nTranslateOverride.overrideWithValue((key, _) => key),
        i18nTranslateArgsOverride.overrideWithValue(
          (key, _, keys, values) => key,
        ),
        updateDismissalReaderProvider.overrideWithValue(() async => null),
        desktopUpdateServiceProvider.overrideWithValue(
          DesktopUpdateService(
            platform: TargetPlatform.linux,
            resolveLatest: () async => Uri.parse(
              'https://github.com/5pecia1/UPeg/releases/tag/v2.0.0',
            ),
            nativeUpdate: (_) async {
              installs++;
              if (installs == 1) throw const DesktopUpdateException('offline');
              return 'installed';
            },
          ),
        ),
        quitAppProvider.overrideWithValue(() async {
          quits++;
          if (quits == 1) throw StateError('restart failed');
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(desktopUpdateProvider.notifier).check('1.0.0');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: DesktopUpdateButton())),
      ),
    );
    final robot = _UpdateDialogRobot(tester);
    await robot.openFromButton();
    await robot.tapLabel('desktop.update.approve');
    robot.expectNoProgress();
    robot.expectLabel('desktop.update.failed\n\noffline');
    await robot.tapLabel('desktop.update.approve');
    robot.expectNoProgress();
    robot.expectLabel('desktop.update.retry_restart');
    await robot.tapLabel('desktop.update.retry_restart');
    expect(installs, 2);
    expect(quits, 2);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Later dismisses without download, Windows approval opens page', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    var opens = 0;
    final openGate = Completer<bool>();
    final dismissGate = Completer<void>();
    var dismissCalls = 0;
    String? dismissed;
    final container = ProviderContainer(
      overrides: [
        localeProvider.overrideWithValue(LocaleDto.en),
        i18nTranslateOverride.overrideWithValue((key, _) => key),
        i18nTranslateArgsOverride.overrideWithValue(
          (key, _, keys, values) => key,
        ),
        updateDismissalReaderProvider.overrideWithValue(() async => null),
        updateDismissalWriterProvider.overrideWithValue((value) async {
          dismissed = value;
          dismissCalls++;
          await dismissGate.future;
        }),
        desktopUpdateServiceProvider.overrideWithValue(
          DesktopUpdateService(
            platform: TargetPlatform.windows,
            resolveLatest: () async => Uri.parse(
              'https://github.com/5pecia1/UPeg/releases/tag/v2.0.0',
            ),
            openUrl: (_) async {
              opens++;
              return openGate.future;
            },
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(desktopUpdateProvider.notifier).check('1.0.0');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: DesktopUpdateButton())),
      ),
    );
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('desktop.update.later'));
    await tester.pumpAndSettle();
    expect(dismissed, '2.0.0');
    expect(opens, 0);
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('desktop.update.open_download'));
    await tester.pump();
    final robot = _UpdateDialogRobot(tester);
    robot.expectProgress('desktop.update.opening');
    await showDesktopUpdateDialog(robot.context);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(opens, 1);
    openGate.complete(true);
    await tester.pumpAndSettle();
    robot.expectNoDialog();
    expect(dismissCalls, 2);
    expect(opens, 1);
    dismissGate.complete();
    await tester.pump();
    debugDefaultTargetPlatformOverride = null;
  });

  test('tray keeps tool unread and adds update menu dynamically', () {
    expect(trayHasUnread(toolResults: true, update: false), isTrue);
    expect(trayHasUnread(toolResults: false, update: false), isFalse);
    expect(
      buildTrayMenu().items!.where((item) => item.key == 'open_update'),
      isEmpty,
    );
    expect(
      buildTrayMenu(
        updateLabel: 'Update',
      ).items!.where((item) => item.key == 'open_update'),
      hasLength(1),
    );
  });
}
