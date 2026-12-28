/// Status-bar snapshots are read off the UI isolate by the native bridge.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/platform/window_visibility.dart';
import 'package:upeg/src/rust/api/status.dart' as frb;

typedef StatusSnapshotDto = frb.StatusSnapshotDto;
const Duration kStatusRefreshInterval = Duration(seconds: 2);
typedef StatusReaderFn = FutureOr<StatusSnapshotDto> Function();

final statusReaderProvider = Provider<StatusReaderFn>(
  (ref) => frb.statusSnapshot,
);

/// Keeps the last successful snapshot while a refresh is pending or fails.
class StatusNotifier extends Notifier<StatusSnapshotDto?> {
  Timer? _ticker;
  bool _inFlight = false;
  bool _refreshAfterFlight = false;
  int _generation = 0;

  @override
  StatusSnapshotDto? build() {
    ref.listen<bool>(windowShownProvider, (previous, shown) {
      if (!shown) {
        _generation++;
      } else if (previous == false) {
        if (_inFlight) {
          _refreshAfterFlight = true;
        } else {
          unawaited(_refresh());
        }
      }
    });
    _ticker = Timer.periodic(kStatusRefreshInterval, (_) {
      if (ref.read(windowShownProvider)) unawaited(_refresh());
    });
    ref.onDispose(() {
      _generation++;
      _ticker?.cancel();
      _ticker = null;
    });
    scheduleMicrotask(() {
      if (ref.mounted && ref.read(windowShownProvider)) unawaited(_refresh());
    });
    return null;
  }

  Future<void> _refresh() async {
    if (_inFlight || !ref.mounted) return;
    _inFlight = true;
    final generation = _generation;
    try {
      final next = await Future<StatusSnapshotDto>.sync(
        ref.read(statusReaderProvider),
      );
      if (ref.mounted &&
          generation == _generation &&
          ref.read(windowShownProvider)) {
        state = next;
      }
    } on Object catch (error) {
      debugPrint('upeg: status refresh failed: $error');
    } finally {
      _inFlight = false;
      if (ref.mounted && _refreshAfterFlight) {
        _refreshAfterFlight = false;
        if (ref.read(windowShownProvider)) unawaited(_refresh());
      }
    }
  }
}

final statusSnapshotProvider =
    NotifierProvider<StatusNotifier, StatusSnapshotDto?>(StatusNotifier.new);
