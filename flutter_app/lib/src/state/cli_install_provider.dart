import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/state/desktop_update_provider.dart';
import 'package:upeg/src/rust/api/cli_install.dart' as frb;

enum CliInstallPhase { idle, downloading, installing, verifying }

enum CliStatusReason {
  unsupported,
  occupied,
  selectCandidate,
  invalidCandidate,
}

class CliInstallStatus {
  const CliInstallStatus({
    required this.candidates,
    required this.path,
    required this.version,
    required this.installPath,
    required this.canInstall,
    this.reason,
  });
  final List<String> candidates;
  final String? path;
  final String? version;
  final String installPath;
  final bool canInstall;
  final CliStatusReason? reason;
}

class CliInstallPlan {
  const CliInstallPlan({
    required this.version,
    required this.path,
    required this.bytes,
    required this.sha256,
  });
  final String version;
  final String path;
  final int bytes;
  final String sha256;
}

abstract interface class CliInstallService {
  Future<CliInstallStatus> status([String? selectedPath]);
  Future<CliInstallPlan> prepare();
  Future<CliInstallStatus> install(CliInstallPlan plan);
  Future<bool> cancel();
  Future<CliInstallPhase> phase();
}

class _NativeCliInstallService implements CliInstallService {
  CliInstallStatus convert(frb.CliStatusDto dto) => CliInstallStatus(
    candidates: dto.candidates,
    path: dto.path,
    version: dto.version,
    installPath: dto.installPath,
    canInstall: dto.canInstall,
    reason: dto.reasonKind == null
        ? null
        : CliStatusReason.values[dto.reasonKind!.index],
  );
  @override
  Future<CliInstallStatus> status([String? selectedPath]) async =>
      convert(await frb.loadCliStatus(selectedPath: selectedPath));
  @override
  Future<CliInstallPlan> prepare() async {
    final p = await frb.prepareCliInstall();
    return CliInstallPlan(
      version: p.version,
      path: p.path,
      bytes: p.bytes,
      sha256: p.sha256,
    );
  }

  @override
  Future<CliInstallStatus> install(CliInstallPlan p) async => convert(
    await frb.installCli(
      plan: frb.CliInstallPlanDto(
        version: p.version,
        path: p.path,
        bytes: p.bytes,
        sha256: p.sha256,
      ),
    ),
  );
  @override
  Future<bool> cancel() async => frb.cancelCliInstall();
  @override
  Future<CliInstallPhase> phase() async =>
      CliInstallPhase.values[frb.cliInstallPhase().index];
}

final cliInstallServiceProvider = Provider<CliInstallService>(
  (ref) => _NativeCliInstallService(),
);

class CliInstallState {
  const CliInstallState({
    this.status,
    this.plan,
    this.busy = false,
    this.phase = CliInstallPhase.idle,
    this.error,
    this.cancelled = false,
    this.selectedPath,
    this.revision = 0,
  });
  final CliInstallStatus? status;
  final CliInstallPlan? plan;
  final bool busy;
  final CliInstallPhase phase;
  final Object? error;
  final bool cancelled;
  final String? selectedPath;
  final int revision;
  CliInstallState copyWith({
    CliInstallStatus? status,
    bool clearStatus = false,
    CliInstallPlan? plan,
    bool clearPlan = false,
    bool? busy,
    CliInstallPhase? phase,
    Object? error,
    bool clearError = false,
    bool? cancelled,
    String? selectedPath,
    bool clearSelection = false,
    int? revision,
  }) => CliInstallState(
    status: clearStatus ? null : status ?? this.status,
    plan: clearPlan ? null : plan ?? this.plan,
    busy: busy ?? this.busy,
    phase: phase ?? this.phase,
    error: clearError ? null : error ?? this.error,
    cancelled: cancelled ?? this.cancelled,
    selectedPath: clearSelection ? null : selectedPath ?? this.selectedPath,
    revision: revision ?? this.revision,
  );
}

final cliInstallProvider =
    NotifierProvider<CliInstallNotifier, CliInstallState>(
      CliInstallNotifier.new,
    );

class CliInstallNotifier extends Notifier<CliInstallState> {
  Timer? _poll;
  Future<bool>? _cancellation;
  int _operation = 0;
  @override
  CliInstallState build() {
    ref.onDispose(() => _poll?.cancel());
    return const CliInstallState();
  }

