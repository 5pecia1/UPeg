import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/platform/file_picker_bridge.dart';
import 'package:upeg/src/rust/api/boot.dart' show FrbError_Validation;
import 'package:upeg/src/state/cli_install_provider.dart';
import 'package:upeg/src/state/desktop_update_provider.dart';
import 'package:upeg/src/widgets/copy_to_clipboard_button.dart';

bool get supportsCliInstallPanel =>
    !kIsWeb &&
    {
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.windows,
    }.contains(defaultTargetPlatform);

final supportsCliInstallPanelProvider = Provider<bool>(
  (ref) => supportsCliInstallPanel,
);

abstract final class CliInstallKeys {
  static const panel = Key('cli-install-panel');
  static const choose = Key('cli-install-choose');
  static const browse = Key('cli-install-browse');
  static const prepare = Key('cli-install-prepare');
  static const approve = Key('cli-install-approve');
  static const cancel = Key('cli-install-cancel');
  static const refresh = Key('cli-install-refresh');
}

class CliInstallPanel extends ConsumerStatefulWidget {
  const CliInstallPanel({super.key});
  @override
  ConsumerState<CliInstallPanel> createState() => _CliInstallPanelState();
}

class _CliInstallPanelState extends ConsumerState<CliInstallPanel> {
  bool _copied = false;
  Object? _copyError;
  Object? _pickError;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = ref.read(cliInstallProvider);
      if (!state.busy && state.plan == null && state.selectedPath == null) {
        ref.read(cliInstallProvider.notifier).refresh(null, true);
      }
    });
  }

  Future<void> _copy(String text) async {
    try {
      await ref.read(clipboardWriterProvider).write(text);
      if (mounted) {
        setState(() {
          _copied = true;
          _copyError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _copied = false;
          _copyError = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(cliInstallProvider);
    final updateBusy = ref.watch(desktopUpdateProvider).busy;
    final controller = ref.read(cliInstallProvider.notifier);
    final status = state.status;
    final reasonKey = switch (status?.reason) {
      CliStatusReason.unsupported => 'cli.unsupported',
      CliStatusReason.occupied => 'cli.occupied',
      CliStatusReason.selectCandidate => 'cli.choose_reason',
      CliStatusReason.invalidCandidate => 'cli.invalid_candidate',
      null => null,
    };
    final errorKey = switch (state.error) {
      FrbError_Validation(field: 'cli_prepare') => 'cli.error_prepare',
      FrbError_Validation(field: 'cli_download') => 'cli.error_download',
      FrbError_Validation(field: 'cli_install') => 'cli.error_install',
      FrbError_Validation(field: 'cli_verify') => 'cli.error_verify',
      FrbError_Validation(field: 'cli_changed') => 'cli.error_changed',
      _ => 'cli.failed_generic',
    };
    final retryInstall =
        status?.path == null &&
        status?.canInstall == true &&
        switch (state.error) {
          FrbError_Validation(
            field: 'cli_prepare' || 'cli_download' || 'cli_install',
          ) =>
            true,
          _ => false,
        };
    final phaseText = switch (state.phase) {
      CliInstallPhase.idle =>
        state.plan == null ? 'cli.checking' : 'cli.prepare',
      CliInstallPhase.downloading => 'cli.downloading',
      CliInstallPhase.installing => 'cli.installing',
      CliInstallPhase.verifying => 'cli.verifying',
    };
    return Column(
      key: CliInstallKeys.panel,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text(
          t(ref, 'cli.title'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        if (state.busy) ...[
          LinearProgressIndicator(semanticsLabel: t(ref, phaseText)),
          Text(t(ref, phaseText)),
        ],
        if (status != null && state.plan == null && !state.busy) ...[
          if (status.path case final path?) ...[
            Text(t(ref, 'cli.ready', {'version': status.version ?? ''})),
            Text(t(ref, 'cli.path')),
            SelectableText(path),
          ] else
            Text(
              t(
                ref,
                status.candidates.isEmpty ? 'cli.none' : 'cli.no_selection',
              ),
            ),
          if (status.candidates.isNotEmpty &&
              (status.path == null || status.candidates.length > 1))
            DropdownButtonFormField<String>(
              key: CliInstallKeys.choose,
              initialValue: status.candidates.contains(status.path)
                  ? status.path
                  : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: t(ref, 'cli.select')),
              items: [
                for (final path in status.candidates)
                  DropdownMenuItem(
                    value: path,
                    child: Text(path, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: state.busy
                  ? null
                  : (path) {
                      if (path != null) {
                        setState(() => _copied = false);
                        controller.select(path);
                      }
                    },
            ),
          Text(t(ref, 'cli.trusted_help')),
          TextButton.icon(
            key: CliInstallKeys.browse,
            onPressed: () async {
              if (mounted) setState(() => _pickError = null);
              try {
                final path = await ref
                    .read(filePickerBridgeProvider)
                    .pickOpenPath();
                if (path != null && mounted) {
                  setState(() {
                    _copied = false;
                    _copyError = null;
                    _pickError = null;
                  });
                  await controller.select(path);
                }
              } catch (error) {
                if (mounted) setState(() => _pickError = error);
              }
            },
            icon: const Icon(Icons.folder_open),
            label: Text(t(ref, 'cli.browse')),
          ),
          if (_pickError != null) Text(t(ref, 'modal.file.pick_failed')),
          if (reasonKey != null) ...[
            Text(t(ref, reasonKey)),
            if (status.reason == CliStatusReason.unsupported ||
                status.reason == CliStatusReason.occupied)
              const SelectableText(
                'https://github.com/5pecia1/UPeg/blob/main/docs/guides/installation.md',
              ),
          ],
          if (status.path != null) ...[
            Text(t(ref, 'cli.verify_help')),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _copy(
                  defaultTargetPlatform == TargetPlatform.windows
                      ? 'Get-Command upeg; upeg --version'
                      : 'command -v upeg && upeg --version',
                ),
                child: Text(t(ref, 'cli.copy_verify')),
              ),
            ),
            if (defaultTargetPlatform != TargetPlatform.windows &&
                status.path == status.installPath) ...[
              Text(t(ref, 'cli.path_help')),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () =>
                      _copy('export PATH="\$HOME/.local/bin:\$PATH"'),
                  child: Text(t(ref, 'cli.copy_path')),
                ),
              ),
            ],
            if (_copied) Text(t(ref, 'cli.copied_path')),
            if (_copyError != null) Text(t(ref, 'cli.copy_error')),
          ],
        ],
        if (_copyError != null && status?.path == null)
          Text(t(ref, 'cli.copy_error')),
        if (state.error != null) ...[
          Text(t(ref, errorKey)),
          const SelectableText(
            'https://github.com/5pecia1/UPeg/blob/main/docs/guides/installation.md',
          ),
        ],
        if (state.cancelled) Text(t(ref, 'cli.cancelled')),
        if (updateBusy) Text(t(ref, 'cli.updating')),
        if (state.plan case final plan?) ...[
          if (!state.busy) ...[
            Text(
              t(ref, 'cli.confirm', {
                'version': plan.version,
                'size': '${(plan.bytes / 1048576).toStringAsFixed(1)} MiB',
              }),
            ),
            Text(t(ref, 'cli.destination')),
            SelectableText(plan.path),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  key: CliInstallKeys.approve,
                  onPressed: updateBusy ? null : controller.install,
                  child: Text(t(ref, 'cli.approve')),
                ),
                TextButton(
                  key: CliInstallKeys.cancel,
                  onPressed: controller.dismissPlan,
                  child: Text(t(ref, 'cli.cancel')),
                ),
              ],
            ),
          ] else if (state.phase == CliInstallPhase.downloading)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: CliInstallKeys.cancel,
                onPressed: controller.cancel,
                child: Text(t(ref, 'cli.cancel')),
              ),
            )
          else
            Text(t(ref, 'cli.cannot_cancel')),
        ] else if (!state.busy)
          Wrap(
            spacing: 8,
            children: [
              if (status?.path == null && status?.canInstall == true)
                FilledButton(
                  key: CliInstallKeys.prepare,
                  onPressed: state.busy || updateBusy
                      ? null
                      : controller.prepare,
                  child: Text(
                    t(ref, retryInstall ? 'cli.retry' : 'cli.install'),
                  ),
                ),
              TextButton(
                key: CliInstallKeys.refresh,
                onPressed: state.busy ? null : () => controller.refresh(),
                child: Text(
                  t(
                    ref,
                    state.error != null && status == null
                        ? 'cli.retry'
                        : 'cli.refresh',
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
