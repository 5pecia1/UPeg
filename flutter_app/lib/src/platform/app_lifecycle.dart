/// App lifecycle hooks shared by GUI shortcuts, tray commands, and the
/// intercepted OS window-close (X) button.
library;

import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart'
    show MissingPluginException, ServicesBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart' show windowManager;

import 'package:upeg/src/platform/desktop_window_size.dart'
    show flushDesktopWindowSizeProvider;
import 'package:upeg/src/platform/window.dart' show isWindowManagerSupported;
import 'package:upeg/src/platform/tray_animation.dart' show stopTrayAnimation;
import 'package:upeg/src/rust/api/boot.dart' as frb_boot;
import 'package:upeg/src/state/inline_draft_provider.dart'
    show inlineDraftProvider;
import 'package:upeg/src/state/last_outcome_provider.dart'
    show lastOutcomeProvider;

/// Synchronous shutdown hook. Defaults to the FRB `shutdown()` shim
/// which releases the OS instance lock. Tests pass a recording closure.
typedef ShutdownFn = void Function();

/// Application exit hook. Tests can replace the platform request.
typedef CloseWindowFn = Future<void> Function();

/// Default shutdown that delegates to the FRB lifecycle hook.
void defaultAppShutdown() => frb_boot.shutdown();

/// Exit after the caller has saved state and released the instance lock.
Future<void> defaultCloseWindow() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.linux) {
    // A confirmed exit bypasses the window close interceptor.
    await windowManager.destroy();
    return;
  }

  // Unmap the GTK window before Flutter exits the application so the
  // rendering widget isn't drawing during teardown.
  try {
    await windowManager.hide();
    final response = await ServicesBinding.instance.exitApplication(
      AppExitType.required,
    );
    if (response != AppExitResponse.exit) {
      throw StateError('Linux did not accept the application exit request');
    }
  } on Object {
    try {
      await windowManager.show();
    } on Object catch (error) {
      debugPrint('upeg: restore window after failed exit: $error');
    }
    rethrow;
  }
}

/// Run the Quit handler: release the instance lock via FRB, then close
/// the OS window. Order matters: shutdown must run before the window
/// closes so the on-disk lock is gone before the process exits.
Future<void> runAppQuit({
  ShutdownFn shutdown = defaultAppShutdown,
  CloseWindowFn closeWindow = defaultCloseWindow,
}) async {
  await stopTrayAnimation();
  shutdown();
  await closeWindow();
}

typedef QuitAppFn = Future<void> Function();

/// Flush existing outcome writes without initializing an unused provider.
/// Like draft persistence, a failed write is logged but does not block quit.
Future<void> flushPendingOutcomes(Ref ref) async {
  if (!ref.exists(lastOutcomeProvider)) return;
  try {
    await ref.read(lastOutcomeProvider.notifier).flushAll();
  } on Object catch (error) {
    debugPrint('upeg: flush last outcomes before exit failed: $error');
  }
}

final flushPendingOutcomesProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => flushPendingOutcomes(ref),
);

/// Writes pending Pin drafts, then quits. Drafts are saved on a short
/// deadline, so a quit that skipped this would drop the last edits. Both
/// effects are injected, which keeps the order testable without a store.
Future<void> runQuitWithDraftFlush({
  required void Function() flushDrafts,
  Future<void> Function()? flushOutcomes,
  required QuitAppFn quit,
}) async {
  flushDrafts();
  if (flushOutcomes != null) await flushOutcomes();
  await quit();
}

/// The app's quit action: pending drafts are written first, then
/// [runAppQuit] releases the instance lock and closes the window.
final quitAppProvider = Provider<QuitAppFn>(
  (ref) =>
      () => runQuitWithDraftFlush(
        flushDrafts: ref.read(inlineDraftProvider).flushAll,
        flushOutcomes: ref.read(flushPendingOutcomesProvider),
        quit: () async {
          await ref.read(flushDesktopWindowSizeProvider)();
          await runAppQuit();
        },
      ),
);

/// Asks the user to confirm the pending quit. `true` means "quit now".
typedef ConfirmQuitFn = Future<bool> Function();

/// Shared quit-request pipeline for keyboard `q` / Cmd+Q and the
/// intercepted OS close button: quit ONLY when [confirm] resolves true.
/// Pure orchestration — both effects are injected, so unit tests can
/// verify the decision without any platform channel.
Future<void> runQuitRequest({
  required ConfirmQuitFn confirm,
  required QuitAppFn quit,
}) async {
  if (!await confirm()) return;
  await quit();
}

/// Install the OS close intercept (`setPreventClose(true)`) so the X
/// button fires `WindowListener.onWindowClose` instead of killing the
/// process behind `shutdown()`'s back (leaking the instance lock and
/// discovery entries). Progressive enhancement: unsupported targets and
/// plugin-less widget-test runs no-op.
Future<void> installWindowCloseIntercept() async {
  if (!isWindowManagerSupported) return;
  try {
    await windowManager.setPreventClose(true);
  } on MissingPluginException {
    // No native plugin registered (widget tests) — the X button then
    // keeps its direct-close behavior, matching the pre-intercept state.
  }
}
