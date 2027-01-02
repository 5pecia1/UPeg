/// Accent-filled primary action button for the expanded modal.
///
/// Lives outside `expanded_modal_page.dart` so the page stays inside the
/// hand-written Dart file budget; it is shared by the Run action and the
/// in-flight Cancel action, which differ only in colour and label.
library;

import 'package:flutter/material.dart';

import 'package:upeg/src/theme/upeg_theme.dart';

/// Use direct action labels on phone-sized viewports and mobile platforms.
bool expandedModalUsesTouchActions(BuildContext context) {
  final platform = Theme.of(context).platform;
  return MediaQuery.sizeOf(context).width < 600 ||
      platform == TargetPlatform.android ||
      platform == TargetPlatform.iOS ||
      platform == TargetPlatform.fuchsia;
}

class ExpandedModalPrimaryButton extends StatelessWidget {
  const ExpandedModalPrimaryButton({
    required this.label,
    required this.onPressed,
    this.trailingHint,
    this.enabled = true,
    this.loading = false,
    this.emphasized = true,
    super.key,
  });

  final String label;
  final String? trailingHint;
  final VoidCallback onPressed;

  /// When `false`, the button ignores taps and the accent dims so the
  /// user sees the field validators block dispatch.
  final bool enabled;

  /// True while the tool is dispatching — shows an inline spinner so the
  /// user gets in-flight feedback instead of a frozen button.
  final bool loading;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final ink = emphasized ? tokens.onAccent : tokens.activeFg;
    final foreground = enabled ? ink : tokens.fg3;
    return FilledButton(
      onPressed: enabled ? onPressed : null,
      style:
          FilledButton.styleFrom(
            backgroundColor: emphasized ? tokens.accent : tokens.activeBg,
            disabledBackgroundColor: tokens.bg2,
            foregroundColor: ink,
            disabledForegroundColor: tokens.fg3,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            minimumSize: const Size(100, 44),
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(UpegSizing.radius2),
            ),
          ).copyWith(
            side: WidgetStateProperty.resolveWith(
              (states) => BorderSide(
                color: states.contains(WidgetState.focused)
                    ? tokens.focusRing
                    : Colors.transparent,
                width: 2,
              ),
            ),
          ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading) ...[
            SizedBox(
              key: const Key('expanded-modal-run-progress'),
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(foreground),
              ),
            ),
            const SizedBox(width: 8),
          ] else ...[
            Icon(Icons.play_arrow_rounded, size: 20, color: foreground),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15,
                color: foreground,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (trailingHint != null) ...[
            const SizedBox(width: 6),
            Text(
              trailingHint!,
              style: TextStyle(
                fontFamily: upegMonoFontFamily,
                fontFamilyFallback: upegMonoFontFamilyFallback,
                fontSize: 12,
                color: foreground,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
