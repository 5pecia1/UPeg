import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/platform/desktop_update.dart';
import 'package:upeg/src/state/desktop_update_provider.dart';
import 'package:upeg/src/widgets/notification_results_dialog.dart'
    show notificationResultsNavigatorKey;

class DesktopUpdateButton extends ConsumerWidget {
  const DesktopUpdateButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(desktopUpdateProvider);
    if (update.version == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: t(ref, 'desktop.update.available'),
      onPressed: update.checking
          ? null
          : () => showDesktopUpdateDialog(context),
      icon: const Icon(Icons.system_update_alt, size: 16),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      visualDensity: VisualDensity.compact,
    );
  }
}

bool _showingUpdate = false;

Future<void> showDesktopUpdateDialog([BuildContext? context]) async {
  context ??= notificationResultsNavigatorKey.currentContext;
  if (_showingUpdate || context == null || !context.mounted) return;
  final update = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(desktopUpdateProvider);
  if (update.version == null || update.checking) return;
  _showingUpdate = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _DesktopUpdateDialog(),
    );
  } finally {
    _showingUpdate = false;
  }
}

class _DesktopUpdateDialog extends ConsumerWidget {
  const _DesktopUpdateDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(desktopUpdateProvider);
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final version = update.version;
    if (version == null) {
      return AlertDialog(
        content: Text(t(ref, 'desktop.update.up_to_date')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(t(ref, 'settings.close')),
          ),
        ],
      );
    }
    final colors = Theme.of(context).colorScheme;
    final message = switch (update.phase) {
      DesktopUpdatePhase.idle when update.checking => 'desktop.update.checking',
      DesktopUpdatePhase.idle when windows => 'desktop.update.windows_message',
      DesktopUpdatePhase.idle => 'desktop.update.message',
      DesktopUpdatePhase.preparing when windows => 'desktop.update.opening',
      DesktopUpdatePhase.preparing => 'desktop.update.busy',
      DesktopUpdatePhase.restarting => 'desktop.update.restarting',
      DesktopUpdatePhase.failed => 'desktop.update.failed',
      DesktopUpdatePhase.restartFailed => 'desktop.update.restart_failed',
    };
    final messageText =
        t(ref, message) +
        (update.failed && update.error != null ? '\n\n${update.error}' : '');
    return PopScope(
      canPop: !update.busy,
      child: AlertDialog(
        title: Text(
          t(
            ref,
            update.busy && !windows
                ? 'desktop.update.progress_title'
                : 'desktop.update.title',
            {'version': version},
          ),
        ),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(liveRegion: true, child: Text(messageText)),
                if (update.busy) ...[
                  const SizedBox(height: 16),
                  ExcludeSemantics(
                    child: LinearProgressIndicator(
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(3),
                      color: colors.primary,
                      backgroundColor: colors.onSurface.withValues(alpha: 0.12),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: update.busy
                ? null
                : () {
                    unawaited(
                      ref.read(desktopUpdateProvider.notifier).dismiss(),
                    );
                    Navigator.of(context).pop();
                  },
            child: Text(t(ref, 'desktop.update.later')),
          ),
          FilledButton(
            onPressed: update.busy || update.checking
                ? null
                : () async {
                    final notifier = ref.read(desktopUpdateProvider.notifier);
                    final result = await notifier.perform();
                    if (result == DesktopUpdateAction.openedDownloads &&
                        context.mounted) {
                      unawaited(notifier.dismiss());
                      Navigator.of(context).pop();
                    }
                  },
            child: Text(
              t(
                ref,
                update.phase == DesktopUpdatePhase.restartFailed
                    ? 'desktop.update.retry_restart'
                    : windows
                    ? 'desktop.update.open_download'
                    : 'desktop.update.approve',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
