import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/state/cli_install_provider.dart';
import 'package:upeg/src/state/board_details_provider.dart';
import 'package:upeg/src/rust/api/board_details.dart';

class _Service implements CliInstallService {
  int installs = 0;
  bool failStatus = false;
  final cancelResults = <bool>[];
  int cancelCalls = 0;
  final complete = Completer<CliInstallStatus>();
  @override
  Future<CliInstallStatus> status([String? selectedPath]) async {
    if (failStatus) throw StateError('failed');
    return CliInstallStatus(
      candidates: const ['/one', '/two'],
      path: selectedPath,
      version: selectedPath == null ? null : '1.0',
      installPath: '/managed/upeg',
      canInstall: true,
    );
  }

  @override
  Future<CliInstallPlan> prepare() async => const CliInstallPlan(
    version: '1.0',
    path: '/managed/upeg',
    bytes: 1024,
    sha256: 'hash',
  );
  @override
  Future<CliInstallStatus> install(CliInstallPlan plan) {
    installs++;
    return complete.future;
  }

  @override
  Future<bool> cancel() async {
    cancelCalls++;
    return cancelResults.isEmpty ? true : cancelResults.removeAt(0);
  }

  @override
  Future<CliInstallPhase> phase() async => CliInstallPhase.downloading;
}

void main() {
  test(
    'should require selection and share a single install when requests overlap',
    () async {
      final service = _Service();
      final container = ProviderContainer(
        overrides: [cliInstallServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);
      final controller = container.read(cliInstallProvider.notifier);
      await controller.refresh();
      expect(container.read(cliInstallProvider).status?.path, isNull);
      await controller.select('/two');
      expect(container.read(cliInstallProvider).status?.path, '/two');
      await controller.prepare();
      expect(container.read(cliInstallProvider).plan, isNull);
      await controller.refresh();
      await controller.prepare();
      final first = controller.install();
      final second = controller.install();
      expect(service.installs, 1);
      service.complete.complete(
        const CliInstallStatus(
          candidates: ['/managed/upeg'],
          path: '/managed/upeg',
          version: '1.0',
          installPath: '/managed/upeg',
          canInstall: true,
        ),
      );
      await Future.wait([first, second]);
      expect(container.read(cliInstallProvider).status?.path, '/managed/upeg');
    },
  );
  test('should report cancellation when the download accepts it', () async {
    final service = _Service();
    final container = ProviderContainer(
      overrides: [cliInstallServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    final controller = container.read(cliInstallProvider.notifier);
    await controller.prepare();
    final installing = controller.install();
    await controller.cancel();
    service.complete.completeError(StateError('cancelled'));
    await installing;
    expect(container.read(cliInstallProvider).cancelled, isTrue);
    expect(container.read(cliInstallProvider).error, isNull);
    expect(container.read(cliInstallProvider).busy, isFalse);
  });
  test('should clear an earlier verified CLI when reselection fails', () async {
    final service = _Service();
    final container = ProviderContainer(
      overrides: [cliInstallServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    final controller = container.read(cliInstallProvider.notifier);
    await controller.select('/one');
    expect(container.read(cliInstallProvider).status?.path, '/one');
    service.failStatus = true;
    await controller.select('/two');
    expect(container.read(cliInstallProvider).status, isNull);
    expect(container.read(cliInstallProvider).error, isNotNull);
  });
  test('should retry a cancellation rejected before download starts', () async {
    final service = _Service()..cancelResults.addAll([false, true]);
    final container = ProviderContainer(
      overrides: [cliInstallServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    final controller = container.read(cliInstallProvider.notifier);
    await controller.prepare();
    final installing = controller.install();
    await controller.cancel();
    await controller.cancel();
    service.complete.completeError(StateError('cancelled'));
    await installing;
    expect(service.cancelCalls, 2);
    expect(container.read(cliInstallProvider).cancelled, isTrue);
  });
  test(
    'should invalidate preview when the same CLI is selected again',
    () async {
      final service = _Service();
      var calls = 0;
      final container = ProviderContainer(
        overrides: [
          cliInstallServiceProvider.overrideWithValue(service),
          boardConnectionLoaderProvider.overrideWithValue((key, path) async {
            calls++;
            return BoardConnectionPreviewDto(
              boardKey: key,
              executionDirectory: '/test',
              tools: const [],
              configJson: path ?? 'null',
              readiness: BoardToolReadinessDto.ready,
              readinessReasons: const [],
            );
          }),
        ],
      );
      addTearDown(container.dispose);
      final provider = boardConnectionProvider('review');
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      await container.read(cliInstallProvider.notifier).select('/one');
      await container.read(provider.future);
      final previous = calls;
      await container.read(cliInstallProvider.notifier).select('/one');
      await container.read(provider.future);
      expect(calls, greaterThan(previous));
    },
  );
  test(
    'should reload the board preview after the selected CLI changes',
    () async {
      final service = _Service();
      final requested = <String?>[];
      final container = ProviderContainer(
        overrides: [
          cliInstallServiceProvider.overrideWithValue(service),
          boardConnectionLoaderProvider.overrideWithValue((key, path) async {
            requested.add(path);
            return BoardConnectionPreviewDto(
              boardKey: key,
              executionDirectory: '/test',
              tools: const [],
              configJson: path ?? 'null',
              readiness: BoardToolReadinessDto.ready,
              readinessReasons: const [],
            );
          }),
        ],
      );
      addTearDown(container.dispose);
      final provider = boardConnectionProvider('review');
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      await container.read(provider.future);
      await container.read(cliInstallProvider.notifier).select('/two');
      final next = await container.read(provider.future);
      expect(next.configJson, '/two');
      expect(requested, [null, '/two']);
    },
  );
}
