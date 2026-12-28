import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/platform/window_visibility.dart';
import 'package:upeg/src/rust/api/pause.dart';
import 'package:upeg/src/rust/api/status.dart'
    show NetworkStatusDto, NetworkReachabilityDto, McpImportPhaseDto;
import 'package:upeg/src/state/status_provider.dart';

import '../test_helpers/fake_window_visibility_source.dart';

const snapshot = StatusSnapshotDto(
  network: NetworkStatusDto(
    reachability: NetworkReachabilityDto.offline,
    label: 'offline',
  ),
  paused: PausedStateDto.running,
  mcpImportCount: 0,
  mcpImportPhase: McpImportPhaseDto.done,
  buildVersion: 'test',
);

void main() {
  test('status refresh skips hidden windows and never overlaps', () {
    fakeAsync((time) {
      final window = FakeWindowVisibilitySource();
      final calls = <Completer<StatusSnapshotDto>>[];
      final container = ProviderContainer(
        overrides: [
          windowVisibilitySourceProvider.overrideWithValue(window),
          statusReaderProvider.overrideWithValue(() {
            final pending = Completer<StatusSnapshotDto>();
            calls.add(pending);
            return pending.future;
          }),
        ],
      );
      expect(container.read(statusSnapshotProvider), isNull);
      time.flushMicrotasks();
      expect(calls, hasLength(1));
      time.elapse(kStatusRefreshInterval * 2);
      expect(calls, hasLength(1));
      window.hide();
      calls.first.complete(snapshot);
      time.flushMicrotasks();
      expect(container.read(statusSnapshotProvider), isNull);
      time.elapse(kStatusRefreshInterval * 2);
      expect(calls, hasLength(1));
      window.show();
      expect(calls, hasLength(2));
      calls.last.complete(snapshot);
      time.flushMicrotasks();
      expect(container.read(statusSnapshotProvider), snapshot);
      container.dispose();
    });
  });
}
