/// Accent-filled primary action button for the expanded modal.
///
/// Lives outside `expanded_modal_page.dart` so the page stays inside the
/// hand-written Dart file budget; it is shared by the Run action and the
/// in-flight Cancel action, which differ only in colour and label.
library;

import 'package:flutter/material.dart';

import 'package:upeg/src/theme/upeg_theme.dart';

class ExpandedModalPrimaryButton extends StatelessWidget {
  const ExpandedModalPrimaryButton({
    required this.label,
    required this.onPressed,
    this.trailingHint,
    this.enabled = true,
    this.loading = false,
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

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final tintedBg = enabled
        ? tokens.accent
        : tokens.accent.withValues(alpha: 0.4);
    return FilledButton(
      onPressed: enabled ? onPressed : null,
      style:
          FilledButton.styleFrom(
            backgroundColor: tintedBg,
            disabledBackgroundColor: tintedBg,
            foregroundColor: tokens.onAccent,
            disabledForegroundColor: tokens.onAccent,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            minimumSize: Size.zero,
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(UpegSizing.radius1),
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
                valueColor: AlwaysStoppedAnimation<Color>(tokens.onAccent),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Text(
            label,
            style: TextStyle(
              fontFamily: upegMonoFontFamily,
              fontFamilyFallback: upegMonoFontFamilyFallback,
              fontSize: 12,
              color: tokens.onAccent,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (trailingHint != null) ...[
            const SizedBox(width: 6),
            Text(
              trailingHint!,
              style: TextStyle(
                fontFamily: upegMonoFontFamily,
                fontFamilyFallback: upegMonoFontFamilyFallback,
                fontSize: 10,
                color: tokens.onAccent,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
