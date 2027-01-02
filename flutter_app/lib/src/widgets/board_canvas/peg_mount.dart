import 'package:flutter/material.dart';
import 'package:upeg/src/brand/upeg_logo_geometry.g.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_canvas/board_grid_metrics.dart';

export 'package:upeg/src/widgets/board_canvas/pegboard_dots.dart'
    show PegboardSheet;
export 'package:upeg/src/widgets/board_canvas/board_grid_metrics.dart'
    show PegMountMetrics;

/// The card's centered fastening tab and the pin's colored cap.
class PegMount extends StatelessWidget {
  const PegMount({
    this.paintKey,
    this.color,
    this.face,
    this.active = false,
    this.showCap = true,
    super.key,
  });

  final Key? paintKey;
  final Color? color;
  final Color? face;
  final bool active;
  final bool showCap;

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: paintKey,
    size: const Size(PegMountMetrics.width, PegMountMetrics.height),
    painter: PegMountPainter(
      head: color ?? const Color(upegLogoOrangeArgb),
      face: face ?? context.upeg.surface,
      active: active,
      showCap: showCap,
    ),
  );
}

class PegMountPainter extends CustomPainter {
  const PegMountPainter({
    required this.head,
    required this.face,
    required this.active,
    required this.showCap,
  });

  final Color head;
  final Color face;
  final bool active;
  final bool showCap;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final paint = Paint()..color = face;
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTWH(x - 15, 6, 30, 13),
        topLeft: const Radius.circular(11),
        topRight: const Radius.circular(11),
      ),
      paint,
    );
    if (!showCap) return;
    final center = Offset(x, PegMountMetrics.dotY);
    final radius = active ? 5.25 : 4.5;
    if (active) {
      canvas.drawCircle(
        center,
        radius + 2,
        paint..color = Color.lerp(face, head, .32)!,
      );
    }
    final bounds = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      paint
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [head, Color.lerp(head, Colors.black, .18)!],
          stops: const [.65, 1],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(PegMountPainter oldDelegate) =>
      head != oldDelegate.head ||
      face != oldDelegate.face ||
      active != oldDelegate.active ||
      showCap != oldDelegate.showCap;
}
