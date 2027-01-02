/// The `.cell` shell of a pin: border, keyboard focus
/// ring, and the per-kind silhouette treatment applied to the body slot.
library;

import 'package:flutter/material.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/pin/pin_keys.dart';
import 'package:upeg/src/widgets/board_canvas/peg_mount.dart';
import 'package:upeg/src/widgets/pin_renderers/registry.dart'
    show PinChromeVariant;

const double _pinRadius = 15;

/// Keyboard-focus ring thickness (WCAG 2.4.13 asks for ≥2px).
const double _focusRingWidth = 2;

/// Gap between the pin border and the focus ring. The ring floats
/// OUTSIDE the pin so it is painted against the board background —
/// `tokens.focusRing` guarantees contrast there no matter what
/// `pinColorOverride` did to the pin border itself.
const double _focusRingOffset = 2;

/// Height of the accent strip along the top of the `frame` variant's
/// body wrapper (mimics a webview toolbar).
const double _frameStripHeight = 4;

/// Alpha applied to `accentColor` for the `frame` variant's top strip.
const double _frameStripAlpha = 0.16;

/// Border width around the `frame` variant's body wrapper.
const double _frameBorderWidth = 1;

/// The `.cell` shell — surface and line border.
class PinChrome extends StatelessWidget {
  const PinChrome({
    required this.tokens,
    required this.focused,
    required this.borderColor,
    required this.slot,
    required this.clipContent,
    required this.compact,
    required this.reserveMountSpace,
    required this.header,
    this.mount,
    required this.body,
    required this.footer,
    super.key,
  });

  final UpegTokens tokens;
  final bool focused;
  final Color? borderColor;
  final (int, int) slot;
  final bool clipContent;
  final bool compact;
  final bool reserveMountSpace;
  final Widget header;
  final Widget? mount;
  final Widget body;
  final Widget footer;

  @override
  Widget build(BuildContext context) {
    final mountSpace = reserveMountSpace ? -PegMountMetrics.top : 0.0;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      // The focus ring floats OUTSIDE the pin bounds (offset + width);
      // the board grid stack already uses `Clip.none`, so the ring
      // survives up the tree.
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: EdgeInsets.only(top: mountSpace),
          child: Container(
            key: pinChromeContainerKey,
            decoration: BoxDecoration(
              color: tokens.surface,
              border: borderColor == null
                  ? null
                  : Border.all(color: borderColor!),
              borderRadius: BorderRadius.circular(_pinRadius),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? .28 : .09),
                  offset: const Offset(0, 1),
                  blurRadius: 2,
                ),
                BoxShadow(
                  color: tokens.fg.withValues(alpha: dark ? 0 : .10),
                  offset: const Offset(0, 4),
                  blurRadius: 8,
                  spreadRadius: -1,
                ),
              ],
            ),
            padding: EdgeInsets.only(top: compact ? 12 : 17),
            clipBehavior: clipContent ? Clip.antiAlias : Clip.none,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                Expanded(child: body),
                footer,
              ],
            ),
          ),
        ),
        // Keyboard-focus ring: ≥2px, offset outside the pin border, in
        // a token whose contrast against the board background is
        // guaranteed for both themes — independent of both the accent
        // choice and any `pinColorOverride` on the border underneath.
        if (focused)
          Positioned.fill(
            left: -(_focusRingWidth + _focusRingOffset),
            top: mountSpace - (_focusRingWidth + _focusRingOffset),
            right: -(_focusRingWidth + _focusRingOffset),
            bottom: -(_focusRingWidth + _focusRingOffset),
            child: IgnorePointer(
              child: DecoratedBox(
                key: pinFocusRingKey,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: tokens.focusRing,
                    width: _focusRingWidth,
                  ),
                  borderRadius: BorderRadius.circular(
                    _pinRadius + _focusRingOffset,
                  ),
                ),
              ),
            ),
          ),
        // Paint last so the stem can reach the socket above the clipped face.
        if (mount case final grip?)
          Positioned(
            // Pointer-down inserts the focus ring before this child. Preserve
            // the recognizer that already owns the pointer through that frame.
            key: const Key('pin-mount'),
            left: 0,
            right: 0,
            top: mountSpace + PegMountMetrics.top,
            child: TweenAnimationBuilder<double>(
              // A newly placed grip seats over its socket. Keep the pointer
              // target fixed and never animate initial board population.
              key: ValueKey(slot),
              tween: Tween(
                begin: focused && !MediaQuery.disableAnimationsOf(context)
                    ? 1.28
                    : 1.0,
                end: 1.0,
              ),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutExpo,
              child: Center(
                child: SizedBox(
                  width: PegMountMetrics.width,
                  height: PegMountMetrics.height,
                  child: grip,
                ),
              ),
              builder: (context, value, child) => Transform.scale(
                scale: value,
                alignment: const Alignment(0, -1.28),
                transformHitTests: false,
                child: child,
              ),
            ),
          ),
      ],
    );
  }
}

/// Applies the [PinKindChrome] silhouette treatment to the body slot.
///
/// `button`/`live` variants carry their entire chrome in the header
/// (tint / refresh glyph) and leave the body untouched. `output`
/// wraps the body in a `surface2` panel (readout emphasis); `frame`
/// wraps it in a thin bordered viewport with a top accent strip
/// (webview emphasis). Applied uniformly whether the body is the
/// default `PinBody` or a caller-supplied `bodyOverride` — Embed-kind
/// pins get the `frame` treatment either way.
///
/// Deliberately never sets `clipBehavior`: `PinChrome` already skips
/// clipping the outer shell when `bodyOverride` is present (Embed's
/// live `WebViewPanel` misbehaves under a clip), so this wrapper
/// leaves the default `Clip.none` too instead of reintroducing it.
Widget pinBodyChrome({
  required PinChromeVariant? variant,
  required UpegTokens tokens,
  required Color accentColor,
  required bool hasPlainEmbedFace,
  required Widget child,
}) {
  switch (variant) {
    case PinChromeVariant.output:
      return KeyedSubtree(key: pinOutputPanelKey, child: child);
    case PinChromeVariant.frame:
      if (hasPlainEmbedFace) {
        return KeyedSubtree(key: pinEmbedFrameKey, child: child);
      }
      return Container(
        key: pinEmbedFrameKey,
        decoration: BoxDecoration(
          border: Border.all(color: tokens.lineSoft, width: _frameBorderWidth),
          borderRadius: BorderRadius.circular(UpegSizing.radius1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: _frameStripHeight,
              color: accentColor.withValues(alpha: _frameStripAlpha),
            ),
            Expanded(child: child),
          ],
        ),
      );
    case PinChromeVariant.button:
    case PinChromeVariant.live:
    case null:
      return child;
  }
}
