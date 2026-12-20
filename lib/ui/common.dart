import 'package:material_ui/material_ui.dart';

import '../app/themes.dart';
import 'icons.dart';

/// The theme on screen, for every widget.
class ThemeScope extends InheritedWidget {
  const ThemeScope({super.key, required this.theme, required super.child});
  final AppTheme theme;

  static AppTheme of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ThemeScope>()!.theme;

  @override
  bool updateShouldNotify(ThemeScope old) => old.theme != theme;
}

TextStyle textStyle(Color color, {double size = 15, FontWeight weight = FontWeight.w400}) =>
    TextStyle(color: color, fontSize: size, fontWeight: weight, height: 1.3, decoration: TextDecoration.none);

/// A bordered panel.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.children, this.padding = EdgeInsets.zero, this.borderColor});
  final List<Widget> children;
  final EdgeInsets padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor ?? t.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0) Divider(height: 1, thickness: 0.5, color: t.line),
          child,
        ],
      ]),
    );
  }
}

/// A tappable surface with the ripple clipped to its shape.
class Tap extends StatelessWidget {
  const Tap({super.key, required this.child, this.onTap, this.onLongPress, this.color, this.border, this.radius = 16});
  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final Color? color, border;
  final double radius;

  @override
  Widget build(BuildContext context) => Material(
    color: color ?? Colors.transparent,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: border == null ? BorderSide.none : BorderSide(color: border!),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(onTap: onTap, onLongPress: onLongPress, child: child),
  );
}

class Pill extends StatelessWidget {
  const Pill(this.label, this.onTap, {super.key, this.primary = true, this.icon});
  final String label;
  final String? icon;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    final color = primary ? t.onAccent : t.text;
    return Tap(
      onTap: onTap,
      radius: 26,
      color: primary ? t.accent : t.panel,
      border: primary ? null : t.line,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[Ico(icon!, size: 20, color: color), const SizedBox(width: 8)],
          Flexible(child: Text(label, style: textStyle(color, weight: FontWeight.w600))),
        ]),
      ),
    );
  }
}

/// A choice with a cancel button; true when confirmed. [extra] is a second action (null result).
Future<bool?> confirm(BuildContext context, String title, String text, String action, {String? extra}) {
  final t = ThemeScope.of(context);
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: t.panel,
      title: Text(title, style: textStyle(t.text, size: 18, weight: FontWeight.w600)),
      content: Text(text, style: textStyle(t.subtext)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        if (extra != null) TextButton(onPressed: () => Navigator.pop(context), child: Text(extra)),
        TextButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
      ],
    ),
  );
}
