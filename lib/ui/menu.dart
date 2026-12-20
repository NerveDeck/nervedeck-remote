/// The devices drawer over the deck, from the side its button is on: the bottom in portrait,
/// the right in landscape.
/// Every connected computer (tap to switch, long-press to disconnect), Add a computer and
/// Settings. A tap outside, or Back, closes it.
library;

import 'package:material_ui/material_ui.dart';

import '../app/devices.dart';
import 'back.dart';
import 'common.dart';
import 'icons.dart';

class DeviceMenu extends StatelessWidget {
  const DeviceMenu({
    super.key,
    required this.open,
    required this.devices,
    required this.activeKey,
    required this.locked,
    required this.onClose,
    required this.onSelect,
    required this.onAdd,
    required this.onSettings,
  });
  final bool open, locked;
  final Devices devices;
  final String? activeKey;
  final VoidCallback onClose, onAdd, onSettings;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    final screen = MediaQuery.sizeOf(context);
    final insets = MediaQuery.paddingOf(context);
    final side = screen.width > screen.height;

    Widget action(String label, String icon, VoidCallback? onTap) => Expanded(
      child: Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: Tap(
          onTap: onTap,
          color: t.panel,
          border: t.line,
          child: SizedBox(
            height: 52,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Ico(icon, size: 18, color: t.text),
              const SizedBox(width: 8),
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: textStyle(t.text, weight: FontWeight.w500))),
            ]),
          ),
        ),
      ),
    );

    final sheet = Container(
      width: side ? screen.width * 0.55 : screen.width,
      height: side ? screen.height : screen.height * 0.55,
      padding: EdgeInsets.fromLTRB(20, side ? insets.top + 20 : 20, insets.right + 20, insets.bottom + 16),
      decoration: BoxDecoration(
        color: t.bg,
        border: Border.all(color: t.line),
        borderRadius: side
            ? const BorderRadius.horizontal(left: Radius.circular(24))
            : const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Devices', style: textStyle(t.subtext, size: 13, weight: FontWeight.w500)),
        const SizedBox(height: 8),
        if (locked)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Ico('lock', size: 14, color: t.subtext),
              const SizedBox(width: 8),
              Expanded(child: Text("Locked to this computer. Unlock it on the deck to switch.", style: textStyle(t.subtext, size: 13))),
            ]),
          ),
        Expanded(
          child: ListView(padding: EdgeInsets.zero, children: [
            for (final entry in devices.connections.entries) _row(context, entry.key, entry.value),
          ]),
        ),
        Row(children: [
          action('Add a computer', 'plus', locked ? null : onAdd),
          const SizedBox(width: 8),
          action('Settings', 'settings', onSettings),
        ]),
      ]),
    );

    final menu = Stack(children: [
      Positioned.fill(
        child: IgnorePointer(
          ignoring: !open,
          child: GestureDetector(
            onTap: onClose,
            child: AnimatedOpacity(
              opacity: open ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: const ColoredBox(color: Color(0x80000000)),
            ),
          ),
        ),
      ),
      Positioned(
        bottom: 0,
        right: 0,
        child: IgnorePointer(
          ignoring: !open,
          child: AnimatedSlide(
            offset: open ? Offset.zero : (side ? const Offset(1.05, 0) : const Offset(0, 1.05)),
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            child: sheet,
          ),
        ),
      ),
    ]);
    // Always the same tree, so the sheet slides instead of being rebuilt.
    return BackHandler(
      priority: BackPriority.sheet,
      onBack: () {
        if (open) onClose();
        return open;
      },
      child: menu,
    );
  }

  Widget _row(BuildContext context, String key, Conn conn) {
    final t = ThemeScope.of(context);
    final status = statusOf(conn.client);
    final active = key == activeKey;
    final disabled = !active && (locked || !status.ready);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: disabled ? 0.4 : 1,
        child: Tap(
          onTap: disabled ? null : () => onSelect(key),
          onLongPress: () async {
            if (await confirm(context, 'Disconnect', 'Disconnect from ${conn.info.name}?', 'Disconnect') == true) {
              devices.disconnect(key);
            }
          },
          color: active ? t.panelAlt : t.panel,
          border: active ? t.accent : t.line,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(children: [
              Ico('monitor', color: active ? t.accent : t.subtext),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(conn.info.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: textStyle(t.text, weight: FontWeight.w500)),
                  Text(active ? 'This screen' : status.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: textStyle(t.subtext, size: 13)),
                ]),
              ),
              if (status.ready)
                Container(width: 8, height: 8, decoration: BoxDecoration(color: active ? t.accent : t.subtext, shape: BoxShape.circle)),
            ]),
          ),
        ),
      ),
    );
  }
}
