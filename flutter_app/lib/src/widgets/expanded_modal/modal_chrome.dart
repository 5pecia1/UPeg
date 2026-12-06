/// Header, footer, and pin action shared by the expanded modal shell.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/widgets/copy_tool_link_button.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/current_board_provider.dart';
import 'package:upeg/src/state/pegboard_mutations_provider.dart';
import 'package:upeg/src/state/pin_provider.dart' show PinKey;
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/expanded_modal/kind_badge.dart';

const String _sourcePrefixKey = 'modal.footer.source_prefix';
const String _toolkitPrefixKey = 'modal.footer.toolkit_prefix';
const String _invokerPrefixKey = 'modal.footer.invoker_prefix';

class ExpandedModalHeader extends ConsumerWidget {
  const ExpandedModalHeader({
    required this.tokens,
    required this.tool,
    this.onClose,
    this.title,
    this.allowShare = true,
    super.key,
  });

  final UpegTokens tokens;
  final ToolDto tool;
  final VoidCallback? onClose;
  final String? title;
  final bool allowShare;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasShareUrl =
        allowShare && ref.watch(publicToolUrlProvider)(tool.id) != null;
    final label = Text(
      title ?? toolMetadata(ref, tool, key: 'label', fallback: tool.label),
      style: TextStyle(
        fontFamily: upegMonoFontFamily,
        fontFamilyFallback: upegMonoFontFamilyFallback,
        fontSize: 13,
        color: tokens.fg,
        fontWeight: FontWeight.w500,
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.lineSoft)),
      ),
      child: Row(
        children: [
          Icon(iconForTool(tool), color: tokens.accent, size: 14),
          const SizedBox(width: 10),
          if (hasShareUrl)
            Flexible(child: Semantics(header: true, child: label))
          else if (title == null)
            label
          else
            Expanded(child: Semantics(header: true, child: label)),
          if (title == null && tool.label != tool.id) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                tool.id,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: upegMonoFontFamily,
                  fontFamilyFallback: upegMonoFontFamilyFallback,
                  fontSize: 10,
                  color: tokens.fg3,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ],
          const SizedBox(width: 8),
          KindBadge(pinKind: tool.pinKind),
          if (hasShareUrl) ...[
            const SizedBox(width: 8),
            CopyToolLinkButton(toolId: tool.id),
          ] else if (title == null)
            const Spacer()
          else
            const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('expanded-modal-close-btn'),
            style:
                OutlinedButton.styleFrom(
                  foregroundColor: tokens.fg2,
                  side: BorderSide(color: tokens.line),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(UpegSizing.radius1),
                  ),
                  minimumSize: const Size(0, 28),
                  textStyle: const TextStyle(
                    fontFamily: upegMonoFontFamily,
                    fontFamilyFallback: upegMonoFontFamilyFallback,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ).copyWith(
                  side: _keyboardFocusBorder(tokens, unfocused: tokens.line),
                ),
            onPressed: onClose ?? () => Navigator.of(context).pop(),
            child: Text(t(ref, 'modal.header.close')),
          ),
        ],
      ),
    );
  }
}

class ExpandedModalFooter extends ConsumerWidget {
  const ExpandedModalFooter({
    required this.tokens,
    required this.tool,
    this.onPin,
    this.pinEnabled = true,
    this.editingPin = false,
    required this.infoOpen,
    required this.infoFocusNode,
    required this.onToggleInfo,
    super.key,
  });

  final UpegTokens tokens;
  final ToolDto tool;
  final VoidCallback? onPin;
  final bool pinEnabled;
  final bool editingPin;
  final bool infoOpen;
  final FocusNode infoFocusNode;
  final VoidCallback onToggleInfo;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: tokens.lineSoft)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Semantics(
              expanded: infoOpen,
              child: TextButton(
                key: const Key('expanded-modal-tool-info-btn'),
                focusNode: infoFocusNode,
                style: TextButton.styleFrom(
                  foregroundColor: tokens.fg2,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: const Size(0, 24),
                  textStyle: const TextStyle(
                    fontFamily: upegMonoFontFamily,
                    fontFamilyFallback: upegMonoFontFamilyFallback,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ).copyWith(side: _keyboardFocusBorder(tokens)),
                onPressed: onToggleInfo,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(t(ref, 'modal.footer.tool_info')),
                    Icon(
                      infoOpen ? Icons.expand_less : Icons.expand_more,
                      size: 16,
                    ),
                  ],
                ),
              ),
            ),
            const Spacer(),
            TextButton(
              key: const Key('expanded-modal-pin-btn'),
              style: TextButton.styleFrom(
                foregroundColor: tokens.accent,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: const Size(0, 24),
                textStyle: const TextStyle(
                  fontFamily: upegMonoFontFamily,
                  fontFamilyFallback: upegMonoFontFamilyFallback,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ).copyWith(side: _keyboardFocusBorder(tokens)),
              onPressed: pinEnabled
                  ? onPin ??
                        () => pinToolFromModal(
                          context: context,
                          ref: ref,
                          tool: tool,
                        )
                  : null,
              child: Text(
                t(
                  ref,
                  editingPin ? 'modal.pin.add_new' : 'modal.pin.add_to_board',
                ),
              ),
            ),
          ],
        ),
        if (infoOpen)
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              RichText(
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: t(ref, _sourcePrefixKey),
                      style: TextStyle(color: tokens.fg3, fontSize: 10),
                    ),
                    TextSpan(
                      text: sourceDtoLabel(tool.source),
                      style: TextStyle(color: tokens.fg3, fontSize: 10),
                    ),
                  ],
                ),
              ),
              Text(
                '${t(ref, _toolkitPrefixKey)}${tool.toolkit}',
                style: TextStyle(color: tokens.fg3, fontSize: 10),
              ),
              Text(
                '${t(ref, _invokerPrefixKey)}${invokerDtoLabel(tool.invoker)}',
                style: TextStyle(color: tokens.fg3, fontSize: 10),
              ),
            ],
          ),
      ],
    ),
  );
}

WidgetStateProperty<BorderSide> _keyboardFocusBorder(
  UpegTokens tokens, {
  Color unfocused = Colors.transparent,
}) => WidgetStateProperty.resolveWith(
  (states) => BorderSide(
    color: states.contains(WidgetState.focused) ? tokens.focusRing : unfocused,
  ),
);

Future<PinKey?> pinToolFromModal({
  required BuildContext context,
  required WidgetRef ref,
  required ToolDto tool,
  bool notifySuccess = true,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final boardKey = ref.read(currentBoardKeyProvider);
  if (boardKey == null) {
    messenger.showSnackBar(
      SnackBar(content: Text(tRead(ref, 'modal.pin.no_active_board'))),
    );
    return null;
  }
  PinId? pinId;
  try {
    pinId = await ref
        .read(pegboardMutationsProvider)
        .pin(boardKey, ToolId.parse(tool.id));
  } on Object catch (error) {
    if (!context.mounted) return null;
    messenger.showSnackBar(
      SnackBar(
        content: Text(tRead(ref, 'modal.pin.failed', {'msg': '$error'})),
      ),
    );
    return null;
  }
  if (pinId == null) {
    if (context.mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text(tRead(ref, 'modal.pin.failed_generic'))),
      );
    }
    return null;
  }
  if (!context.mounted) return (boardKey, pinId);
  if (notifySuccess) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          tRead(ref, 'modal.pin.success', {
            'tool_id': tool.id,
            'board': boardKey.value,
          }),
        ),
      ),
    );
  }
  return (boardKey, pinId);
}
