import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/platform/file_picker_bridge.dart';
import 'package:upeg/src/state/cli_install_provider.dart';
import 'package:upeg/src/rust/api/boot.dart';
import 'package:upeg/src/widgets/cli_install_panel.dart';
import '../shared/fake_cli_install.dart';
import '../shared/fake_image_file_bridge.dart';
import '../test_helpers/i18n_test_catalog.dart';

class _RetryService extends FakeCliInstall {
  _RetryService({this.field = 'cli_prepare'}) : super(available: false);
  final String field;
  int prepares = 0;
  @override
  Future<CliInstallPlan> prepare() async {
    prepares++;
    if (prepares == 1) {
      throw FrbError.validation(field: field, reason: 'offline');
    }
    return super.prepare();
  }
}

class _StatusRetryService extends FakeCliInstall {
  _StatusRetryService() : super(available: false);
  int attempts = 0;
  @override
  Future<CliInstallStatus> status([String? selectedPath]) async {
    attempts++;
    if (attempts == 1) throw StateError('status failed');
    return super.status(selectedPath);
  }
}

class _InstallRetryService extends FakeCliInstall {
  _InstallRetryService(this.field) : super(available: false);
  final String field;
  int prepares = 0;
  @override
  Future<CliInstallPlan> prepare() async {
    prepares++;
    return super.prepare();
  }

  @override
  Future<CliInstallStatus> install(CliInstallPlan plan) async {
    installs++;
    throw FrbError.validation(field: field, reason: 'offline');
  }
}

class _PathPicker extends FakeImageFileBridge {
  _PathPicker(this.pick);

  Future<String?> Function() pick;

  @override
  Future<String?> pickOpenPath() => pick();
}

class CliPanelRobot {
  CliPanelRobot(this.tester);
  final WidgetTester tester;
  Future<void> open(FakeCliInstall service, {FilePickerBridge? picker}) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...i18nTestOverrides,
          cliInstallServiceProvider.overrideWithValue(service),
          if (picker != null)
            filePickerBridgeProvider.overrideWithValue(picker),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(children: [CliInstallPanel(), CliInstallPanel()]),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> prepare() async {
    await tester.ensureVisible(find.byKey(CliInstallKeys.prepare).first);
    await tester.tap(find.byKey(CliInstallKeys.prepare).first);
    await tester.pumpAndSettle();
  }

  Future<void> approve() async {
    await tester.ensureVisible(find.byKey(CliInstallKeys.approve).first);
    await tester.tap(find.byKey(CliInstallKeys.approve).first);
    await tester.pump();
  }

  void expectPlansVisible() {
    expect(find.byKey(CliInstallKeys.approve), findsNWidgets(2));
    expect(find.textContaining('1.0 MiB'), findsNWidgets(2));
  }

  void expectUnsupported() {
    expect(find.text('cli.unsupported'), findsNWidgets(2));
    expect(find.byKey(CliInstallKeys.prepare), findsNothing);
    expect(
      find.text(
        'https://github.com/5pecia1/UPeg/blob/main/docs/guides/installation.md',
      ),
      findsNWidgets(2),
    );
  }

  void expectBusyAndOneInstall(FakeCliInstall service) {
    expect(service.installs, 1);
    expect(find.byKey(CliInstallKeys.approve), findsNothing);
    expect(find.byKey(CliInstallKeys.cancel), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  }

  Future<void> keyboardCanReachControls() async {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNotNull);
  }
}

