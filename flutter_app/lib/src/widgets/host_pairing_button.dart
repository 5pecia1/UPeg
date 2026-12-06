import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/widgets/host_attach_section.dart';
import 'package:upeg/src/widgets/no_transition_dialog.dart';

const hostPairingButtonKey = Key('host-pairing-button');
const hostPairingDialogKey = Key('host-pairing-dialog');

class HostPairingButton extends ConsumerWidget {
  const HostPairingButton({this.compact = false, super.key});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) => TextButton(
    key: hostPairingButtonKey,
    style: compact
        ? TextButton.styleFrom(
            minimumSize: Size.zero,
            padding: const EdgeInsets.symmetric(vertical: 4),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          )
        : null,
    onPressed: () async {
      final previousFocus = FocusManager.instance.primaryFocus;
      final parentFocus = Focus.maybeOf(context);
      await showNoTransitionDialog<void>(
        context: context,
        builder: (dialogContext) => Consumer(
          builder: (context, dialogRef, _) => AlertDialog(
            key: hostPairingDialogKey,
            title: Text(t(dialogRef, 'host_attach.open_pairing')),
            content: const SingleChildScrollView(
              child: SizedBox(width: 440, child: HostAttachSection()),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(t(dialogRef, 'settings.close')),
              ),
            ],
          ),
        ),
      );
      if (previousFocus?.context != null) {
        previousFocus?.requestFocus();
      } else if (parentFocus?.context != null) {
        parentFocus?.requestFocus();
      }
    },
    child: Text(t(ref, 'host_attach.open_pairing')),
  );
}
