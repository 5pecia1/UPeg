import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/platform/desktop_update.dart';
import 'package:upeg/src/platform/update_dismissal.dart';

class DesktopUpdateState {
  const DesktopUpdateState({
    this.version,
    this.dismissed = false,
    this.busy = false,
    this.failed = false,
    this.error,
    this.currentVersion,
    this.checking = false,
    this.checkStatus,
  });
  final String? version;
  final bool dismissed;
  final bool busy;
  final bool failed;
  final String? error;
  final String? currentVersion;
  final bool checking;
  final UpdateCheckStatus? checkStatus;
  bool get unread => version != null && !dismissed;
  DesktopUpdateState copyWith({
    String? version,
    bool? dismissed,
    bool? busy,
    bool? failed,
    String? error,
    String? currentVersion,
    bool? checking,
    UpdateCheckStatus? checkStatus,
    bool clearVersion = false,
  }) => DesktopUpdateState(
    version: clearVersion ? null : version ?? this.version,
    dismissed: dismissed ?? this.dismissed,
    busy: busy ?? this.busy,
    failed: failed ?? this.failed,
    error: error,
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
    if (current == null || state.checking || state.busy) return;
    state = state.copyWith(checking: true, failed: false);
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
    if (version == null || state.busy || state.checking) return null;
    state = state.copyWith(busy: true, failed: false);
    try {
      final result = await ref
          .read(desktopUpdateServiceProvider)
          .perform(version);
      if (ref.mounted) state = state.copyWith(busy: false);
      return result;
    } on Exception catch (error) {
      if (ref.mounted) {
        state = state.copyWith(
          busy: false,
          failed: true,
          error: error.toString(),
        );
      }
      return null;
    }
  }
}
