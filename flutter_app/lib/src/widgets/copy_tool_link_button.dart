import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/platform/web_tool_home.dart';
import 'package:upeg/src/widgets/copy_to_clipboard_button.dart';

final publicToolUrlProvider = Provider<String? Function(String)>(
  (ref) => kIsWeb ? canonicalToolUrl : (_) => null,
);

class CopyToolLinkButton extends ConsumerWidget {
  const CopyToolLinkButton({required this.toolId, super.key});
  final String toolId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(publicToolUrlProvider)(toolId);
    if (url == null) return const SizedBox.shrink();
    return CopyToClipboardButton(
      key: const Key('copy-tool-link'),
      textToCopy: url,
      writer: ref.watch(clipboardWriterProvider),
      tooltip: t(ref, 'share.copy_link'),
      icon: Icons.link,
      successKey: 'share.link_copied',
    );
  }
}
