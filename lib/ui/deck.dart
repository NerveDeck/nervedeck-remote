/// The computer's deck view as a full-screen button grid. Which tiles exist and what they show,
/// folders, links, the profile lock and the automatic profile are all decided on the computer;
/// here are the drawing, the touches and the animations that cover the round trip.
///
/// The profiles are a row along the top, one tap each; the lock and Devices & settings are at
/// the bottom. A swipe to the previous or next profile is recognised only on those bottom
/// buttons' strip, never over the grid, so a drag on a key cannot be mistaken for one.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/client.dart';
import '../app/prefs.dart';
import 'back.dart';
import 'background.dart';
import 'cell.dart';
import 'common.dart';
import 'icons.dart';

const _gap = 10.0;
const _sideInset = 6.0;
const _topBar = 56.0, _bottomBar = 60.0, _button = 44.0, _sideMargin = _button + 24;
const _slide = 18.0;

class DeckScreen extends StatefulWidget {
  const DeckScreen({
    super.key,
    required this.client,
    required this.prefs,
    required this.deviceKey,
    required this.serverName,
    required this.picture,
    required this.onLeave,
    required this.onOpenMenu,
    required this.onProfile,
    required this.onLock,
  });
  final DeckClient client;
  final Prefs prefs;
  final String deviceKey, serverName;