  Future<void> refresh([
    String? selectedPath,
    bool preserveMessages = false,
  ]) async {
    if (state.busy) return;
    state = state.copyWith(
      busy: true,
      clearError: !preserveMessages,
      clearPlan: true,
      cancelled: preserveMessages ? state.cancelled : false,
      clearSelection: true,
      revision: state.revision + 1,
    );
    try {
      final status = await ref
          .read(cliInstallServiceProvider)
          .status(selectedPath);
      if (ref.mounted) {
        state = state.copyWith(
          status: status,
          revision: state.revision + 1,
          busy: false,
          selectedPath: status.path != null ? selectedPath : null,
        );
      }
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(
          busy: false,
          error: e,
          clearStatus: true,
          revision: state.revision + 1,
        );
      }
    }
  }

  void invalidateSelectedPreview(int revision, String path) {
    final status = state.status;
    if (state.busy ||
        state.revision != revision ||
        state.selectedPath != path ||
        status?.path == null) {
      return;
    }
    state = state.copyWith(
      status: CliInstallStatus(
        candidates: status!.candidates,
        path: null,
        version: null,
        installPath: status.installPath,
        canInstall: status.canInstall,
        reason: CliStatusReason.invalidCandidate,
      ),
    );
  }

  Future<void> select(String path) => refresh(path);
  Future<void> prepare() async {
    if (state.busy ||
        state.status?.path != null ||
        ref.read(desktopUpdateProvider).busy) {
      return;
    }
    state = state.copyWith(
      busy: true,
      clearError: true,
      clearPlan: true,
      cancelled: false,
    );
    try {
      final plan = await ref.read(cliInstallServiceProvider).prepare();
      if (ref.mounted) state = state.copyWith(plan: plan, busy: false);
    } catch (e) {
      if (ref.mounted) state = state.copyWith(busy: false, error: e);
    }
  }

  void dismissPlan() {
    if (!state.busy) state = state.copyWith(clearPlan: true);
  }

  Future<void> install() async {
    final plan = state.plan;
    if (state.busy || plan == null || ref.read(desktopUpdateProvider).busy) {
      return;
    }
    _cancellation = null;
    final operation = ++_operation;
    var polling = false;
    state = state.copyWith(
      clearSelection: true,
      revision: state.revision + 1,
      cancelled: false,
      busy: true,
      phase: CliInstallPhase.downloading,
      clearError: true,
    );
    _poll = Timer.periodic(const Duration(milliseconds: 300), (_) async {
      if (polling) return;
      polling = true;
      try {
        final phase = await ref.read(cliInstallServiceProvider).phase();
        if (ref.mounted &&
            _operation == operation &&
            state.busy &&
            phase != CliInstallPhase.idle) {
          state = state.copyWith(phase: phase);
        }
      } catch (_) {
        // The installation result reports errors.
      } finally {
        polling = false;
      }
    });
    try {
      final status = await ref.read(cliInstallServiceProvider).install(plan);
      if (ref.mounted) {
        state = state.copyWith(
          status: status,
          revision: state.revision + 1,
          busy: false,
          phase: CliInstallPhase.idle,
          clearPlan: true,
        );
      }
    } catch (e) {
      bool accepted = false;
      try {
        accepted = await (_cancellation ?? Future.value(false));
      } catch (_) {
        // Report the original installation failure.
      }
      if (!ref.mounted) return;
      CliInstallStatus? refreshed;
      try {
        refreshed = await ref.read(cliInstallServiceProvider).status();
      } catch (_) {
        // Keep the original install error.
      }
      if (ref.mounted) {
        state = state.copyWith(
          revision: state.revision + 1,
          status: refreshed,
          clearStatus: refreshed == null,
          busy: false,
          phase: CliInstallPhase.idle,
          error: accepted ? null : e,
          clearError: accepted,
          cancelled: accepted,
          clearPlan: true,
        );
      }
    } finally {
      if (_operation == operation) {
        _operation++;
        _poll?.cancel();
        _poll = null;
      }
    }
  }

  Future<void> cancel() async {
    if (state.busy && state.phase == CliInstallPhase.downloading) {
      _cancellation ??= ref.read(cliInstallServiceProvider).cancel();
      try {
        final accepted = await _cancellation!;
        if (!accepted) _cancellation = null;
      } catch (_) {
        _cancellation = null;
      }
    }
  }
}
