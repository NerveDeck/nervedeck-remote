/// The demo device: a sample deck that needs no computer (and that app store review can try).
/// It stands in for the computer, so the real deck screen draws it unchanged. Presses only
/// change what it shows; no network connection is made.
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';

import '../ui/icons.dart';
import 'client.dart';
import 'prefs.dart';

final demoPc = PcInfo(name: 'Demo device', urls: ['demo://nervedeck'], demo: true);

/// `row,col`: kind, label, icon, and for a toggle its other label and icon; for a folder its
/// keys; for a link the profile it opens.
class _Key {
  const _Key(this.id, this.label, this.icon, {this.kind = 'key', this.on, this.keys, this.to});
  final String id, label, icon, kind;
  final (String, String)? on;
  final Map<(int, int), _Key>? keys;
  final String? to;
}

const _back = _Key('back', 'Back', 'arrow-left', kind: 'back');

const _profiles = <(String, String, String, Map<(int, int), _Key>)>[
  ('stream', 'Streaming', 'radio', {
    (0, 0): _Key('live', 'Go live', 'radio-off', on: ('Live', 'radio')),
    (0, 1): _Key('mic', 'Mic off', 'mic-off', on: ('Mic on', 'mic')),
    (0, 2): _Key('cam', 'Cam off', 'video-off', on: ('Cam on', 'video')),
    (0, 3): _Key('start', 'Start show', 'rocket', kind: 'multi'),
    (1, 0): _Key('game', 'Scene: Gameplay', 'gamepad-2'),
    (1, 2): _Key('brb', 'BRB', 'coffee'),
    (1, 3): _Key('ptt', 'Push to talk', 'mic-off'),
    (3, 0): _Key('scenes', 'Scenes', 'layout-grid', kind: 'folder', keys: {
      (0, 0): _back,
      (0, 1): _Key('s-cam', 'Camera', 'video'),
      (0, 2): _Key('s-screen', 'Screen', 'monitor'),
      (0, 3): _Key('s-chat', 'Just chatting', 'message-square'),
      (1, 0): _Key('s-start', 'Starting soon', 'timer'),
      (1, 2): _Key('s-end', 'Ending', 'sparkles'),
    }),
    (3, 2): _Key('clip', 'Clip that', 'scissors'),
    (3, 3): _Key('to-music', 'Music', 'music', kind: 'link', to: 'music'),
  }),
  ('music', 'Music', 'music', {
    (0, 0): _Key('prev', 'Previous', 'skip-back'),
    (0, 1): _Key('play', 'Play', 'play', on: ('Pause', 'pause')),
    (0, 2): _Key('next', 'Next', 'skip-forward'),
    (1, 0): _Key('now', 'Midnight Drive', 'disc-3'),
    (1, 2): _Key('shuffle', 'Shuffle off', 'shuffle', on: ('Shuffle on', 'shuffle')),
    (2, 2): _Key('repeat', 'Repeat off', 'repeat', on: ('Repeat one', 'repeat-1')),
    (3, 3): _Key('to-work', 'Work', 'briefcase', kind: 'link', to: 'work'),
  }),
  ('work', 'Work', 'briefcase', {
    (0, 0): _Key('copy', 'Copy', 'copy'),
    (0, 1): _Key('paste', 'Paste', 'clipboard'),
    (0, 2): _Key('undo', 'Undo', 'undo-2'),
    (0, 3): _Key('redo', 'Redo', 'redo-2'),
    (1, 0): _Key('focus', 'Focus 25 min', 'timer', kind: 'multi'),
    (1, 2): _Key('dnd', 'Alerts on', 'bell', on: ('Do not disturb', 'bell-off')),
    (1, 3): _Key('lockscreen', 'Lock screen', 'lock'),
    (2, 0): _Key('terminal', 'Terminal', 'terminal'),
    (2, 1): _Key('shot', 'Screenshot', 'camera'),
    (2, 2): _Key('apps', 'Apps', 'app-window', kind: 'folder', keys: {
      (0, 0): _back,
      (0, 1): _Key('browser', 'Browser', 'globe'),
      (0, 2): _Key('mail', 'Mail', 'mail'),
      (0, 3): _Key('calendar', 'Calendar', 'calendar'),
      (1, 0): _Key('code', 'Code editor', 'code'),
      (1, 2): _Key('player', 'Music', 'headphones'),
    }),
    (2, 3): _Key('to-stream', 'Streaming', 'radio', kind: 'link', to: 'stream'),
    (3, 3): _Key('night', 'Day', 'sun', on: ('Night light', 'moon')),
  }),
];

const _tracks = ['Midnight Drive', 'Neon Rain', 'Slow Orbit', 'Paper Planes', 'Low Tide', 'Static Bloom'];

class DemoClient extends DeckClient {
  DemoClient() {
    _timers.add(Timer(const Duration(milliseconds: 250), () {
      wasApproved = true;
      setPhase(Phase.approved);
      onEvent?.call('theme', {'id': 'nervedeck-auto'});
      reopenDeck();
    }));
  }

  var _profile = 0;
  _Key? _folder;
  var _locked = false;
  var _cols = 4, _rows = 4;
  var _rev = 0;
  var _track = 0;
  String? _ink, _cardInk;
  final _on = <String>{'mic', 'cam'};
  final _flash = <String, String>{};
  final _timers = <Timer>[];
  bool _gone = false;

