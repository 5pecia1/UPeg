import 'dart:async';
import 'package:upeg/src/state/cli_install_provider.dart';

class FakeCliInstall implements CliInstallService {
  FakeCliInstall({this.available = true, this.reason});
  bool available;
  final CliStatusReason? reason;
  int installs = 0;
  final statusRequests = <String?>[];
  final Completer<CliInstallStatus> completed = Completer<CliInstallStatus>();
  @override
  Future<CliInstallStatus> status([String? selectedPath]) async {
    statusRequests.add(selectedPath);
    return CliInstallStatus(
      candidates: available ? const ['/test/upeg'] : const [],
      path: available ? '/test/.local/bin/upeg' : null,
      version: available ? '0.7.18' : null,
      installPath: '/test/.local/bin/upeg',
      canInstall: reason == null,
      reason: reason,
    );
  }

  @override
  Future<CliInstallPlan> prepare() async => const CliInstallPlan(
    version: '0.7.18',
    path: '/test/.local/bin/upeg',
    bytes: 1048576,
    sha256: 'test',
  );
  @override
  Future<CliInstallStatus> install(CliInstallPlan plan) {
    installs++;
    return completed.future;
  }

  @override
  Future<bool> cancel() async => true;
  @override
  Future<CliInstallPhase> phase() async => CliInstallPhase.downloading;
}