  /// The computer's picture for this phone, behind the keys.
  final File? picture;
  final VoidCallback onLeave, onOpenMenu;
  final VoidCallback onProfile;
  final ValueChanged<bool> onLock;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends State<DeckScreen> with TickerProviderStateMixin {
  late final _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 160), value: 1);
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 225));
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 650), lowerBound: 0.4, value: 1);
  final _chips = <String, GlobalKey>{};

  /// Only a picture shows through: on a plain colour the blur would cost and change nothing.
  bool get _glass => widget.prefs.glassBlur && widget.picture != null;

  /// The profile just tapped, highlighted while the computer is asked.
  String? _wanted;
  bool _loading = false;
  String? _hint;
  Timer? _hintTimer;

  /// The tile that shakes; null with the animation running = the whole page rubber-bands.
  String? _shakeTile;
  double _shakeDir = 1;
  int _dir = 1;
  String? _profile;
  bool _locked = false;
  Offset _drag = Offset.zero;

  DeckClient get client => widget.client;

  @override
  void initState() {
    super.initState();
    client.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  @override
  void didUpdateWidget(DeckScreen old) {
    super.didUpdateWidget(old);
    if (old.client != widget.client) {
      old.client.removeListener(_changed);
      widget.client.addListener(_changed);
      _profile = null;
      _locked = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
    }
  }

  @override
  void dispose() {
    client.removeListener(_changed);
    _hintTimer?.cancel();
    _enter.dispose();
    _shake.dispose();
    _pulse.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final view = client.view;
    final profile = view?['profile'] as String?;
    if (profile != null && profile != _profile) {
      final first = _profile == null;
      _profile = profile;
      if (!first) {
        widget.onProfile();
        _enter.forward(from: 0);
      }
      _revealActive();
    }
    if (view != null) {
      final locked = view['locked'] == true;
      if (locked != _locked) {
        _locked = locked;
        widget.onLock(locked);
      }
      if (widget.prefs.isLocked(widget.deviceKey) != locked) widget.prefs.setLocked(widget.deviceKey, locked);
    }
    setState(() {});
  }

  /// Keep the active profile's name in sight in the top row.
  void _revealActive() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final chip = _chips[_profile]?.currentContext;
    if (chip != null) Scrollable.ensureVisible(chip, alignment: 0.5, duration: const Duration(milliseconds: 220));
  });

  void _tick() {
    if (widget.prefs.haptics) HapticFeedback.selectionClick();
  }

  void _showHint(String text) {
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 1400), () => setState(() => _hint = null));
    setState(() => _hint = text);
  }

  /// The computer said no (the lock): shake the tile that asked, or the page.
  void _refused(Object? r, [int dir = 1]) {
    if (r is! Map || !mounted) return;
    _shakeTile = r['tile'] as String?;
    _shakeDir = -dir.toDouble();
    _shake.forward(from: 0);
    _showHint('Profile locked');
  }

  /// Ask for another page; empty keys until the answer, so the old page never shows again
  /// before the new one.
  Future<void> _page(String name, Map<String, dynamic> params, int dir) async {
    if (client.view?['locked'] == true) return _refused({'reason': 'locked'}, dir);
    _dir = dir;
    setState(() => _loading = true);
    _pulse.repeat(reverse: true);
    final before = client.view?['profile'];
    final res = await client.intent(name, params);
    if (!mounted) return;
    _wanted = null;
    _pulse.stop();
    setState(() => _loading = false);
    if (client.view?['profile'] == before) {
      _dir = 1;
      _enter.forward(from: 0);
    }
    _refused(res['refused'], dir);
  }

  /// A finger down on a tile is `keyDown`, coming up `keyUp`, at its coordinates.
  Future<void> _key(String event, Map<String, dynamic> tile) async {
    final res = await client.intent('input', {
      'event': event,
      'payload': {'controller': 'Keypad', 'coordinates': {'column': tile['col'], 'row': tile['row']}},
    });
    _refused(res['refused']);
  }

  void _down(Map<String, dynamic> tile) {
    if (tile['error'] == null) _tick();
    _key('keyDown', tile);
  }

  void _leave() {
    if (client.view?['locked'] == true) return _showHint('Locked');
    widget.onLeave();
  }

  bool _back() {
    if (client.view?['back'] == true) {
      _tick();
      _page('back', {}, -1);
    } else {
      _leave();
    }
    return true;
  }

  void _swipeEnd() {
    final dx = _drag.dx;
    if (dx.abs() < 40 || dx.abs() < _drag.dy.abs()) return;
    _tick();
    // Finger moved right: back first (a folder), else the previous profile.
    final dir = dx > 0 ? -1 : 1;
    _page('swipe', {'dir': dir}, dir);
  }

  void _select(Map profile, int to) {
    final view = client.view!;
    if (profile['id'] == view['profile']) return;
    _tick();
    _wanted = profile['id'] as String;
    _page('select_profile', {'profile': profile['id']}, to < (view['index'] as int? ?? 0) ? -1 : 1);
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    final prefs = widget.prefs;
    final cols = prefs.cols, rows = prefs.rows;
    // Outside this frame: it may notify.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) client.openDeck(cols, rows);
    });
    final view = client.view;
    final profile = view?['profile'];

    return BackHandler(
      onBack: _back,
      child: Stack(fit: StackFit.expand, children: [
        DeckBackground(widget.picture),
        if (client.unsupported || (view != null && profile == null))
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  client.unsupported
                      ? 'Update NerveDeck on this computer to use its deck from this phone.'
                      : 'This deck has no profiles configured.',
                  textAlign: TextAlign.center,
                  style: textStyle(t.subtext),
                ),
              ),
              Pill('Back to devices', _leave, primary: false),
            ]),
          )
        else if (view != null)
          _deck(context, view, cols, rows),
        if (_hint != null)
          Positioned(
            top: MediaQuery.paddingOf(context).top + _topBar + 8,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(color: t.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: t.line)),
                child: Text(_hint!, style: textStyle(t.text, size: 12, weight: FontWeight.w700)),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _deck(BuildContext context, Map<String, dynamic> view, int cols, int rows) {
    final prefs = widget.prefs;
    final insets = MediaQuery.paddingOf(context);
    final tiles = (view['tiles'] as List).cast<Map>();
    final profiles = (view['profiles'] as List).cast<Map>();
    final locked = view['locked'] == true;

    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth - insets.horizontal - 2 * _sideInset;
      final full = box.maxHeight - insets.vertical - _topBar;
      double fit(double h) {
        final byWidth = (w - _gap * (cols - 1)) / cols;
        final byHeight = (h - _gap * (rows - 1)) / rows;
        return (byWidth < byHeight ? byWidth : byHeight).floorToDouble().clamp(24.0, double.infinity);
      }

      // Where there is room beside the square keys (landscape), the bottom buttons stack in
      // the corner and cost the grid no height; else they get a strip under it.
      var size = fit(full - 8);
      final beside = (w - (cols * size + (cols - 1) * _gap)) / 2 + _sideInset >= _sideMargin;
      if (!beside) size = fit(full - _bottomBar);
      final h = beside ? full - 8 : full - _bottomBar;
      final gridW = cols * size + (cols - 1) * _gap, gridH = rows * size + (rows - 1) * _gap;

      Widget place(int col, int row, Widget child, {Key? key}) => Positioned(
        key: key,
        left: col * (size + _gap),
        top: row * (size + _gap),
        width: size,
        height: size,
        child: child,
      );

      Widget tile(Map raw) {
        final m = raw.cast<String, dynamic>();
        final col = m['col'] as int, row = m['row'] as int;
        if (m['kind'] == 'empty') {
          return place(col, row, CellSurface(size: size, glass: _glass, empty: true), key: ValueKey((col, row)));
        }
        final cell = DeckCell(
          tile: m,
          image: client.images[(m['icon'] as Map?)?['id']],
          size: size,
          glass: _glass,
          animate: prefs.animatedIcons,
          onDown: () => _down(m),
          onUp: () => _key('keyUp', m),
        );
        // Cells stay in place; only what is in them changes.
        return place(
          col,
          row,
          AnimatedBuilder(
            animation: _shake,
            child: cell,
            builder: (context, child) => Transform.translate(
              offset: Offset(_shakeTile == m['id'] ? _wave(_shake.value) * 6 : 0, 0),
              child: child,
            ),
          ),
          key: ValueKey((col, row)),
        );
      }

      void lock() {
        _tick();
        client.intent(locked ? 'unlock' : 'lock');
      }

      void menu() {
        _tick();
        widget.onOpenMenu();
      }

      final buttons = [
        _BarButton(icon: locked ? 'lock' : 'unlock', label: locked ? 'Unlock' : 'Lock', active: locked, compact: beside, onTap: lock),
        const SizedBox.square(dimension: 10),
        _BarButton(icon: 'settings', label: 'Devices & settings', compact: beside, onTap: menu),
      ];
      Widget swipeZone(Widget child) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _drag = Offset.zero,
        onHorizontalDragUpdate: (d) => _drag += d.delta,
        onHorizontalDragEnd: (_) => _swipeEnd(),
        child: child,
      );

      return Stack(children: [
        Positioned(
          left: insets.left,
          right: insets.right,
          top: insets.top,
          height: _topBar,
          child: _profileBar(profiles, view['profile'] as String?, locked),
        ),
        Positioned(
          left: insets.left + _sideInset + (w - gridW) / 2,
          top: insets.top + _topBar + (h - gridH) / 2,
          width: gridW,
          height: gridH,
          child: AnimatedBuilder(
            animation: Listenable.merge([_enter, _shake]),
            builder: (context, child) => Opacity(
              opacity: _enter.value,
              child: Transform.translate(
                offset: Offset(
                  (1 - _enter.value) * _dir * _slide +
                      (_shakeTile == null ? _wave(_shake.value) * _shakeDir * _slide * 0.4 : 0),
                  0,
                ),
                child: child,
              ),
            ),
            child: _loading
                ? FadeTransition(
                    opacity: _pulse,
                    child: Stack(children: [
                      for (var i = 0; i < cols * rows; i++)
                        place(i % cols, i ~/ cols, CellSurface(size: size, glass: _glass, empty: true, pressed: true)),
                    ]),
                  )
                : Stack(clipBehavior: Clip.none, children: [for (final m in tiles) tile(m)]),
          ),
        ),
        if (beside)
          Positioned(
            right: insets.right + 12,
            bottom: insets.bottom + 12,
            child: swipeZone(Column(mainAxisSize: MainAxisSize.min, children: buttons)),
          )
        else
          Positioned(
            left: insets.left,
            right: insets.right,
            bottom: insets.bottom,
            height: _bottomBar,
            child: swipeZone(Row(mainAxisAlignment: MainAxisAlignment.center, children: buttons)),
          ),
      ]);
    });
  }

  /// Every profile by name, the active one filled; scrolls sideways.
  Widget _profileBar(List<Map> profiles, String? active, bool locked) {
    final t = ThemeScope.of(context);
    final shown = _loading && _wanted != null ? _wanted : active;

    Widget chip(int i, Map p) {
      final id = p['id'] as String;
      final selected = id == shown;
      final icon = p['icon'] as Map?;
      final image = client.images[icon?['id']];
      return Padding(
        key: _chips.putIfAbsent(id, GlobalKey.new),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Opacity(
          opacity: locked && !selected ? 0.4 : 1,
          child: Semantics(
            selected: selected,
            child: Tap(
              radius: 20,
              color: selected ? Color.alphaBlend(t.accent.withValues(alpha: 0.22), t.panel) : t.panel,
              border: selected ? t.accent : t.line,
              onTap: () => locked && !selected ? _refused({'reason': 'locked'}) : _select(p, i),
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (image != null) ...[
                    SizedBox.square(dimension: 18, child: AtlasIcon(image, icon!.cast<String, dynamic>(), animate: widget.prefs.animatedIcons)),
                    const SizedBox(width: 8),
                  ],
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: Text(
                      p['name'] as String? ?? 'Profile',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textStyle(t.text, size: 13, weight: selected ? FontWeight.w700 : FontWeight.w500),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    // Centred while they fit; all chips are built, so the active one can be scrolled to.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: box.maxWidth - 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [for (final (i, p) in profiles.indexed) chip(i, p)],
          ),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.label, required this.onTap, this.active = false, required this.compact});
  final String icon, label;
  final VoidCallback onTap;
  final bool active, compact;

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    return Semantics(
      button: true,
      label: compact ? label : null,
      child: Tap(
        radius: _button / 2,
        color: active ? Color.alphaBlend(t.accent.withValues(alpha: 0.22), t.panel) : t.panel,
        border: active ? t.accent : t.line,
        onTap: onTap,
        child: Container(
          height: _button,
          width: compact ? _button : null,
          padding: compact ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 18),
          child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            Ico(icon, size: 18, color: t.text),
            if (!compact) ...[const SizedBox(width: 8), Text(label, style: textStyle(t.text, size: 13, weight: FontWeight.w600))],
          ]),
        ),
      ),
    );
  }
}

/// Left, right, left, right, still.
double _wave(double v) => v == 0 || v == 1 ? 0 : (1 - v) * ((v * 5).floor().isEven ? 1 : -1);
