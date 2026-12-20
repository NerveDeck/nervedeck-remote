/// A theme's backdrop: a base colour, then its image (cover) or, without one, its gradient
/// layers and optional fine pattern. Over an image a light scrim keeps the keys readable; in
/// landscape the portrait image is turned to fill the screen uncropped.
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../app/themes.dart';

class ThemeBackground extends StatelessWidget {
  const ThemeBackground(this.theme, {super.key});
  final AppTheme theme;

  @override
  Widget build(BuildContext context) {
    final base = parseColor(theme.background['base'], theme.bg);
    final image = theme.image;
    return RepaintBoundary(
      child: ColoredBox(
        color: base,
        child: image == null
            ? CustomPaint(size: Size.infinite, painter: _Layers(theme))
            : LayoutBuilder(builder: (context, box) {
                final landscape = box.maxWidth > box.maxHeight;
                return Stack(fit: StackFit.expand, children: [
                  RotatedBox(
                    quarterTurns: landscape ? 3 : 0,
                    child: Image.file(image, fit: BoxFit.cover, gaplessPlayback: true),
                  ),
                  ColoredBox(color: theme.bg.withValues(alpha: 0.25)),
                ]);
              }),
      ),
    );
  }
}

class _Layers extends CustomPainter {
  _Layers(this.theme);
  final AppTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    for (final layer in theme.background['layers'] as List? ?? const []) {
      final stops = layer['stops'] as List;
      final colors = [
        for (final s in stops)
          parseColor(s[1]).withValues(alpha: s.length > 2 ? (s[2] as num).toDouble() : parseColor(s[1]).a),
      ];
      final at = [for (final s in stops) (s[0] as num).toDouble()];
      if (layer['type'] == 'radial') {
        final cx = (layer['cx'] as num? ?? 0.5).toDouble();
        final cy = (layer['cy'] as num? ?? 0.5).toDouble();
        final r = (layer['r'] as num? ?? 0.5).toDouble();
        // In the unit box, as SVG draws it: an ellipse on a screen that is not square.
        canvas.save();
        canvas.scale(size.width, size.height);
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 1, 1),
          Paint()..shader = RadialGradient(center: Alignment(cx * 2 - 1, cy * 2 - 1), radius: r, colors: colors, stops: at)
              .createShader(const Rect.fromLTWH(0, 0, 1, 1)),
        );
        canvas.restore();
      } else {
        // CSS angle: 0 = up, 90 = right.
        final a = (layer['angle'] as num? ?? 180) * pi / 180;
        final dx = sin(a), dy = -cos(a);
        canvas.drawRect(
          rect,
          Paint()..shader = LinearGradient(begin: Alignment(-dx, -dy), end: Alignment(dx, dy), colors: colors, stops: at)
              .createShader(rect),
        );
      }
    }
    final pattern = theme.background['pattern'] as Map?;
    if (pattern == null) return;
    final c = parseColor(pattern['color']);
    final paint = Paint()..color = c.withValues(alpha: c.a * (pattern['opacity'] as num? ?? 1).toDouble());
    switch (pattern['type']) {
      case 'scanlines':
        for (var y = 0.0; y < size.height; y += 4) {
          canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1.5), paint);
        }
      case 'grid':
        for (var x = 0.0; x < size.width; x += 36) {
          canvas.drawRect(Rect.fromLTWH(x, 0, 1, size.height), paint);
        }
        for (var y = 0.0; y < size.height; y += 36) {
          canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), paint);
        }
      default:
        for (var x = 2.0; x < size.width; x += 10) {
          for (var y = 2.0; y < size.height; y += 10) {
            canvas.drawCircle(Offset(x, y), 1, paint);
          }
        }
    }
  }

  @override
  bool shouldRepaint(_Layers old) => old.theme != theme;
}
