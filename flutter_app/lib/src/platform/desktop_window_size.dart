import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'package:upeg/src/platform/window.dart';
import 'package:upeg/src/state/window_mode_provider.dart';

const _sizeKey = 'desktop_full_window_size';
const _resizeDebounce = Duration(milliseconds: 150);

final desktopWindowSizeProvider = Provider<DesktopWindowSize>((ref) {
  final geometry = DesktopWindowSize();
  ref.onDispose(geometry.dispose);
  return geometry;
});

final flushDesktopWindowSizeProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    if (ref.exists(desktopWindowSizeProvider)) {
      await ref.read(desktopWindowSizeProvider).flush();
    }
  },
);

class DesktopWindowSize with WindowListener {
  // Mode changes and size reads share one queue so a read cannot see popup
  // bounds while capturing a full-window resize.
  Future<void> _windowOperations = Future.value();
  Future<void> _preferenceWrites = Future.value();
  WindowMode? _appliedMode;
  Size? _savedSize;
  Size? _observedSize;
  Size? _pendingWrite;
  Timer? _resizeTimer;
  bool _resizePending = false;
  bool _sampleQueued = false;
  bool _applyingMode = false;
  bool _started = false;
  bool _disposed = false;
  int _windowStateRevision = 0;

  Future<void> applyMode(WindowMode mode) {
    if (!isWindowManagerSupported) return Future.value();
    return _enqueue(() async {
      _applyingMode = true;
      try {
        if (!_started) {
          _savedSize = await _readSize();
          if (_disposed) return;
          windowManager.addListener(this);
          _started = true;
        }
        // Capture a pending user resize while the full window still exists.
        _cancelResizeTimer();
        await _capturePendingResize();
        if (_disposed) return;
        _persistPendingSize();

        final saved = _savedSize;
        final restored = mode == WindowMode.full && saved != null
            ? _fitToDisplay(saved)
            : null;
        // Ignore a late notification of this programmatic resize, including
        // when the stored size was clamped to a smaller display.
        _observedSize = await applyWindowMode(mode, fullSize: restored);
        _appliedMode = mode;
      } finally {
        _applyingMode = false;
      }
    });
  }

  Future<void> flush() async {
    _cancelResizeTimer();
    await _enqueue(() async {
      await _capturePendingResize();
      _persistPendingSize();
    });
    await _preferenceWrites;
  }

  @override
  void onWindowMaximize() => _invalidateResize();

  @override
  void onWindowMinimize() => _invalidateResize();

  @override
  void onWindowEnterFullScreen() => _invalidateResize();

  void _invalidateResize() {
    _windowStateRevision++;
    _resizePending = false;
  }

  @override
  void onWindowResize() {
    if (_applyingMode || _appliedMode != WindowMode.full) return;
    _resizePending = true;
    _queueResizeSample();
    _cancelResizeTimer();
    _resizeTimer = Timer(_resizeDebounce, () => unawaited(flush()));
  }

  @override
  void onWindowResized() {
    if (_applyingMode || _appliedMode != WindowMode.full) return;
    _resizePending = true;
    unawaited(flush());
  }

  // Sample while the window is still normal. Debounce only disk writes, and
  // coalesce new events into one follow-up while a native query is in flight.
  void _queueResizeSample() {
    if (_sampleQueued) return;
    _sampleQueued = true;
    unawaited(
      _enqueue(() async {
        await _capturePendingResize();
        _sampleQueued = false;
        if (_resizePending) _queueResizeSample();
      }),
    );
  }

  Future<void> _capturePendingResize() async {
    if (!_resizePending) return;
    _resizePending = false;
    if (_appliedMode != WindowMode.full) return;
    final stateRevision = _windowStateRevision;
    try {
      if (await windowManager.isMaximized() ||
          await windowManager.isFullScreen() ||
          await windowManager.isMinimized()) {
        return;
      }
      final size = await windowManager.getSize();
      if (_disposed ||
          stateRevision != _windowStateRevision ||
          !_validSize(size) ||
          size == _observedSize) {
        return;
      }
      _observedSize = size;
      if (size == _savedSize) return;
      _savedSize = size;
      _pendingWrite = size;
    } on Object catch (error) {
      debugPrint('upeg: sample desktop window size failed: $error');
    }
  }

  void _persistPendingSize() {
    final size = _pendingWrite;
    if (size == null) return;
    _pendingWrite = null;
    _preferenceWrites = _preferenceWrites.then((_) => _writeSize(size));
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    final next = _windowOperations.then((_) async {
      if (!_disposed) await operation();
    });
    _windowOperations = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  void _cancelResizeTimer() {
    _resizeTimer?.cancel();
    _resizeTimer = null;
  }

  void dispose() {
    _disposed = true;
    _cancelResizeTimer();
    if (_started) windowManager.removeListener(this);
  }
}

Future<Size?> _readSize() async {
  try {
    final saved = await SharedPreferencesAsync().getString(_sizeKey);
    if (saved == null) return null;
    final decoded = jsonDecode(saved);
    if (decoded case {'width': final num width, 'height': final num height}) {
      final size = Size(width.toDouble(), height.toDouble());
      if (_validSize(size)) return size;
    }
  } on Object catch (error) {
    debugPrint('upeg: read desktop window size failed: $error');
  }
  return null;
}

Future<void> _writeSize(Size size) async {
  try {
    await SharedPreferencesAsync().setString(
      _sizeKey,
      jsonEncode({'width': size.width, 'height': size.height}),
    );
  } on Object catch (error) {
    debugPrint('upeg: save desktop window size failed: $error');
  }
}

bool _validSize(Size size) =>
    size.width.isFinite &&
    size.height.isFinite &&
    size.width >= 1 &&
    size.height >= 1;

Size _fitToDisplay(Size size) {
  try {
    final display =
        WidgetsBinding.instance.platformDispatcher.implicitView?.display;
    if (display != null) {
      // Flutter's GTK embedder reports GDK's logical monitor geometry.
      final available = defaultTargetPlatform == TargetPlatform.linux
          ? display.size
          : display.size / display.devicePixelRatio;
      if (_validSize(available)) {
        return Size(
          math.min(size.width, available.width),
          math.min(size.height, available.height),
        );
      }
    }
  } on Object catch (error) {
    debugPrint('upeg: read desktop display size failed: $error');
  }
  return size;
}
