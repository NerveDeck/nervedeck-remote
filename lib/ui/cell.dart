/// One tile of the computer's deck view. It decided everything shown (title, icon, badge,
/// error, busy); the shape and colours come from the theme.
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../app/themes.dart';
import 'common.dart';
import 'icons.dart';
import 'loader.dart';

/// The surface of a key (or an empty place): the theme's fill and outline, optionally frosted.
class CellSurface extends StatelessWidget {
  const CellSurface({
    super.key,
    required this.size,
    required this.glass,
    this.empty = false,
    this.error = false,
    this.pressed = false,
    this.child,
  });
  final double size;
  final bool glass, empty, error, pressed;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    final radius = BorderRadius.circular(t.cellRadius(size));
    final border = error ? const Color(0x80ff7878) : (empty ? t.cellEmptyBorder : t.cellBorder);
    BorderSide side(double w) => w > 0 ? BorderSide(color: border, width: w) : BorderSide.none;
    Widget out = Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      // One colour on all sides, so uneven widths (Paper's offset shadow) may be rounded.
      decoration: ShapeDecoration(
        color: error ? const Color(0x80601212) : (empty ? t.cellEmptyFill : t.cellFill),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: t.borderRight == t.cellBorderWidth && t.borderBottom == t.cellBorderWidth ? radius : null,
        border: Border(
          top: side(t.cellBorderWidth),
          left: side(t.cellBorderWidth),
          right: side(t.borderRight),
          bottom: side(t.borderBottom),
        ),
      ),
      child: pressed ? ColoredBox(color: t.pressed, child: child) : child,
    );
    if (glass) {
      out = ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: out),
      );
    }
    return out;
  }
}

class DeckCell extends StatefulWidget {
  const DeckCell({
    super.key,
    required this.tile,
    required this.image,
    required this.size,
    required this.glass,
    required this.animate,
    required this.onDown,
    required this.onUp,
  });
  final Map<String, dynamic> tile;
  final ui.Image? image;
  final double size;
  final bool glass, animate;
  final VoidCallback onDown, onUp;

  @override
  State<DeckCell> createState() => _DeckCellState();
}

class _DeckCellState extends State<DeckCell> {
  bool _pressed = false;

  void _press(bool down) {
    if (_pressed == down) return;
    setState(() => _pressed = down);
    down ? widget.onDown() : widget.onUp();
  }

  @override
  void dispose() {
    // The key went away under the finger (a folder opened): the computer still hears it lift.
    if (_pressed) widget.onUp();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    final tile = widget.tile;
    final size = widget.size;
    final icon = (tile['icon'] as Map?)?.cast<String, dynamic>();
    final label = tile['title'] as String? ?? '';
    // One size with or without a title: a title only moves the icon up.
    final iconSize = size * 0.52;
    final labelSize = size * 10 / 46;
    // Images bring their own background: with no title they fill the key.
    final fullBleed = label.isEmpty && icon?['image'] == true;
    final badge = tile['badge'] as String?;
    final error = tile['error'] != null && tile['error'] != false;
    final badgeSize = (size * 0.2).roundToDouble().clamp(11.0, double.infinity);
    // The computer sends one line, already cut; here it only shrinks until it fits.
    final text = t.uppercase ? label.toUpperCase() : label;

    final content = Stack(fit: StackFit.expand, children: [
      if (fullBleed && widget.image != null && tile['busy'] != true)
        AtlasIcon(widget.image!, icon!, cover: true, animate: widget.animate),
      Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (tile['busy'] == true)
          KnobLoader(size: iconSize * 0.7, color: t.icon)
        else if (!fullBleed && icon != null && widget.image != null)
          SizedBox.square(dimension: iconSize, child: AtlasIcon(widget.image!, icon, animate: widget.animate)),
        if (label.isNotEmpty)
          // A line of fixed height, so a smaller font never moves the icon.
          Container(
            width: size,
            height: labelSize * 1.15,
            margin: const EdgeInsets.only(top: 2),
            padding: EdgeInsets.symmetric(horizontal: size * 0.07),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                text,
                maxLines: 1,
                softWrap: false,
                style: textStyle(t.label, size: labelSize, weight: t.weight)
                    .copyWith(fontFamily: t.mono ? 'monospace' : null, letterSpacing: 0.4, height: 1.15),
              ),
            ),
          ),
      ]),
      if (badge != null)
        Positioned(
          top: 4,
          right: 4,
          child: Container(
            padding: fullBleed ? const EdgeInsets.all(2) : EdgeInsets.zero,
            decoration: fullBleed ? BoxDecoration(color: const Color(0x80000000), borderRadius: BorderRadius.circular(5)) : null,
            child: Ico(badge, size: badgeSize, stroke: 2.25, color: fullBleed ? Colors.white : t.icon),
          ),
        ),
      if (error)
        Positioned(
          top: 6,
          right: 6,
          child: Container(
            width: 16,
            height: 16,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(width: 1.5)),
            child: Text('!', style: textStyle(const Color(0xffe5484d), size: 11, weight: FontWeight.w700).copyWith(height: 1)),
          ),
        ),
    ]);

    // Raw pointers: the computer gets the finger going down at once, and two keys can be held.
    return Semantics(
      button: true,
      label: label.isEmpty ? null : label,
      onTap: () {
        widget.onDown();
        widget.onUp();
      },
      child: Listener(
        onPointerDown: (_) => _press(true),
        onPointerUp: (_) => _press(false),
        onPointerCancel: (_) => _press(false),
        child: AnimatedScale(
          scale: _pressed ? 0.97 : 1,
          duration: const Duration(milliseconds: 60),
          child: CellSurface(size: size, glass: widget.glass, error: error, pressed: _pressed, child: content),
        ),
      ),
    );
  }
}

