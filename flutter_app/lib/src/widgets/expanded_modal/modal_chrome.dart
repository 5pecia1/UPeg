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
    final label =
        title ?? toolMetadata(ref, tool, key: 'label', fallback: tool.label);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 480;
        return Container(
          padding: EdgeInsets.fromLTRB(compact ? 14 : 24, 14, 12, 14),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: tokens.lineSoft)),
          ),
          child: Row(
            children: [
              if (!compact) ...[
                Icon(iconForTool(tool), color: tokens.accent, size: 24),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Tooltip(
                        message: label,
                        excludeFromSemantics: true,
                        child: Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                    ),
                    if (title == null && tool.label != tool.id)
                      Text(
                        tool.id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: upegMonoFontFamily,
                          fontFamilyFallback: upegMonoFontFamilyFallback,
                          fontSize: 12,
                          color: tokens.fg3,
                        ),
                      ),
                  ],
                ),
              ),
              if (!compact) ...[
                const SizedBox(width: 8),
                KindBadge(pinKind: tool.pinKind),
                const SizedBox(width: 10),
              ],
              if (hasShareUrl) CopyToolLinkButton(toolId: tool.id),
              IconButton(
                key: const Key('expanded-modal-close-btn'),
                tooltip: t(ref, 'modal.header.close'),
                icon: Icon(Icons.close_rounded, color: tokens.fg2, size: 22),
                style: IconButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  visualDensity: VisualDensity.standard,
                ).copyWith(side: _keyboardFocusBorder(tokens)),
                onPressed: onClose ?? () => Navigator.of(context).pop(),
              ),
            ],
          ),
        );
      },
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
    this.emphasizePin = false,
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
  final bool emphasizePin;
  final bool infoOpen;
  final FocusNode infoFocusNode;
  final VoidCallback onToggleInfo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final board = ref.watch(currentBoardTitleProvider);
    final label = board == null
        ? t(ref, editingPin ? 'modal.pin.add_new' : 'modal.pin.add_to_board')
        : t(ref, editingPin ? 'workspace.pin_copy' : 'directory.pin_target', {
            'board': board,
          });
    final info = t(ref, 'modal.footer.tool_info');
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxWidth < 460 ||
            MediaQuery.textScalerOf(context).scale(14) > 20;
        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 20,
            vertical: 10,
          ),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: tokens.lineSoft)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
                        minimumSize: const Size(44, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        visualDensity: VisualDensity.standard,
                      ).copyWith(side: _keyboardFocusBorder(tokens)),
                      onPressed: onToggleInfo,
                      child: compact
                          ? Tooltip(
                              message: info,
                              child: const Icon(
                                Icons.info_outline_rounded,
                                size: 21,
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(info),
                                const SizedBox(width: 4),
                                Icon(
                                  infoOpen
                                      ? Icons.expand_less
                                      : Icons.expand_more,
                                  size: 18,
                                ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        key: const Key('expanded-modal-pin-btn'),
                        style:
                            TextButton.styleFrom(
                              foregroundColor: emphasizePin
                                  ? tokens.onAccent
                                  : tokens.activeFg,
                              backgroundColor: emphasizePin
                                  ? tokens.accent
                                  : tokens.activeBg,
                              minimumSize: const Size(44, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              visualDensity: VisualDensity.standard,
                            ).copyWith(
                              side: _keyboardFocusBorder(
                                tokens,
                                unfocused: Colors.transparent,
                              ),
                            ),
                        onPressed: pinEnabled
                            ? onPin ??
                                  () => pinToolFromModal(
                                    context: context,
                                    ref: ref,
                                    tool: tool,
                                  )
                            : null,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.push_pin_outlined, size: 17),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (infoOpen)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (compact) KindBadge(pinKind: tool.pinKind),
                      Text(
                        '${t(ref, _sourcePrefixKey)}${sourceDtoLabel(tool.source)}',
                        style: theme.bodySmall,
                      ),
                      Text(
                        '${t(ref, _toolkitPrefixKey)}${tool.toolkit}',
                        style: theme.bodySmall,
                      ),
                      Text(
                        '${t(ref, _invokerPrefixKey)}${invokerDtoLabel(tool.invoker)}',
                        style: theme.bodySmall,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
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
            'board': ref.read(boardTitleProvider(boardKey)),
          }),
        ),
      ),
    );
  }
  return (boardKey, pinId);
}
