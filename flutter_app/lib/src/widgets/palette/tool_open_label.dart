import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

/// The entire result row opens the tool. Keep one accessible button and
/// one focus stop for that action, separate from pinning a copy.
class ToolOpenLabel extends ConsumerWidget {
  const ToolOpenLabel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ink = context.upeg.accent;
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              t(ref, 'directory.open_short'),
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: ink),
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.arrow_forward_rounded, size: 16, color: ink),
        ],
      ),
    );
  }
}