/// The computer's image for a tile: a still, or an atlas of frames stepped on its delays.
class AtlasIcon extends StatefulWidget {
  const AtlasIcon(this.image, this.icon, {super.key, this.cover = false, this.animate = true});
  final ui.Image image;
  final Map<String, dynamic> icon;
  final bool cover, animate;

  @override
  State<AtlasIcon> createState() => _AtlasIconState();
}

class _AtlasIconState extends State<AtlasIcon> with WidgetsBindingObserver {
  Timer? _timer;
  int _frame = 0;
  bool _foreground = true;

  int get _frames => widget.icon['frames'] as int? ?? 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _restart();
  }

  @override
  void didUpdateWidget(AtlasIcon old) {
    super.didUpdateWidget(old);
    if (old.icon['id'] != widget.icon['id'] || old.animate != widget.animate) _restart();
  }

  void _restart() {
    _timer?.cancel();
    _frame = 0;
    _step();
  }

  void _step() {
    final delays = widget.icon['delays_ms'] as List?;
    if (!widget.animate || !_foreground || _frames < 2 || delays == null || delays.isEmpty) return;
    _timer = Timer(Duration(milliseconds: _frame < delays.length ? delays[_frame] as int : 100), () {
      if (!mounted) return;
      setState(() => _frame = (_frame + 1) % _frames);
      _step();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.infinite, painter: _Frame(widget.image, widget.icon, _frame, widget.cover));
}

class _Frame extends CustomPainter {
  _Frame(this.image, this.icon, this.frame, this.cover);
  final ui.Image image;
  final Map<String, dynamic> icon;
  final int frame;
  final bool cover;

  @override
  void paint(Canvas canvas, Size size) {
    final w = (icon['w'] as num).toDouble(), h = (icon['h'] as num).toDouble();
    final frames = icon['frames'] as int? ?? 1;
    final cols = (icon['cols'] as int? ?? frames).clamp(1, frames);
    // The atlas is in rows of `cols` frames.
    final rows = (frames / cols).ceil();
    final fw = image.width / cols, fh = image.height / rows;
    final src = Rect.fromLTWH((frame % cols) * fw, (frame ~/ cols) * fh, fw, fh);
    final fit = applyBoxFit(cover ? BoxFit.cover : BoxFit.contain, Size(w, h), size);
    final dst = Alignment.center.inscribe(fit.destination, Offset.zero & size);
    final from = cover ? Alignment.center.inscribe(Size(src.width * fit.source.width / w, src.height * fit.source.height / h), src) : src;
    canvas.drawImageRect(image, from, dst, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(_Frame old) => old.image != image || old.frame != frame || old.cover != cover;
}

/// Colour for the ink of icons drawn on the phone (only the demo; a computer inks its own).
String hexColor(Color c) => '#${(c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

/// The theme's ink for the demo's keys and profile cards.
(String, String) demoInk(AppTheme t) => (hexColor(t.icon), hexColor(t.text));
