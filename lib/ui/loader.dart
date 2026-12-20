/// The app icon as a loading indicator: the lit part travels round the knob. From 40 px up it
/// is the full icon, below that a one-colour glyph.
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:path_drawing/path_drawing.dart';

import 'loader_art.dart';

class KnobLoader extends StatefulWidget {
  const KnobLoader({super.key, this.size = 16, this.color = Colors.white});
  final double size;
  final Color color;

  @override
  State<KnobLoader> createState() => _KnobLoaderState();
}

class _KnobLoaderState extends State<KnobLoader> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.square(widget.size), painter: _Knob(_turn, widget.color)),
  );
}

final _cache = <String, Path>{};
Path _path(String d) => _cache[d] ??= parseSvgPathData(d);

class _Knob extends CustomPainter {
  _Knob(this.turn, this.color) : super(repaint: turn);
  final Animation<double> turn;
  final Color color;

  /// How lit a part is when it sits `offset` of the way round.
  double _glow(double offset) {
    final phase = (turn.value - offset) % 1;
    if (phase <= 0.1) return 1;
    if (phase >= 0.48) return 0;
    return 1 - (phase - 0.1) / 0.38;
  }

  Paint _fill(Color a, Color b, double top, double bottom) =>
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [a, b])
          .createShader(Rect.fromLTRB(0, top, 1024, bottom));

  @override
  void paint(Canvas canvas, Size size) {
    final full = size.width >= 40;
    final art = full && size.width >= 96 ? wideArt : boldArt;
    final r = art.knobR;
    if (full) {
      canvas.scale(size.width / 1024);
    } else {
      // Without the tile the parts are drawn a little larger.
      canvas.scale(size.width / 868);
      canvas.translate(-78, -78);
    }
    const centre = Offset(512, 512);
    if (full) {
      canvas.drawPath(_path(squirclePath), _fill(const Color(0xff313941), const Color(0xff12161a), 0, 1024));
      for (final (d, _) in art.parts) {
        canvas.drawPath(_path(d).shift(const Offset(0, iconDepth)), Paint()..color = const Color(0xff20262c));
        canvas.drawPath(_path(d), _fill(const Color(0xff5d6873), const Color(0xff3a424b), 130, 894));
      }
      canvas.drawCircle(centre, r, Paint()..color = const Color(0xff6f7984));
      canvas.drawCircle(Offset(512, 512 - r * 0.04), r * 0.93,
          _fill(const Color(0xfff6f8fa), const Color(0xffa9b3bd), 512 - r, 512 + r));
    } else {
      for (final (d, _) in art.parts) {
        canvas.drawPath(_path(d), Paint()..color = color.withValues(alpha: 0.38));
      }
      canvas.drawCircle(centre, r, Paint()..color = color);
    }
    for (final (d, dir) in art.parts) {
      final a = _glow(dir / 360);
      if (a == 0) continue;
      if (full) {
        canvas.drawPath(_path(d).shift(const Offset(0, iconDepth)), Paint()..color = const Color(0xff136f77).withValues(alpha: a));
        final lit = _fill(const Color(0xff63e3e9), const Color(0xff1f9aa3), 130, 894)..color = Color.fromRGBO(0, 0, 0, a);
        canvas.drawPath(_path(d), lit);
      } else {
        canvas.drawPath(_path(d), Paint()..color = color.withValues(alpha: a));
      }
    }
    if (full) {
      canvas.translate(512, 512);
      canvas.rotate(turn.value * 2 * pi);
      canvas.drawLine(Offset(0, -r * 0.76), Offset(0, -r * 0.4), Paint()
        ..color = const Color(0xff161b20)
        ..strokeWidth = r * 0.17
        ..strokeCap = StrokeCap.round);
    }
  }

  @override
  bool shouldRepaint(_Knob old) => old.color != color;
}