void main() {
  for (final field in ['cli_prepare', 'cli_download', 'cli_install']) {
    testWidgets('$field retries metadata before approval', (tester) async {
      final service = _RetryService(field: field);
      final robot = CliPanelRobot(tester);
      await robot.open(service);
      await robot.prepare();
      expect(service.prepares, 1);
      expect(
        find.descendant(
          of: find.byKey(CliInstallKeys.prepare),
          matching: find.text('cli.retry'),
        ),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: find.byKey(CliInstallKeys.refresh),
          matching: find.text('cli.refresh'),
        ),
        findsNWidgets(2),
      );
      await robot.prepare();
      expect(service.prepares, 2);
      expect(service.installs, 0);
      robot.expectPlansVisible();
    });
  }
  testWidgets('status failure retries status lookup', (tester) async {
    final service = _StatusRetryService();
    final robot = CliPanelRobot(tester);
    await robot.open(service);
    expect(find.byKey(CliInstallKeys.prepare), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(CliInstallKeys.refresh),
        matching: find.text('cli.retry'),
      ),
      findsNWidgets(2),
    );
    await tester.tap(find.byKey(CliInstallKeys.refresh).first);
    await tester.pumpAndSettle();
    expect(service.attempts, 2);
    expect(find.byKey(CliInstallKeys.prepare), findsNWidgets(2));
    expect(service.installs, 0);
  });
  for (final field in ['cli_download', 'cli_install']) {
    testWidgets('$field failure requires fresh approval', (tester) async {
      final service = _InstallRetryService(field);
      final robot = CliPanelRobot(tester);
      await robot.open(service);
      await robot.prepare();
      await robot.approve();
      await tester.pumpAndSettle();
      expect(service.installs, 1);
      expect(
        find.descendant(
          of: find.byKey(CliInstallKeys.prepare),
          matching: find.text('cli.retry'),
        ),
        findsNWidgets(2),
      );
      await robot.prepare();
      expect(service.prepares, 2);
      expect(service.installs, 1);
      robot.expectPlansVisible();
    });
  }
  for (final initiallyAvailable in [false, true]) {
    testWidgets(
      'reopening refreshes automatic CLI state from $initiallyAvailable',
      (tester) async {
        final service = FakeCliInstall(available: initiallyAvailable);
        final container = ProviderContainer(
          overrides: [
            ...i18nTestOverrides,
            cliInstallServiceProvider.overrideWithValue(service),
          ],
        );
        addTearDown(container.dispose);
        Widget screen(bool open) => UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: open ? const CliInstallPanel() : const SizedBox(),
              ),
            ),
          ),
        );
        await tester.pumpWidget(screen(true));
        await tester.pumpAndSettle();
        expect(
          container.read(cliInstallProvider).status?.path != null,
          initiallyAvailable,
        );
        await tester.pumpWidget(screen(false));
        service.available = !initiallyAvailable;
        await tester.pumpWidget(screen(true));
        await tester.pumpAndSettle();
        expect(
          container.read(cliInstallProvider).status?.path != null,
          !initiallyAvailable,
        );
      },
    );
  }
  testWidgets(
    'should share the approval and block duplicate requests on a narrow screen',
    (tester) async {
      final service = FakeCliInstall(available: false);
      final robot = CliPanelRobot(tester);
      await robot.open(service);
      await robot.keyboardCanReachControls();
      await robot.prepare();
      robot.expectPlansVisible();
      await robot.approve();
      robot.expectBusyAndOneInstall(service);
      service.completed.complete(await service.status());
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'should show the installation guide when the platform is unsupported',
    (tester) async {
      final robot = CliPanelRobot(tester);
      await robot.open(
        FakeCliInstall(available: false, reason: CliStatusReason.unsupported),
      );
      robot.expectUnsupported();
    },
  );
  testWidgets('file picker failure has its own message and retry clears it', (
    tester,
  ) async {
    var attempt = 0;
    final picker = _PathPicker(() async {
      attempt++;
      if (attempt == 1) throw StateError('picker unavailable');
      if (attempt == 2) return null;
      return '/chosen/upeg';
    });
    final robot = CliPanelRobot(tester);
    await robot.open(FakeCliInstall(available: false), picker: picker);

    await tester.tap(find.byKey(CliInstallKeys.browse).first);
    await tester.pumpAndSettle();
    expect(find.text('Could not select files.'), findsOneWidget);
    expect(find.text('cli.copy_error'), findsNothing);

    await tester.tap(find.byKey(CliInstallKeys.browse).first);
    await tester.pumpAndSettle();
    expect(find.text('Could not select files.'), findsNothing);

    await tester.tap(find.byKey(CliInstallKeys.browse).first);
    await tester.pumpAndSettle();
    expect(find.text('Could not select files.'), findsNothing);
  });

  testWidgets('cancelling file picker does not show a failure', (tester) async {
    final robot = CliPanelRobot(tester);
    await robot.open(
      FakeCliInstall(available: false),
      picker: _PathPicker(() async => null),
    );

    await tester.tap(find.byKey(CliInstallKeys.browse).first);
    await tester.pumpAndSettle();
    expect(find.text('Could not select files.'), findsNothing);
    expect(find.text('cli.copy_error'), findsNothing);
  });
}
