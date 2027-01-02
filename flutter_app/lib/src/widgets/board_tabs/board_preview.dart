import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/brand/upeg_logo_geometry.g.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/state/layout_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

/// A small, non-interactive view of the first rows of a board's real layout.
class BoardPreview extends ConsumerWidget {
  const BoardPreview({required this.boardKey, required this.active, super.key});

  final String boardKey;
  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(
      layoutProvider(LayoutQuery.all(BoardKey.parse(boardKey))),
    );
    return ExcludeSemantics(
      child: SizedBox(
        width: 52,
        height: 36,
        child: CustomPaint(
          painter: BoardPreviewPainter(snapshot: layout.value, active: active),
        ),
      ),
    );
  }
}

class BoardPreviewPainter extends CustomPainter {
  const BoardPreviewPainter({required this.snapshot, required this.active});

  final LayoutSnapshotDto? snapshot;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final panel = RRect.fromRectAndRadius(bounds, const Radius.circular(4));
    canvas.drawRRect(panel, Paint()..color = UpegTokens.navigation);
    canvas.drawRRect(
      panel,
      Paint()
        ..color =
            (active
                    ? UpegTokens.navigationHighlight
                    : UpegTokens.navigationMuted)
                .withValues(alpha: active ? .7 : .35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final data = snapshot;
    if (data == null) return;
    canvas.save();
    canvas.clipRRect(panel);
    const inset = 4.0;
    const rows = 4;
    // The real board has six columns. Clamp malformed dimensions and clip
    // off-screen placements instead of scaling the entire board to fit.
    final columns = data.boardCols.clamp(1, 12);
    final cellWidth = (size.width - inset * 2) / columns;
    final cellHeight = (size.height - inset * 2) / rows;
    final hole = Paint()
      ..color = UpegTokens.navigationMuted.withValues(alpha: .45);
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < columns; x++) {
        canvas.drawCircle(
          Offset(inset + (x + .5) * cellWidth, inset + (y + .5) * cellHeight),
          .8,
          hole,
        );
      }
    }
    final tile = Paint()
      ..color =
          (active
                  ? const Color(upegLogoOrangeArgb)
                  : UpegTokens.navigationMuted)
              .withValues(alpha: active ? .9 : .75);
    for (final p in data.placements) {
      if (p.w <= 0 ||
          p.h <= 0 ||
          p.x >= columns ||
          p.y >= rows ||
          p.x + p.w <= 0 ||
          p.y + p.h <= 0) {
        continue;
      }
      final left = p.x.clamp(0, columns);
      final top = p.y.clamp(0, rows);
      final right = (p.x + p.w).clamp(0, columns);
      final bottom = (p.y + p.h).clamp(0, rows);
      final rect = Rect.fromLTRB(
        inset + left * cellWidth + .8,
        inset + top * cellHeight + .8,
        inset + right * cellWidth - .8,
        inset + bottom * cellHeight - .8,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(1.5)),
        tile,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(BoardPreviewPainter oldDelegate) =>
      oldDelegate.snapshot != snapshot || oldDelegate.active != active;
}
