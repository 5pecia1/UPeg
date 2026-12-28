/// Full-screen webview page for `PinKind::Embed` tools.
///
/// Replaces the embed branch that previously lived inside
/// `ExpandedModalPage`. No Run/Form/Output chrome — the pin IS the
/// browser. SoC: this page owns layout (thin top strip + WebViewPanel)
/// only; platform branching is inside `WebViewPanel`.
library;

import 'package:upeg/src/features/host_attach/host_attach_config_provider.dart';
import 'package:upeg/src/widgets/host_pairing_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/widgets/copy_tool_link_button.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/platform/web_tool_entry.dart';
import 'package:upeg/src/platform/web_tool_history.dart';
import 'package:upeg/src/rust/api/embed.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/embed_resolver_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/expanded_modal/tool_args.dart';
import 'package:upeg/src/widgets/expanded_modal/webview_panel.dart';
import 'package:url_launcher/url_launcher.dart';

class EmbedPage extends ConsumerStatefulWidget {
  const EmbedPage({
    required this.tool,
    this.debugTargetOverride,
    this.focusExternalAction = false,
    this.webEntry,
    this.hostHint,
    super.key,
  });

  final ToolDto tool;
  final bool focusExternalAction;
  final WebToolEntry? webEntry;
  final String? hostHint;

  /// Forwarded to `WebViewPanel` so widget tests can pin the platform
  /// branch without depending on the actual build target.
  final WebViewTarget? debugTargetOverride;

  static Future<void> open(
    BuildContext context,
    ToolDto tool, {
    bool focusExternalAction = false,
  }) {
    return pushToolSurface(
      context,
      tool,
      () => MaterialPageRoute<void>(
        builder: (_) =>
            EmbedPage(tool: tool, focusExternalAction: focusExternalAction),
      ),
    );
  }

  @override
  ConsumerState<EmbedPage> createState() => _EmbedPageState();
}

class _EmbedPageState extends ConsumerState<EmbedPage> {
  EmbedResolutionDto? _resolution;

  @override
  void initState() {
    super.initState();
    final resolve = ref.read(resolveEmbedFnProvider);
    _resolution = resolve(
      toolId: ToolId.parse(widget.tool.id),
      args: ToolArgs.empty,
    );
  }

  Future<void> _openExternally() async {
    final url = _resolution?.url;
    if (url == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final resolution = _resolution;
    return Scaffold(
      backgroundColor: tokens.bg,
      body: Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.escape): _CloseIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            _CloseIntent: CallbackAction<_CloseIntent>(
              onInvoke: (_) {
                Navigator.of(context).pop();
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: !widget.focusExternalAction,
            skipTraversal: true,
            child: SafeArea(
              child: Column(
                children: [
                  _EmbedHeader(
                    tool: widget.tool,
                    title: widget.webEntry?.title,
                    onClose: () => Navigator.of(context).pop(),
                    onOpenExternally: resolution == null
                        ? null
                        : _openExternally,
                    autofocusExternal: widget.focusExternalAction,
                  ),
                  if (widget.webEntry case final entry?)
                    WebEmbedDescription(
                      entry: entry,
                      hostHint: widget.hostHint,
                    ),
                  Expanded(
                    child: resolution == null
                        ? Center(
                            child: Text(
                              t(ref, 'embed.url_unavailable', {
                                'tool_id': widget.tool.id,
                              }),
                              style: TextStyle(color: tokens.fg3),
                            ),
                          )
                        : WebViewPanel(
                            resolution: resolution,
                            transformToolsEmbed:
                                widget.tool.id == 'embed.transform_tools',
                            showTransformToolsLink: false,
                            debugTargetOverride: widget.debugTargetOverride,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CloseIntent extends Intent {
  const _CloseIntent();
}

class _EmbedHeader extends ConsumerWidget {
  const _EmbedHeader({
    required this.tool,
    this.title,
    required this.onClose,
    required this.onOpenExternally,
    required this.autofocusExternal,
  });

  final ToolDto tool;
  final String? title;
  final VoidCallback onClose;
  final VoidCallback? onOpenExternally;
  final bool autofocusExternal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.lineSoft)),
      ),
      child: Row(
        children: [
          Text(
            tool.toolkit.toUpperCase(),
            style: TextStyle(
              fontFamily: upegMonoFontFamily,
              fontFamilyFallback: upegMonoFontFamilyFallback,
              fontSize: 10,
              color: tokens.fg4,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title ??
                  toolMetadata(ref, tool, key: 'label', fallback: tool.label),
              style: TextStyle(color: tokens.fg, fontSize: 13),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          CopyToolLinkButton(toolId: tool.id),
          TextButton(
            key: const Key('embed-page-open-externally'),
            autofocus: autofocusExternal,
            onPressed: onOpenExternally,
            child: Text(t(ref, 'embed.open_externally')),
          ),
          IconButton(
            key: const Key('embed-page-close'),
            tooltip: t(ref, 'modal.header.close'),
            onPressed: onClose,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

/// Public description and host availability for a shared embed link.
class WebEmbedDescription extends ConsumerWidget {
  const WebEmbedDescription({required this.entry, this.hostHint, super.key});

  final WebToolEntry entry;
  final String? hostHint;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          [
            if (entry.description.isNotEmpty) entry.description,
            if (!ref.watch(hostAttachConfigProvider).isConfigured) ?hostHint,
          ].join('\n\n'),
          style: TextStyle(color: context.upeg.fg3),
        ),
        if (entry.requiresHost &&
            !ref.watch(hostAttachConfigProvider).isConfigured)
          const HostPairingButton(),
      ],
    ),
  );
}
