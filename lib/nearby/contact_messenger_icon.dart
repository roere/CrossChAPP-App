import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Small code-drawn messenger symbols, using the existing action icon theme.
class ContactMessengerIcon extends StatelessWidget {
  const ContactMessengerIcon({super.key, required this.signal});
  final bool signal;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final base = theme.color ?? const Color(0xff000000);
    final color = base.withValues(alpha: base.a * (theme.opacity ?? 1));
    return SizedBox.square(
      dimension: theme.size ?? 24,
      child: CustomPaint(painter: _MessengerPainter(signal, color)),
    );
  }
}

class _MessengerPainter extends CustomPainter {
  const _MessengerPainter(this.signal, this.color);
  final bool signal;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (signal) {
      for (var i = 0; i < 16; i++) {
        canvas.drawArc(
          const Rect.fromLTWH(1.7, 1.7, 20.6, 20.6),
          i * math.pi / 8,
          math.pi / 16,
          false,
          paint..strokeWidth = 1.3,
        );
      }
      canvas.drawPath(
        Path()
          ..moveTo(6, 17)
          ..cubicTo(2, 11, 6, 5, 12, 5)
          ..cubicTo(22, 5, 22, 19, 12, 19)
          ..cubicTo(10, 19, 9, 18.5, 8, 18)
          ..lineTo(4.5, 19.5)
          ..close(),
        paint..strokeWidth = 1.7,
      );
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(4, 17)
          ..cubicTo(-1, 10, 5, 2, 12, 2)
          ..cubicTo(25, 2, 25, 22, 12, 22)
          ..cubicTo(9, 22, 7, 21, 6, 20)
          ..lineTo(2, 22)
          ..close(),
        paint,
      );
      canvas.drawPath(
        Path()
          ..moveTo(8, 6.5)
          ..lineTo(9.8, 10)
          ..lineTo(8.5, 11.3)
          ..quadraticBezierTo(10, 14, 12.7, 15.5)
          ..lineTo(14, 14.2)
          ..lineTo(17.5, 16)
          ..quadraticBezierTo(16.5, 20, 12, 17)
          ..quadraticBezierTo(6, 13, 6, 9)
          ..quadraticBezierTo(6, 7, 8, 6.5)
          ..close(),
        paint..strokeWidth = 1.3,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MessengerPainter oldDelegate) =>
      signal != oldDelegate.signal || color != oldDelegate.color;
}