  /// The colours the icons are drawn in (a computer takes them from its theme).
  void setInk(String ink, String cardInk) {
    if (ink == _ink && cardInk == _cardInk) return;
    _ink = ink;
    _cardInk = cardInk;
    if (view != null) enqueue(_push);
  }

  Future<Map<String, dynamic>> _icon(String name, String ink, Set<String> used) async {
    final id = 'demo:$name:$ink';
    if (used.add(id) && !images.containsKey(id)) {
      final info = await vg.loadPicture(SvgStringLoader(iconSvg(name, color: ink, stroke: 2)), null);
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..scale(4)
        ..drawPicture(info.picture);
      putImage(id, await recorder.endRecording().toImage(96, 96));
      info.picture.dispose();
    }
    return {'id': id, 'w': 96, 'h': 96, 'frames': 1};
  }

  Future<void> _push() async {
    if (_gone) return;
    final (id, _, _, keys) = _profiles[_profile];
    final grid = _folder?.keys ?? keys;
    final ink = _ink ?? '#e8e8f0';
    final used = <String>{};
    final tiles = <Map<String, dynamic>>[];
    for (var r = 0; r < _rows; r++) {
      for (var c = 0; c < _cols; c++) {
        final k = grid[(r, c)];
        if (k == null) {
          tiles.add({'id': '@$r,$c', 'col': c, 'row': r, 'kind': 'empty'});
          continue;
        }
        final on = k.on != null && _on.contains(k.id);
        final flash = _flash[k.id];
        var label = flash ?? (on ? k.on!.$1 : k.label);
        if (k.id == 'now' && flash == null) label = _tracks[_track];
        tiles.add({
          'id': k.id, 'col': c, 'row': r, 'kind': k.kind, 'title': label,
          'icon': await _icon(flash != null ? 'check' : (on ? k.on!.$2 : k.icon), ink, used),
          if (k.kind == 'folder' || k.kind == 'link') 'badge': k.kind,
        });
      }
    }
    showView({
      'rev': ++_rev,
      'profiles': [
        for (final p in _profiles) {'id': p.$1, 'name': p.$2, 'icon': await _icon(p.$3, _cardInk ?? ink, used)},
      ],
      'profile': id,
      'index': _profile,
      'locked': _locked,
      'back': _folder != null,
      'cols': _cols,
      'rows': _rows,
      'tiles': tiles,
    });
  }

  /// A check mark for a moment, so a press visibly did something.
  void _done(String key, [String label = 'Done']) {
    _flash[key] = label;
    _timers.add(Timer(const Duration(milliseconds: 900), () {
      _flash.remove(key);
      enqueue(_push);
    }));
  }

  void _run(_Key k) {
    if (k.on != null) {
      _on.contains(k.id) ? _on.remove(k.id) : _on.add(k.id);
    } else if (k.id == 'start') {
      _on.addAll(['live', 'mic', 'cam']);
      _done(k.id, 'Show started');
    } else if (k.id == 'focus') {
      _on.add('dnd');
      _done(k.id, 'Focus on');
    } else if (k.id == 'next' || k.id == 'prev') {
      _track = (_track + (k.id == 'next' ? 1 : -1)) % _tracks.length;
      _on.add('play');
    } else if (k.id == 'now') {
      _on.contains('play') ? _on.remove('play') : _on.add('play');
    } else {
      _done(k.id);
    }
  }

  bool _go(int to) {
    if (_locked) return false;
    _profile = to;
    _folder = null;
    return true;
  }

  @override
  Future<Json> call(String cmd, Json p) async {
    if (_gone) return {};
    var refused = false;
    String? tile;
    if (cmd == 'deck_view_open') {
      _cols = p['cols'] as int;
      _rows = p['rows'] as int;
    } else if (cmd != 'deck_view_intent') {
      return {};
    }
    switch (p['intent']) {
      case 'set_size':
        _cols = p['cols'] as int;
        _rows = p['rows'] as int;
      case 'lock':
        _locked = true;
      case 'unlock':
        _locked = false;
      case 'select_profile':
        final i = _profiles.indexWhere((x) => x.$1 == p['profile']);
        if (i >= 0) refused = !_go(i);
      case 'back':
        _folder = null;
      case 'swipe':
        final dir = p['dir'] as int;
        if (dir < 0 && _folder != null) {
          _folder = null;
        } else {
          refused = !_go((_profile + dir) % _profiles.length);
        }
      case 'input':
        final at = p['payload']['coordinates'] as Map;
        final k = (_folder?.keys ?? _profiles[_profile].$4)[(at['row'] as int, at['column'] as int)];
        if (k == null) break;
        // A key runs on release; folders, links and Back act on the finger going down.
        if (p['event'] == 'keyUp' && (k.kind == 'key' || k.kind == 'multi')) {
          _run(k);
        } else if (p['event'] == 'keyDown') {
          if (k.kind == 'back') _folder = null;
          if (k.kind == 'folder') _folder = k;
          if (k.kind == 'link' && !_go(_profiles.indexWhere((x) => x.$1 == k.to))) {
            refused = true;
            tile = k.id;
          }
        }
    }
    await enqueue(_push);
    return refused ? {'refused': {'reason': 'locked', 'tile': tile}} : {};
  }

  @override
  void dispose() {
    _gone = true;
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }
}
