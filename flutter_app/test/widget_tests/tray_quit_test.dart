/// Unit tests for the tray Quit item. The tray has no quit flow of its
/// own: Quit goes through `quitAppProvider`, the pipeline shared with
/// the keyboard shortcut and the window close button. `runAppQuit` is
/// that pipeline's default implementation; it must call FRB `shutdown()`
/// AND close the OS window — two platform-coupled side effects that have
/// to fire together, shutdown first. Inject recording shims so the call
/// order and call set are verifiable without touching `window_manager`
/// / FRB platform channels.
library;

import 'dart:async';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:upeg/src/platform/app_lifecycle.dart';
import 'package:upeg/src/platform/tray.dart';

void main() {
  final binding = _TrayQuitBinding();

  group('defaultCloseWindow', () {
    const windowChannel = MethodChannel('window_manager');
    Completer<void>? hideCompletion;

    setUp(() {
      hideCompletion = null;
      binding.calls.clear();
      binding.exitTypes.clear();
      binding.exitResponse = AppExitResponse.exit;
      binding.exitError = null;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(windowChannel, (
        call,
      ) async {
        binding.calls.add(call.method);
        if (call.method == 'hide') await hideCompletion?.future;
        return call.method != 'isMinimized';
      });
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        windowChannel,
        null,
      );
    });

    test('should request Flutter application exit on Linux', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;

      final hidden = hideCompletion = Completer<void>();
      final closing = defaultCloseWindow();
      await Future<void>.delayed(Duration.zero);
      expect(binding.calls, ['hide']);

      hidden.complete();
      await closing;

      expect(binding.exitTypes, [AppExitType.required]);
      expect(binding.calls, ['hide', 'exit']);
    });

    test('should report a cancelled Linux exit response', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      binding.exitResponse = AppExitResponse.cancel;

      await expectLater(defaultCloseWindow(), throwsStateError);

      expect(binding.calls, ['hide', 'exit', 'isMinimized', 'show']);

      final error = PlatformException(code: 'exit-failed');
      binding.exitError = error;
      binding.calls.clear();

      await expectLater(defaultCloseWindow(), throwsA(same(error)));

      expect(binding.exitTypes, [AppExitType.required, AppExitType.required]);
      expect(binding.calls, ['hide', 'exit', 'isMinimized', 'show']);
    });

    test('should keep the window plugin exit on macOS and Windows', () async {
      for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
        debugDefaultTargetPlatformOverride = platform;
        await defaultCloseWindow();
      }

      expect(binding.calls, ['destroy', 'destroy']);
      expect(binding.exitTypes, isEmpty);
    });
  }, skip: kIsWeb);

  group('dispatchTrayCommand quit', () {
    test('Tray_Quit_runs_the_quitAppProvider_pipeline_exactly_once', () {
      var quitCalls = 0;
      final container = ProviderContainer(
        overrides: [
          quitAppProvider.overrideWithValue(() async {
            quitCalls += 1;
          }),
        ],
      );
      addTearDown(container.dispose);

      dispatchTrayCommand(container, TrayCommand.quit);

      expect(quitCalls, 1);
    });
  });

  group('runAppQuit', () {
    test('Quit_calls_shutdown_and_windowClose_in_order', () async {
      final calls = <String>[];
      await runAppQuit(
        shutdown: () => calls.add('shutdown'),
        closeWindow: () async => calls.add('windowClose'),
      );
      expect(calls, ['shutdown', 'windowClose']);
    });

    test('Quit_has_already_called_shutdown_when_windowClose_fails', () async {
      final calls = <String>[];
      await expectLater(
        runAppQuit(
          shutdown: () => calls.add('shutdown'),
          closeWindow: () async {
            calls.add('windowClose');
            throw Exception('window close blew up');
          },
        ),
        throwsException,
      );
      // shutdown must run before close; even when close throws, the
      // FRB-side instance lock must already be released.
      expect(calls, ['shutdown', 'windowClose']);
    });
  });
}

class _TrayQuitBinding extends AutomatedTestWidgetsFlutterBinding {
  final calls = <String>[];
  final exitTypes = <AppExitType>[];
  AppExitResponse exitResponse = AppExitResponse.exit;
  PlatformException? exitError;

  @override
  Future<AppExitResponse> exitApplication(
    AppExitType exitType, [
    int exitCode = 0,
  ]) async {
    calls.add('exit');
    exitTypes.add(exitType);
    if (exitError case final error?) throw error;
    return exitResponse;
  }
}
