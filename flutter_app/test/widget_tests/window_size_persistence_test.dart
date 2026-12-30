@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:upeg/src/state/inline_draft_provider.dart';
import 'package:upeg/src/state/window_mode_provider.dart';
import 'package:upeg/src/platform/app_exit_listener.dart';
import 'package:upeg/src/widgets/window_mode_applier.dart';

const _preferenceKey = 'desktop_full_window_size';
const _windowChannel = MethodChannel('window_manager');

void main() {
  testWidgets('should restore the stored size when starting in full mode', (
    tester,
  ) async {
    final window = _WindowSizeRobot(tester);

    await window.store(const Size(1120, 730));
    await window.start();

    window.expectSize(const Size(1120, 730));
  });

  testWidgets('should remember the final resize when switching to popup', (
    tester,
  ) async {
    final window = _WindowSizeRobot(tester);
    await window.start();

    await window.resize(const Size(1050, 650));
    await window.setMode(WindowMode.popup);
    window.expectSize(const Size(400, 500));
    await window.resize(const Size(450, 550));
    await tester.pump(const Duration(milliseconds: 200));
    await window.setMode(WindowMode.full);

    window.expectSize(const Size(1050, 650));
    await window.expectStored(const Size(1050, 650));
  });

  testWidgets(
    'should finish in the requested mode when a native resize is delayed',
    (tester) async {
      final window = _WindowSizeRobot(tester);
      final applying = Completer<void>();
      await window.store(const Size(1120, 730));
      window.suspendNextSizeChange(applying.future);
      await window.start();

      await window.setMode(WindowMode.popup);
      applying.complete();
      await tester.pump();

      window.expectSize(const Size(400, 500));
      await window.expectStored(const Size(1120, 730));
    },
  );

  testWidgets('should save the size when a resize finishes', (tester) async {
    final window = _WindowSizeRobot(tester);
    await window.start();

    await window.resize(const Size(1040, 660));
    await window.expectStored(null);
    await window.emitWindowEvent('resized');
    await tester.pump();

    await window.expectStored(const Size(1040, 660));
  });

  testWidgets('should save continuous resize events after a pause', (
    tester,
  ) async {
    final window = _WindowSizeRobot(tester);
    await window.start();

    await window.resize(const Size(1040, 660));
    await tester.pump(const Duration(milliseconds: 100));
    await window.resize(const Size(1080, 670));
    await tester.pump(const Duration(milliseconds: 100));
    await window.expectStored(null);
    await tester.pump(const Duration(milliseconds: 100));

    await window.expectStored(const Size(1080, 670));
  });

  testWidgets('should flush a pending resize when the OS requests exit', (
    tester,
  ) async {
    final window = _WindowSizeRobot(tester);
    await window.start();

    await window.resize(const Size(1100, 640));
    await window.expectStored(null);
    await tester.binding.handleRequestAppExit();

    await window.expectStored(const Size(1100, 640));
  });

  testWidgets('should remember a normal resize immediately before maximizing', (
    tester,
  ) async {
    final window = _WindowSizeRobot(tester);
    await window.store(const Size(1137, 758));
    await window.start();

    await window.resize(const Size(1450, 847));
    await tester.pump(const Duration(milliseconds: 60));
    await window.expectStored(const Size(1137, 758));
    window.activeState = 'isMaximized';
    await window.emitWindowEvent('maximize');
    await window.resize(const Size(1580, 970));
    await tester.binding.handleRequestAppExit();

    await window.expectStored(const Size(1450, 847));
  });

  for (final state in ['isMaximized', 'isFullScreen', 'isMinimized']) {
    testWidgets('should preserve the stored size when $state', (tester) async {
      final window = _WindowSizeRobot(tester);
      await window.store(const Size(1100, 640));
      await window.start();

      window.activeState = state;
      await window.resize(const Size(1580, 970));
      await tester.pump(const Duration(milliseconds: 200));

      await window.expectStored(const Size(1100, 640));
    });
  }

  testWidgets(
    'should use Linux display sizes directly on scaled displays',
    (tester) async {
      final window = _WindowSizeRobot(tester);
      await window.store(const Size(1400, 860));
      tester.view.display.devicePixelRatio = 2;

      await window.start();

      window.expectSize(const Size(1400, 860));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'should keep the original size when the saved window is clamped',
    (tester) async {
      final window = _WindowSizeRobot(tester);
      await window.store(const Size(1500, 900));
      tester.view.display.devicePixelRatio = 2;

      await window.start();
      window.expectSize(const Size(800, 500));
      await window.emitWindowEvent('resize');
      await tester.pump(const Duration(milliseconds: 200));
      await window.expectStored(const Size(1500, 900));

      tester.view.display.devicePixelRatio = 1;
      await window.setMode(WindowMode.popup);
      await window.setMode(WindowMode.full);
      window.expectSize(const Size(1500, 900));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('should use the default size when preferences are corrupt', (
    tester,
  ) async {
    final window = _WindowSizeRobot(tester);
    await SharedPreferencesAsync().setString(
      _preferenceKey,
      '{"width":0,"height":650}',
    );
    tester.view.display.devicePixelRatio = 2;

    await window.start();

    window.expectSize(const Size(1280, 800));
  });

  testWidgets('should use the default size when preferences are unavailable', (
    tester,
  ) async {
    final window = _WindowSizeRobot(tester);
    SharedPreferencesAsyncPlatform.instance = null;

    await window.start();
    window.expectSize(const Size(1280, 800));
    await window.resize(const Size(1050, 650));
    await window.setMode(WindowMode.popup);
    await window.setMode(WindowMode.full);
    window.expectSize(const Size(1050, 650));
  });
}

class _WindowSizeRobot {
  _WindowSizeRobot(this.tester) {
    final previousPreferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    tester.view.display
      ..size = const Size(1600, 1000)
      ..devicePixelRatio = 1;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_windowChannel, (call) async {
      switch (call.method) {
        case 'setBounds':
          final pending = _nextSizeChange;
          _nextSizeChange = null;
          await pending;
          final args = (call.arguments as Map).cast<String, Object>();
          _size = Size(args['width']! as double, args['height']! as double);
        case 'getBounds':
          return <String, double>{
            'x': 0,
            'y': 0,
            'width': _size.width,
            'height': _size.height,
          };
        case 'isMaximized':
        case 'isFullScreen':
        case 'isMinimized':
          return call.method == activeState;
      }
      return null;
    });
    addTearDown(() {
      _container.dispose();
      tester.view.display
        ..resetSize()
        ..resetDevicePixelRatio();
      messenger.setMockMethodCallHandler(_windowChannel, null);
      SharedPreferencesAsyncPlatform.instance = previousPreferences;
    });
  }

  final WidgetTester tester;
  final _container = ProviderContainer(
    overrides: [
      inlineDraftProvider.overrideWith((ref) {
        final store = InlineDraftStore();
        ref.onDispose(store.dispose);
        return store;
      }),
    ],
  );
  String? activeState;
  Future<void>? _nextSizeChange;

  void suspendNextSizeChange(Future<void> completion) {
    _nextSizeChange = completion;
  }

  Size _size = const Size(800, 600);

  Future<void> start() async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: _container,
        child: const AppExitListener(
          child: WindowModeApplier(child: SizedBox.shrink()),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> resize(Size size) async {
    _size = size;
    await emitWindowEvent('resize');
  }

  Future<void> emitWindowEvent(String event) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _windowChannel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('onEvent', {'eventName': event}),
      ),
      (_) {},
    );
  }

  Future<void> setMode(WindowMode mode) async {
    _container.read(windowModeProvider.notifier).set(mode);
    await tester.pump();
  }

  void expectSize(Size size) => expect(_size, size);

  Future<void> store(Size size) => SharedPreferencesAsync().setString(
    _preferenceKey,
    jsonEncode({'width': size.width, 'height': size.height}),
  );

  Future<void> expectStored(Size? expected) async {
    final json = await SharedPreferencesAsync().getString(_preferenceKey);
    if (expected == null) {
      expect(json, isNull);
    } else {
      expect(jsonDecode(json!), {
        'width': expected.width,
        'height': expected.height,
      });
    }
  }
}
