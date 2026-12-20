/// Back: the highest priority handler that takes it wins (sheets, then settings, then the
/// screen's own steps, then the app's). Only the first screen lets Back leave the app.
library;

import 'package:material_ui/material_ui.dart';

enum BackPriority { app, screen, settings, sheet }

final _handlers = <_BackHandlerState>[];

/// True when something took Back.
bool handleBack() {
  for (final p in BackPriority.values.reversed) {
    for (final h in _handlers.reversed) {
      if (h.widget.priority == p && h.widget.onBack()) return true;
    }
  }
  return false;
}

class BackHandler extends StatefulWidget {
  const BackHandler({super.key, this.priority = BackPriority.screen, required this.onBack, required this.child});
  final BackPriority priority;
  final bool Function() onBack;
  final Widget child;

  @override
  State<BackHandler> createState() => _BackHandlerState();
}

class _BackHandlerState extends State<BackHandler> {
  @override
  void initState() {
    super.initState();
    _handlers.add(this);
  }

  @override
  void dispose() {
    _handlers.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
