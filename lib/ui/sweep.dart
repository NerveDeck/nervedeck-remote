/// Burn-in protection: every 30 s a coloured line sweeps down the screen, so no OLED pixel
/// shows the same thing for hours. It waits when the screen was just touched.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

const _colors = [
  Color(0xffff0000), Color(0xff00ff00), Color(0xff0000ff), Color(0xffffffff),
  Color(0xff000000), Color(0xff00ffff), Color(0xffff00ff), Color(0xffffff00),
];
const _band = 56.0;

class BurnInSweep extends StatefulWidget {
  const BurnInSweep({super.key, required this.enabled, required this.lastTouch});
  final bool enabled;
  final DateTime Function() lastTouch;

  @override
  State<BurnInSweep> createState() => _SweepState();
}

class _SweepState extends State<BurnInSweep> with SingleTickerProviderStateMixin {
  late final _run = AnimationController(vsync: this, duration: const Duration(milliseconds: 2500));
  Timer? _timer;
  int _next = 0;
  Color? _color;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _schedule(const Duration(seconds: 30));
  }

  @override
  void didUpdateWidget(BurnInSweep old) {
    super.didUpdateWidget(old);
    if (old.enabled == widget.enabled) return;
    _timer?.cancel();
    _run.stop();
    _color = null;
    if (widget.enabled) _schedule(const Duration(seconds: 30));
  }

  void _schedule(Duration after) => _timer = Timer(after, () async {
    final quiet = DateTime.now().difference(widget.lastTouch());
    if (quiet < const Duration(seconds: 3)) return _schedule(const Duration(seconds: 3) - quiet);
    setState(() => _color = _colors[_next++ % _colors.length]);
    try {
      await _run.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    setState(() => _color = null);
    _schedule(const Duration(seconds: 30));
  });

  @override
  void dispose() {
    _timer?.cancel();
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;
    if (color == null) return const SizedBox.shrink();
    final height = MediaQuery.sizeOf(context).height;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _run,
        builder: (context, child) => Align(
          alignment: Alignment.topCenter,
          child: Transform.translate(offset: Offset(0, -_band + _run.value * (height + _band)), child: child),
        ),
        child: SizedBox(width: double.infinity, height: _band, child: ColoredBox(color: color)),
      ),
    );
  }
}
