/// Settings, with a sub-page each for dark or light, the screen, the grid and the orientation.
library;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/about.dart';
import '../app/devices.dart';
import '../app/prefs.dart';
import 'back.dart';
import 'common.dart';
import 'icons.dart';

const _presets = [('Mini', 3, 2), ('Classic', 5, 3), ('XL', 8, 4)];

enum _Page { main, appearance, screen, grid, orientation }

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.prefs,
    required this.devices,
    required this.active,
    required this.onClose,
    required this.onDisconnect,
    required this.onDisconnectAll,
    required this.onShowIntro,
  });
  final Prefs prefs;
  final Devices devices;

  /// The computer on screen, when settings were opened from its deck.
  final Conn? active;
  final VoidCallback onClose, onDisconnect, onDisconnectAll, onShowIntro;

  @override
  State<SettingsScreen> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsScreen> {
  var _page = _Page.main;

  Prefs get prefs => widget.prefs;

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    final (title, body) = switch (_page) {
      _Page.main => ('Settings', _main(context)),
      _Page.appearance => ('Appearance', _appearance(context)),
      _Page.screen => ('Screen', _screen(context)),
      _Page.grid => ('Grid', _grid(context)),
      _Page.orientation => ('Orientation', _orientation(context)),
    };
    void back() => _page == _Page.main ? widget.onClose() : setState(() => _page = _Page.main);
    return BackHandler(
      priority: BackPriority.settings,
      onBack: () {
        back();
        return true;
      },
      child: Material(
        color: t.bg,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                  child: Row(children: [
                    IconButton(tooltip: 'Back', onPressed: back, icon: Ico('chevronLeft', size: 22, color: t.text)),
                    const SizedBox(width: 4),
                    Text(title, style: textStyle(t.text, size: 22, weight: FontWeight.w700)),
                  ]),
                ),
                Expanded(
                  child: ListView(key: ValueKey(_page), padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: body),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
    child: Text(text, style: textStyle(ThemeScope.of(context).subtext, size: 13, weight: FontWeight.w600)),
  );

  Widget _row(BuildContext context, String label, {String? value, String? hint, VoidCallback? onTap, Widget? trailing, bool danger = false}) {
    final t = ThemeScope.of(context);
    return Tap(
      onTap: onTap,
      radius: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: textStyle(danger ? t.danger : t.text, weight: FontWeight.w500)),
              if (hint != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(hint, style: textStyle(t.subtext, size: 13))),
            ]),
          ),
          if (value != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Padding(padding: const EdgeInsets.only(left: 12), child: Text(value, textAlign: TextAlign.end, style: textStyle(t.subtext))),
            ),
          if (trailing != null) Padding(padding: const EdgeInsets.only(left: 12), child: trailing),
          if (onTap != null && trailing == null && !danger)
            Padding(padding: const EdgeInsets.only(left: 6), child: Ico('chevronRight', size: 16, color: t.faint)),
        ]),
      ),
    );
  }

  Widget _toggle(BuildContext context, String label, String hint, bool value, ValueChanged<bool> set) {
    void flip(bool v) => setState(() => set(v));
    return _row(context, label, hint: hint, onTap: () => flip(!value), trailing: Switch(value: value, onChanged: flip));
  }

  List<Widget> _main(BuildContext context) {
    final t = ThemeScope.of(context);
    final conn = widget.active;
    final count = widget.devices.connections.length;
    Future<void> open(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    return [
      Panel(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          Ico('monitor', size: 28, color: conn != null ? t.accent : t.subtext),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(conn?.info.name ?? appName, style: textStyle(t.text, size: 17, weight: FontWeight.w600)),
              Text(
                conn != null
                    ? (conn.info.demo ? 'A sample deck on this phone' : statusOf(conn.client).text)
                    : count == 0
                    ? 'No computer connected'
                    : '$count ${count == 1 ? 'computer' : 'computers'} connected',
                style: textStyle(t.subtext, size: 13),
              ),
            ]),
          ),
        ]),
      ]),
      _header(context, 'General'),
      Panel(children: [
        _row(context, 'Appearance', value: prefs.appearance.label, onTap: () => setState(() => _page = _Page.appearance)),
        _row(context, 'Screen', value: prefs.screenMode.label, onTap: () => setState(() => _page = _Page.screen)),
        _toggle(context, 'Play animated icons', 'Off shows their first frame (saves battery on a slow phone)', prefs.animatedIcons,
            (v) => prefs.animatedIcons = v),
        _toggle(context, 'Haptics', 'A light tick when you press a button', prefs.haptics, (v) => prefs.haptics = v),
        _toggle(
          context,
          'Keep Wi-Fi awake',
          'Updates from the computer show at once. Applies while the app is on screen and the phone is charging or above 30% battery',
          prefs.radioAwake,
          (v) => prefs.radioAwake = v,
        ),
      ]),
      _header(context, 'Deck'),
      Panel(children: [
        _row(context, 'Grid', value: '${prefs.cols} × ${prefs.rows}', onTap: () => setState(() => _page = _Page.grid)),
        _row(context, 'Orientation', value: prefs.orientation.label, onTap: () => setState(() => _page = _Page.orientation)),
      ]),
      _header(context, 'About'),
      Panel(children: [
        _row(context, 'Version', value: appVersion),
        _row(context, 'Show introduction', onTap: widget.onShowIntro),
        _row(context, 'Privacy', onTap: () => open(privacyUrl)),
        _row(context, 'License (GNU AGPL 3.0)', onTap: () => open(licenseUrl)),
        _row(context, 'Source code', onTap: () => open(sourceUrl)),
        _row(context, 'Report a problem', onTap: () => open(issuesUrl)),
      ]),
      if (count > 0)
        Panel(children: [
          if (conn != null)
            _row(
              context,
              conn.info.demo ? 'Close demo device' : 'Disconnect ${conn.info.name}',
              danger: true,
              onTap: () async {
                if (conn.info.demo ||
                    await confirm(context, 'Disconnect ${conn.info.name}', 'Other devices stay connected.', 'Disconnect') == true) {
                  widget.onDisconnect();
                }
              },
            ),
          if (conn == null || count > 1) _row(context, 'Disconnect all', danger: true, onTap: widget.onDisconnectAll),
        ]),
    ];
  }

  Widget _choice(BuildContext context, String label, String hint, bool selected, VoidCallback onTap) {
    final t = ThemeScope.of(context);
    return _row(
      context,
      label,
      hint: hint,
      onTap: () => setState(onTap),
      trailing: SizedBox(width: 20, child: selected ? Ico('check', color: t.accent) : null),
    );
  }

  Widget _note(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(text, style: textStyle(ThemeScope.of(context).subtext, size: 13)),
  );

  List<Widget> _appearance(BuildContext context) => [
    Panel(children: [
      for (final a in Appearance.values) _choice(context, a.label, a.hint, prefs.appearance == a, () => prefs.appearance = a),
    ]),
    _note(context, 'The picture behind a deck is chosen on its computer, in Devices.'),
  ];

  List<Widget> _screen(BuildContext context) => [
    Panel(children: [
      for (final m in ScreenMode.values) _choice(context, m.label, m.hint, prefs.screenMode == m, () => prefs.screenMode = m),
    ]),
    _note(context, "If the computer can't be reached for 2 minutes, the screen follows your phone's timeout until it reconnects."),
    const SizedBox(height: 16),
    Panel(children: [
      _toggle(
        context,
        'Burn-in protection',
        'Every 30 seconds a coloured line sweeps down the screen, so no pixel of an OLED screen shows the same thing for hours',
        prefs.burnInSweep,
        (v) => prefs.burnInSweep = v,
      ),
      _toggle(
        context,
        'Frosted glass',
        'Blurs the picture behind every deck button, when the computer chose one. Heavy on the graphics chip: turn it off if the deck feels slow',
        prefs.glassBlur,
        (v) => prefs.glassBlur = v,
      ),
    ]),
  ];

  List<Widget> _grid(BuildContext context) {
    final t = ThemeScope.of(context);
    final cols = prefs.cols, rows = prefs.rows;
    final custom = !_presets.any((p) => p.$2 == cols && p.$3 == rows);
    Widget stepper(String label, int value, void Function(int) set) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(children: [
        Expanded(child: Text(label, style: textStyle(t.text, weight: FontWeight.w500))),
        IconButton(
          tooltip: 'Fewer ${label.toLowerCase()}',
          onPressed: value > 1 ? () => setState(() => set(value - 1)) : null,
          icon: Ico('minus', color: value > 1 ? t.text : t.faint),
        ),
        SizedBox(width: 32, child: Text('$value', textAlign: TextAlign.center, style: textStyle(t.text, size: 17, weight: FontWeight.w600))),
        IconButton(
          tooltip: 'More ${label.toLowerCase()}',
          onPressed: value < maxGrid ? () => setState(() => set(value + 1)) : null,
          icon: Ico('plus', color: value < maxGrid ? t.text : t.faint),
        ),
      ]),
    );
    return [
      Panel(children: [
        for (final (name, c, r) in _presets) _choice(context, name, '$c × $r', c == cols && r == rows, () => prefs.setGrid(c, r)),
      ]),
      _header(context, custom ? 'Custom · $cols × $rows' : 'Custom'),
      Panel(children: [
        stepper('Columns', cols, (v) => prefs.setGrid(v, rows)),
        stepper('Rows', rows, (v) => prefs.setGrid(cols, v)),
      ]),
    ];
  }

  List<Widget> _orientation(BuildContext context) => [
    Panel(children: [
      for (final o in Orientations.values) _choice(context, o.label, o.hint, prefs.orientation == o, () => prefs.orientation = o),
    ]),
  ];
}
