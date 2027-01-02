/// The pin footer: running spinner, stale dot and restored-result badge.
///
/// The status area is only present when there is a status to show.
library;

import 'package:flutter/material.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/pin/pin_keys.dart';

/// Font size of the restored-result badge.
const double _restoredBadgeFontSize = 11;

/// Minimum status row height, scaled with the user's text size.
const double _footerContentMinHeight = 14;

/// Gap between the footer's status markers.
const double _footerMarkerGap = 6;

class PinFooter extends StatelessWidget {
  const PinFooter({
    required this.tokens,
    required this.restoredLabel,
    required this.runningLabel,
    required this.staleLabel,
    required this.stale,
    required this.running,
    super.key,
  });

  final UpegTokens tokens;

  /// Pre-localised "result saved · N ago" badge copy for a restored result;
  /// null hides the badge (fresh result or no result). Lives in the
  /// footer (not the body) so it never competes with output rows for
  /// the pin's fixed body height.
  final String? restoredLabel;

  final String runningLabel;
  final String staleLabel;
  final bool stale;
  final bool running;

  @override
  Widget build(BuildContext context) {
    if (!running && !stale && restoredLabel == null) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(
        UpegSizing.pinInset,
        3,
        UpegSizing.pinInset,
        7,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: tokens.lineSoft)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: MediaQuery.textScalerOf(
            context,
          ).scale(_footerContentMinHeight),
        ),
        child: Row(
          spacing: _footerMarkerGap,
          children: [
            if (running)
              Tooltip(
                message: runningLabel,
                child: SizedBox(
                  key: const Key('pin-running-indicator'),
                  width: 8,
                  height: 8,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    valueColor: AlwaysStoppedAnimation<Color>(tokens.accent),
                  ),
                ),
              ),
            if (stale)
              Tooltip(
                message: staleLabel,
                child: Container(
                  key: const Key('pin-stale-dot'),
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    // fg3, not fg4: the stale dot is always-visible status
                    // information and must clear the WCAG non-text minimum
                    // (UpegTokens.minNonTextContrast) against the surface.
                    color: tokens.fg3,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            if (running || stale)
              Flexible(
                child: Tooltip(
                  message: running && stale
                      ? '$runningLabel · $staleLabel'
                      : running
                      ? runningLabel
                      : staleLabel,
                  child: Text(
                    stale ? staleLabel : runningLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.fg3,
                      fontSize: 11,
                      height: 1,
                    ),
                  ),
                ),
              ),
            // The restored badge shrinks and
            // ellipsises, so a long "result saved · N ago" never pushes the
            // footer past the edge of a narrow pin.
            if (restoredLabel != null)
              Flexible(
                child: Tooltip(
                  message: restoredLabel!,
                  child: Text(
                    restoredLabel!,
                    key: pinRestoredBadgeKey,
                    style: TextStyle(
                      fontSize: _restoredBadgeFontSize,
                      height: 1,
                      // fg3, not fg4: always-visible status text must clear
                      // the large-text contrast floor against the surface.
                      color: tokens.fg3,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
