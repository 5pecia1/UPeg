import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/platform/app_lifecycle.dart';
import 'package:upeg/src/platform/desktop_update.dart';
import 'package:upeg/src/state/desktop_update_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.linux);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test(
    'should persist dismissal by release and retain manual access',
    () async {
      String? saved;
      var checks = 0;
      final container = ProviderContainer(
        overrides: [
          desktopUpdateServiceProvider.overrideWithValue(
            DesktopUpdateService(
              resolveLatest: () async {
                checks++;
                return Uri.parse(
                  'https://github.com/5pecia1/UPeg/releases/tag/v2.0.0',
                );
              },
            ),
          ),
          updateDismissalReaderProvider.overrideWithValue(() async => saved),
          updateDismissalWriterProvider.overrideWithValue((version) async {
            saved = version;
          }),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(desktopUpdateProvider.notifier);
      await notifier.check('1.0.0');
      expect(container.read(desktopUpdateProvider).unread, isTrue);
      await notifier.dismiss();
      expect(saved, '2.0.0');
      expect(container.read(desktopUpdateProvider).unread, isFalse);
      expect(container.read(desktopUpdateProvider).version, '2.0.0');
      await notifier.check('1.0.0');
      expect(checks, 1);
    },
  );

  test(
    'should allow retry after a failed operation and prevent duplicate work',
    () async {
      final gate = Completer<String?>();
      var calls = 0;
      final container = ProviderContainer(
        overrides: [
          desktopUpdateServiceProvider.overrideWithValue(
            DesktopUpdateService(
              platform: TargetPlatform.linux,
              resolveLatest: () async => Uri.parse(
                'https://github.com/5pecia1/UPeg/releases/tag/v2.0.0',
              ),
              nativeUpdate: (_) {
                calls++;
                return calls == 1
                    ? gate.future
                    : Future.value('openedDownloads');
              },
            ),
          ),
          updateDismissalReaderProvider.overrideWithValue(() async => null),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(desktopUpdateProvider.notifier);
      await notifier.check('1.0.0');
      final first = notifier.perform();
      expect(container.read(desktopUpdateProvider).busy, isTrue);
      expect(await notifier.perform(), isNull);
      expect(calls, 1);
      gate.completeError(const DesktopUpdateException('failure'));
      expect(await first, isNull);
      final state = container.read(desktopUpdateProvider);
      expect(state.busy, isFalse);
      expect(state.failed, isTrue);
      expect(state.error, 'failure');
      expect(state.unread, isTrue);
      expect(state.phase, DesktopUpdatePhase.failed);
      expect(await notifier.perform(), DesktopUpdateAction.openedDownloads);
      expect(calls, 2);
    },
  );
  test('uses the native platform message without exception metadata', () async {
    Future<String?> runWithMessage(String? message) async {
      final container = _updateContainer(
        service: DesktopUpdateService(
          resolveLatest: () async => _availableRelease,
          nativeUpdate: (_) async => throw PlatformException(
            code: 'update_failed',
            message: message,
            details: 'runner details',
          ),
        ),
        quit: () async {},
      );
      final notifier = container.read(desktopUpdateProvider.notifier);
      await notifier.check('1.0.0');
      expect(await notifier.perform(), isNull);
      return container.read(desktopUpdateProvider).error;
    }

    expect(
      await runWithMessage('Could not install the Linux update.'),
      'Could not install the Linux update.',
    );
    expect(await runWithMessage('  \n  '), isNull);
    expect(await runWithMessage(null), isNull);
  });
  test(
    'should remain busy through a delayed restart and block duplicates',
    () async {
      final installer = Completer<String?>();
      final quitting = Completer<void>();
      var checks = 0;
      var installs = 0;
      var quits = 0;
      final container = _updateContainer(
        service: DesktopUpdateService(
          resolveLatest: () async {
            checks++;
            return _availableRelease;
          },
          nativeUpdate: (_) {
            installs++;
            return installer.future;
          },
        ),
        quit: () {
          quits++;
          return quitting.future;
        },
      );
      final notifier = container.read(desktopUpdateProvider.notifier);
      await notifier.check('1.0.0');

      final updating = notifier.perform();
      expect(
        container.read(desktopUpdateProvider).phase,
        DesktopUpdatePhase.preparing,
      );
      expect(container.read(desktopUpdateProvider).busy, isTrue);
      expect(await notifier.perform(), isNull);
      await notifier.checkManually();
      expect(checks, 1);
      expect(installs, 1);
      expect(quits, 0);

      installer.complete('installed');
      await Future<void>.delayed(Duration.zero);
      expect(quits, 1);
      expect(
        container.read(desktopUpdateProvider).phase,
        DesktopUpdatePhase.restarting,
      );
      expect(container.read(desktopUpdateProvider).busy, isTrue);
      expect(await notifier.perform(), isNull);
      await notifier.checkManually();
      expect(checks, 1);
      expect(installs, 1);
      expect(quits, 1);

      quitting.complete();
      expect(await updating, DesktopUpdateAction.installed);
      expect(container.read(desktopUpdateProvider).busy, isFalse);
    },
  );

  test('should retry only the restart after quitting fails', () async {
    var installs = 0;
    var quits = 0;
    final container = _updateContainer(
      service: DesktopUpdateService(
        resolveLatest: () async => _availableRelease,
        nativeUpdate: (_) async {
          installs++;
          return 'installed';
        },
      ),
      quit: () async {
        if (++quits == 1) throw StateError('window could not close');
      },
    );
    final notifier = container.read(desktopUpdateProvider.notifier);
    await notifier.check('1.0.0');

    expect(await notifier.perform(), isNull);
    final failed = container.read(desktopUpdateProvider);
    expect(failed.phase, DesktopUpdatePhase.restartFailed);
    expect(failed.busy, isFalse);
    expect(failed.failed, isTrue);
    expect(failed.error, contains('window could not close'));

    expect(await notifier.perform(), DesktopUpdateAction.installed);
    expect(installs, 1);
    expect(quits, 2);
    final state = container.read(desktopUpdateProvider);
    expect(state.busy, isFalse);
    expect(state.failed, isFalse);
    expect(state.error, isNull);
  });

  test(
    'should leave the app open when the native installer opens downloads',
    () async {
      var quits = 0;
      final container = _updateContainer(
        service: DesktopUpdateService(
          resolveLatest: () async => _availableRelease,
          nativeUpdate: (_) async => 'openedDownloads',
        ),
        quit: () async {
          quits++;
        },
      );
      final notifier = container.read(desktopUpdateProvider.notifier);
      await notifier.check('1.0.0');

      expect(await notifier.perform(), DesktopUpdateAction.openedDownloads);
      expect(quits, 0);
      expect(container.read(desktopUpdateProvider).busy, isFalse);
      expect(container.read(desktopUpdateProvider).dismissed, isFalse);
    },
  );

  test(
    'should share a startup check with a manual check and surface a dismissed release',
    () async {
      final gate = Completer<Uri?>();
      var calls = 0;
      final container = ProviderContainer(
        overrides: [
          desktopUpdateServiceProvider.overrideWithValue(
            DesktopUpdateService(
              resolveLatest: () {
                calls++;
                return gate.future;
              },
            ),
          ),
          updateDismissalReaderProvider.overrideWithValue(() async => '2.0.0'),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(desktopUpdateProvider.notifier);
      final startup = notifier.check('1.0.0');
      final manual = notifier.checkManually();
      expect(container.read(desktopUpdateProvider).checking, isTrue);
      await notifier.checkManually();
      expect(calls, 1);
      gate.complete(
        Uri.parse('https://github.com/5pecia1/UPeg/releases/tag/v2.0.0'),
      );
      await Future.wait([startup, manual]);
      final state = container.read(desktopUpdateProvider);
      expect(state.checkStatus, UpdateCheckStatus.available);
      expect(state.unread, isTrue);
      expect(state.checking, isFalse);
    },
  );

  test(
    'should recheck manually and distinguish offline from up to date',
    () async {
      var calls = 0;
      final container = ProviderContainer(
        overrides: [
          desktopUpdateServiceProvider.overrideWithValue(
            DesktopUpdateService(
              resolveLatest: () async {
                calls++;
                if (calls == 2) throw Exception('offline');
                return Uri.parse(
                  'https://github.com/5pecia1/UPeg/releases/tag/v1.0.0',
                );
              },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(desktopUpdateProvider.notifier);
      await notifier.check('1.0.0');
      await notifier.checkManually();
      expect(
        container.read(desktopUpdateProvider).checkStatus,
        UpdateCheckStatus.failed,
      );
      await notifier.checkManually();
      expect(
        container.read(desktopUpdateProvider).checkStatus,
        UpdateCheckStatus.upToDate,
      );
      expect(calls, 3);
    },
  );
  test('should not install while a manual check is in flight', () async {
    final gate = Completer<Uri?>();
    var checks = 0;
    var installs = 0;
    final container = ProviderContainer(
      overrides: [
        desktopUpdateServiceProvider.overrideWithValue(
          DesktopUpdateService(
            resolveLatest: () {
              checks++;
              return checks == 1
                  ? Future.value(
                      Uri.parse(
                        'https://github.com/5pecia1/UPeg/releases/tag/v2.0.0',
                      ),
                    )
                  : gate.future;
            },
            nativeUpdate: (_) async {
              installs++;
              return 'installed';
            },
          ),
        ),
        updateDismissalReaderProvider.overrideWithValue(() async => null),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(desktopUpdateProvider.notifier);
    await notifier.check('1.0.0');
    final manual = notifier.checkManually();
    expect(await notifier.perform(), isNull);
    expect(installs, 0);
    gate.complete(
      Uri.parse('https://github.com/5pecia1/UPeg/releases/tag/v2.0.0'),
    );
    await manual;
  });
}

final _availableRelease = Uri.parse(
  'https://github.com/5pecia1/UPeg/releases/tag/v2.0.0',
);

ProviderContainer _updateContainer({
  required DesktopUpdateService service,
  required QuitAppFn quit,
}) {
  final container = ProviderContainer(
    overrides: [
      desktopUpdateServiceProvider.overrideWithValue(service),
      quitAppProvider.overrideWithValue(quit),
      updateDismissalReaderProvider.overrideWithValue(() async => null),
    ],
  );
  addTearDown(container.dispose);
  return container;
}
