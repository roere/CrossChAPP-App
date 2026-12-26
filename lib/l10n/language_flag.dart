import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// Bounded vector artwork travels inside the atomic AppBase language snapshot.
/// Only filled polygons are supported: no URLs, scripts, fonts or extra fetches.
class LanguageFlag {
  const LanguageFlag(this.width, this.height, this.layers);
  final double width, height;
  final List<({Color color, List<Offset> points})> layers;

  factory LanguageFlag.decode(String source) {
    if (utf8.encode(source).length > 16384) {
      throw const FormatException('language_flag_size');
    }
    final value = jsonDecode(source);
    if (value is! Map ||
        value.length != 4 ||
        value['version'] != 1 ||
        value['width'] is! num ||
        value['height'] is! num ||
        value['layers'] is! List) {
      throw const FormatException('language_flag_schema');
    }
    final width = (value['width'] as num).toDouble();
    final height = (value['height'] as num).toDouble();
    final raw = value['layers'] as List;
    if (!width.isFinite ||
        !height.isFinite ||
        width < 1 ||
        width > 1000 ||
        height < 1 ||
        height > 1000 ||
        raw.isEmpty ||
        raw.length > 64) {
      throw const FormatException('language_flag_bounds');
    }
    final layers = <({Color color, List<Offset> points})>[];
    for (final layer in raw) {
      if (layer is! Map ||
          layer.length != 2 ||
          layer['color'] is! String ||
          !RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(layer['color'] as String) ||
          layer['points'] is! List) {
        throw const FormatException('language_flag_layer');
      }
      final points = layer['points'] as List;
      if (points.length < 3 || points.length > 64) {
        throw const FormatException('language_flag_points');
      }
      final offsets = <Offset>[];
      for (final point in points) {
        if (point is! List ||
            point.length != 2 ||
            point.any((n) => n is! num || !n.isFinite) ||
            point[0] < 0 ||
            point[0] > width ||
            point[1] < 0 ||
            point[1] > height) {
          throw const FormatException('language_flag_point');
        }
        offsets.add(
          Offset((point[0] as num).toDouble(), (point[1] as num).toDouble()),
        );
      }
      layers.add((
        color: Color(
          0xff000000 |
              int.parse((layer['color'] as String).substring(1), radix: 16),
        ),
        points: List.unmodifiable(offsets),
      ));
    }
    return LanguageFlag(width, height, List.unmodifiable(layers));
  }
}

class LanguageFlagIcon extends StatelessWidget {
  const LanguageFlagIcon({super.key, required this.flag, this.size = 24});
  final LanguageFlag flag;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _FlagPainter(flag)),
  );
}

class _FlagPainter extends CustomPainter {
  const _FlagPainter(this.flag);
  final LanguageFlag flag;
  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final circle = Path()..addOval(bounds.deflate(.6));
    canvas.drawShadow(circle, const Color(0x70000000), 1.5, true);
    canvas.save();
    canvas.clipPath(circle);
    canvas.save();
    canvas.scale(size.width / flag.width, size.height / flag.height);
    for (final layer in flag.layers) {
      final path = Path()..addPolygon(layer.points, true);
      canvas.drawPath(path, Paint()..color = layer.color);
    }
    canvas.restore();
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x88ffffff), Color(0x00ffffff), Color(0x60000000)],
          stops: [0, .45, 1],
        ).createShader(bounds),
    );
    canvas.drawOval(
      Rect.fromLTWH(
        size.width * .17,
        size.height * .08,
        size.width * .65,
        size.height * .35,
      ),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x88ffffff), Color(0x00ffffff)],
        ).createShader(bounds),
    );
    canvas.restore();
    canvas.drawPath(
      circle,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..color = const Color(0x50000000),
    );
  }

  @override
  bool shouldRepaint(_FlagPainter oldDelegate) =>
      !identical(flag, oldDelegate.flag);
}
