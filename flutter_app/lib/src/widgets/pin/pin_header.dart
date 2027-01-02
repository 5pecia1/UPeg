/// Each pin opens from its title. The move handle remains a separate target.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/pin/pin_keys.dart';
import 'package:upeg/src/widgets/pin_renderers/registry.dart'
    show PinChromeVariant, PinKindChrome;

class PinHeader extends ConsumerStatefulWidget {
  const PinHeader({
    required this.tokens,
    required this.chrome,
    required this.toolId,
    this.toolLabel,
    required this.toolkit,
    this.pinFocused = false,
    this.onOpen,
    this.openLabel,
    super.key,
  }) : assert(onOpen == null || openLabel != null);

  final UpegTokens tokens;
  final PinKindChrome? chrome;
  final String toolId;
  final String? toolLabel;
  final String toolkit;
  final bool pinFocused;
  final VoidCallback? onOpen;
  final String? openLabel;

  @override
  ConsumerState<PinHeader> createState() => _PinHeaderState();
}

class _PinHeaderState extends ConsumerState<PinHeader> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final toolkitLabel = widget.toolkit.isEmpty
        ? ''
        : tMetadata(
            ref,
            'toolkit.${widget.toolkit}.label',
            widget.toolkit.toUpperCase(),
          );
    final transformTools = widget.toolId == 'embed.transform_tools';
    final openLabel = widget.openLabel;
    final hint = [
      ?openLabel,
      widget.toolId,
      if (openLabel == null && toolkitLabel.isNotEmpty) toolkitLabel,
    ].join(' · ');
    final title = Row(
      spacing: 8,
      children: [
        if (transformTools)
          Icon(
            Icons.language_outlined,
            key: pinKindIconKey,
            size: 17,
            color: tokens.fg,
          ),
        Flexible(
          child: Text(
            transformTools
                ? 'Transform.tools'
                : (widget.toolLabel ?? widget.toolId),
            style: TextStyle(
              fontSize: 16,
              height: 1.2,
              color: tokens.fg,
              fontWeight: FontWeight.w700,
              letterSpacing: -.24,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (widget.chrome?.variant == PinChromeVariant.live &&
            widget.toolkit != 'memo')
          Icon(
            Icons.autorenew,
            key: pinLiveIndicatorKey,
            size: 12,
            color: tokens.fg3,
          ),
        if (openLabel != null && (_hovered || _focused || widget.pinFocused))
          ExcludeSemantics(
            child: Icon(Icons.open_in_new, size: 14, color: tokens.activeFg),
          ),
      ],
    );
    return Padding(
      key: pinHeaderKey,
      padding: const EdgeInsets.symmetric(horizontal: UpegSizing.pinInset),
      child: Tooltip(
        message: hint,
        child: widget.onOpen == null
            ? title
            : Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: pinHeaderOpenKey,
                  onTap: widget.onOpen,
                  onHover: (hovering) => setState(() => _hovered = hovering),
                  onFocusChange: (focused) =>
                      setState(() => _focused = focused),
                  focusColor: tokens.activeBg,
                  hoverColor: tokens.activeBg.withValues(alpha: .35),
                  borderRadius: BorderRadius.circular(5),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 28),
                    child: Align(alignment: Alignment.centerLeft, child: title),
                  ),
                ),
              ),
      ),
    );
  }
}
