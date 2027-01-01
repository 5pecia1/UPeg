import 'package:upeg/src/state/cli_install_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:upeg/src/platform/app_lifecycle.dart' show quitAppProvider;
import 'package:upeg/src/platform/desktop_update.dart';
import 'package:upeg/src/platform/update_dismissal.dart';

enum DesktopUpdatePhase { idle, preparing, restarting, failed, restartFailed }

class DesktopUpdateState {
  const DesktopUpdateState({
    this.version,
    this.dismissed = false,
    this.phase = DesktopUpdatePhase.idle,
    this.error,
    this.currentVersion,
    this.checking = false,
    this.checkStatus,
  });
  final String? version;
  final bool dismissed;
  final DesktopUpdatePhase phase;
  final String? error;
  final String? currentVersion;
  final bool checking;
  final UpdateCheckStatus? checkStatus;
  bool get busy =>
      phase == DesktopUpdatePhase.preparing ||
      phase == DesktopUpdatePhase.restarting;
  bool get failed =>
      phase == DesktopUpdatePhase.failed ||
      phase == DesktopUpdatePhase.restartFailed;
  bool get unread => version != null && !dismissed;
  DesktopUpdateState copyWith({
    String? version,
    bool? dismissed,
    DesktopUpdatePhase? phase,
    String? error,
    String? currentVersion,
    bool? checking,
    UpdateCheckStatus? checkStatus,
    bool clearVersion = false,
  }) => DesktopUpdateState(
    version: clearVersion ? null : version ?? this.version,
    dismissed: dismissed ?? this.dismissed,
    phase: phase ?? this.phase,
    error: error ?? (phase == null ? this.error : null),
    currentVersion: currentVersion ?? this.currentVersion,
    checking: checking ?? this.checking,
    checkStatus: checkStatus ?? this.checkStatus,
  );
}

final updateDismissalReaderProvider = Provider<Future<String?> Function()>(
  (ref) => readDismissedUpdate,
);
final updateDismissalWriterProvider = Provider<Future<void> Function(String)>(
  (ref) => writeDismissedUpdate,
);

final desktopUpdateServiceProvider = Provider<DesktopUpdateService>(
  (ref) => DesktopUpdateService(),
);
final desktopUpdateProvider =
    NotifierProvider<DesktopUpdateNotifier, DesktopUpdateState>(
      DesktopUpdateNotifier.new,
    );

class DesktopUpdateNotifier extends Notifier<DesktopUpdateState> {
  bool _started = false;
  @override
  DesktopUpdateState build() => const DesktopUpdateState();

  Future<UpdateCheckResult>? _inFlight;

  Future<void> check(String currentVersion) async {
    if (_started || !supportsDesktopUpdates) return;
    _started = true;
    state = state.copyWith(currentVersion: currentVersion);
    final result = await _check(currentVersion);
    if (!ref.mounted) return;
    if (result.version != null) {
      final dismissed = await ref.read(updateDismissalReaderProvider)();
      if (!ref.mounted) return;
      // A manual check may already have surfaced this version.
      if (state.checkStatus != null) return;
      state = state.copyWith(
        version: result.version,
        dismissed: dismissed == result.version,
      );
    }
  }

  Future<UpdateCheckResult> _check(String currentVersion) {
    final existing = _inFlight;
    if (existing != null) return existing;
    final future = ref.read(desktopUpdateServiceProvider).check(currentVersion);
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
    return future;
  }

  Future<void> checkManually() async {
    final current = state.currentVersion;
    if (current == null ||
        state.checking ||
        state.busy ||
        state.phase == DesktopUpdatePhase.restartFailed) {
      return;
    }
    state = state.copyWith(checking: true, phase: DesktopUpdatePhase.idle);
    final result = await _check(current);
    if (!ref.mounted) return;
    state = state.copyWith(
      checking: false,
      checkStatus: result.status,
      version: result.version,
      clearVersion: result.status == UpdateCheckStatus.upToDate,
      dismissed: result.version == null ? state.dismissed : false,
    );
  }

  Future<void> dismiss() async {
    final version = state.version;
    if (version == null) return;
    state = state.copyWith(dismissed: true);
    try {
      await ref.read(updateDismissalWriterProvider)(version);
    } on Exception {
      /* In-memory dismissal still applies. */
    }
  }

  Future<DesktopUpdateAction?> perform() async {
    final version = state.version;
    if (version == null ||
        state.busy ||
        state.checking ||
        ref.read(cliInstallProvider).busy) {
      return null;
    }
    if (state.phase == DesktopUpdatePhase.restartFailed) return _restart();

    state = state.copyWith(phase: DesktopUpdatePhase.preparing);
    try {
      final result = await ref
          .read(desktopUpdateServiceProvider)
          .perform(version);
      if (!ref.mounted) return result;
      if (result == DesktopUpdateAction.installed) return _restart();
      state = state.copyWith(phase: DesktopUpdatePhase.idle);
      return result;
    } on Object catch (error) {
      if (ref.mounted) {
        state = state.copyWith(
          phase: DesktopUpdatePhase.failed,
          error: _desktopUpdateErrorMessage(error),
        );
      }
      return null;
    }
  }

  Future<DesktopUpdateAction?> _restart() async {
    state = state.copyWith(phase: DesktopUpdatePhase.restarting);
    try {
      await ref.read(quitAppProvider)();
      if (ref.mounted) state = state.copyWith(phase: DesktopUpdatePhase.idle);
      return DesktopUpdateAction.installed;
    } on Object catch (error) {
      if (ref.mounted) {
        state = state.copyWith(
          phase: DesktopUpdatePhase.restartFailed,
          error: _desktopUpdateErrorMessage(error),
        );
      }
      return null;
    }
  }
}

String? _desktopUpdateErrorMessage(Object error) {
  if (error is PlatformException) {
    final message = error.message?.trim();
    return message == null || message.isEmpty ? null : message;
  }
  return error.toString();
}
