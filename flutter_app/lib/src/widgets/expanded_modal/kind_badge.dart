/// Small coloured chip rendering [`PinKindDto`].
///
/// Lives next to the modal; the modal header and the palette rows draw it,
/// while the Pin widget shows its kind as a header icon instead (see
/// `widgets/pin.dart`). Both share the colour table in
/// `UpegTokens.pinKindColor` so a future palette change touches one
/// place.
///
/// [iconForTool] sits in the same file so the header builder can read
/// "what icon goes with this kind?" without dragging in a separate
/// import — the answer is just a Material icon constant per kind, no
/// FRB hop needed.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/theme/tool_icons.dart';

/// Prefer the same toolkit icon used by search and the board, with
/// a kind-specific fallback for custom toolkits.
IconData iconForTool(ToolDto tool) {
  final icon = toolkitIcon(tool.toolkit);
  if (icon != Icons.extension_outlined) return icon;
  switch (tool.pinKind) {
    case PinKindDto.inline:
      return Icons.flash_on;
    case PinKindDto.launcher:
      return Icons.launch;
    case PinKindDto.live:
      return Icons.bolt;
    case PinKindDto.action:
      return Icons.play_arrow;
    case PinKindDto.embed:
      return Icons.web;
    case PinKindDto.controlledEmbed:
      return Icons.web_asset;
    case PinKindDto.chain:
      return Icons.link;
    case PinKindDto.llm:
      return Icons.psychology;
  }
}

/// Small kind-coloured chip rendering the PinKind label ("INLINE",
/// "LAUNCHER", …). Reuses `UpegTokens.pinKindColor` so the colour
/// table stays in one place.
class KindBadge extends ConsumerWidget {
  const KindBadge({required this.pinKind, super.key});

  final PinKindDto pinKind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    final color = tokens.pinKindColor(UpegPinKind.fromDto(pinKind));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(UpegSizing.radius1),
      ),
      child: Text(
        tMetadata(
          ref,
          'workspace.kind.${pinKind.name}',
          UpegPinKind.fromDto(pinKind).label,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: 11,
          letterSpacing: 0.1,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
