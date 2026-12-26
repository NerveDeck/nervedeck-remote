/// One computer: its connection and its deck view. The phone is a dumb terminal: which keys
/// exist and what they show is the computer's; this draws what it sends and says what was
/// touched. Of the images, only those of the view on screen are kept.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../src/rust/api/link.dart' as rust;
import 'net.dart';
import 'prefs.dart';

enum Phase { connecting, resuming, pending, approved, denied, closed, suspended }

typedef Json = Map<String, dynamic>;

abstract class DeckClient extends ChangeNotifier {
  Phase phase = Phase.connecting;
  String? pairingCode;
  String? denyReason;
  int failures = 0;
  bool wasApproved = false;

  /// The deck view as sent, or null before the first.
  Json? view;

  /// The images of the view on screen, by the id a tile's icon names.
  Map<String, ui.Image> images = {};

  /// This computer cannot send a deck view (too old).
  bool unsupported = false;

  void Function(String name, Json payload)? onEvent;
  void Function(String name, Uint8List bytes)? onPicture;
  void Function(Phase)? onPhase;

  (int, int)? _grid;

  /// `dark` or `light`, as this phone shows its keys: the computer draws the icons to stand out on them.
  String _appearance = 'dark';

  /// Reopened: the next view is taken whatever its rev; the old one stays up until then.
  bool _anyRev = false;
  bool _disposed = false;

  /// One at a time, in order: a view waits for the images decoded before it.
  Future<void> _queue = Future.value();
  final _arrived = <String, ui.Image>{};

  void setPhase(Phase p) {
    phase = p;
    onPhase?.call(p);
    changed();
  }

  void changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> enqueue(FutureOr<void> Function() job) =>
      _queue = _queue.then((_) => job()).catchError((Object e) => debugPrint('link: $e'));

  Future<void> takeImage(String id, Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    putImage(id, (await codec.getNextFrame()).image);
    codec.dispose();
  }

  void putImage(String id, ui.Image image) {
    _arrived[id] = image;
    // Images whose view never came (a stale one was refused) must not pile up.
    while (_arrived.length > 96) {
      _arrived.remove(_arrived.keys.first)?.dispose();
    }
  }

  static Iterable<String> _icons(Json v) sync* {
    for (final list in [v['tiles'], v['profiles']]) {
      for (final t in list as List? ?? const []) {
        final id = (t['icon'] as Map?)?['id'];
        if (id is String) yield id;
      }
    }
  }

  /// `next` is what the phone draws now: its images are the ones that arrived, else the ones
  /// it had. Swapped in one step, so there is never an empty moment.
  void showView(Json next) {
    final rev = next['rev'];
    if (rev is! int || (!_anyRev && view != null && rev < (view!['rev'] as int))) return;
    _anyRev = false;
    final kept = <String, ui.Image>{};
    for (final id in _icons(next)) {
      final image = _arrived.remove(id) ?? images[id];
      if (image != null) kept[id] = image;
    }
    final dropped = images.values.where((i) => !kept.containsValue(i)).toList();
    images = kept;
    view = next;
    unsupported = false;
    changed();
    // After the frame that stops painting them.
    ui.PlatformDispatcher.instance.scheduleFrame();
    Timer(const Duration(milliseconds: 200), () {
      for (final i in dropped) {
        i.dispose();
      }
    });
  }

  /// A `deck-tiles` push: changed tiles, made for view `base`.
  void patchView(Json patch) {
    final old = view;
    if (_anyRev) return; // the whole view is on its way
    if (old == null || patch['base'] != old['rev']) {
      if (_grid != null) unawaited(_open()); // missed a step: start again from a whole view
      return;
    }
    final byId = {for (final t in patch['tiles'] as List) t['id']: t};
    showView({...old, 'rev': patch['rev'], 'tiles': [for (final t in old['tiles'] as List) byId[t['id']] ?? t]});
  }

  /// Show a `cols` × `rows` deck: opens the view, or tells the computer the new size.
  void openDeck(int cols, int rows) {
    if (_grid == (cols, rows)) return;
    final had = _grid != null && view != null;
    _grid = (cols, rows);
    if (phase != Phase.approved) return;
    if (had) {
      unawaited(intent('set_size', {'cols': cols, 'rows': rows}));
    } else {
      unawaited(_open());
    }
  }

  /// The phone shows this mode now: an open deck gets its icons again in the ink for it.
  void setAppearance(String mode) {
    if (_appearance == mode) return;
    _appearance = mode;
    if (_grid != null && phase == Phase.approved) unawaited(intent('set_appearance', {'appearance': mode}));
  }

  /// A new connection starts its own revs.
  void reopenDeck() {
    if (_grid != null) unawaited(_open());
  }

  Future<void> _open() async {
    final grid = _grid;
    if (grid == null) return;
    _anyRev = true;
    try {
      await call('deck_view_open', {'cols': grid.$1, 'rows': grid.$2, 'appearance': _appearance});
    } catch (e) {
      final msg = '$e';
      if (msg.contains('forbidden') || msg.contains('unknown command')) {
        unsupported = true;
        changed();
      } else {
        debugPrint('deck_view_open: $e');
      }
    }
  }

  /// What the user did; answers `{refused?}` once its view is on screen.
  Future<Json> intent(String name, [Json params = const {}]) async {
    try {
      return await call('deck_view_intent', {...params, 'intent': name});
    } catch (e) {
      debugPrint('$name: $e');
      return {};
    }
  }

  /// A command; a view in its answer is shown before this completes.
  Future<Json> call(String cmd, Json params);

  void retry() {}
  void reconnectNow() {}
  void suspend() {}
  void resume() {}

  @override
  void dispose() {
    _disposed = true;
    for (final i in [...images.values, ..._arrived.values]) {
      i.dispose();
    }
    images = {};
    super.dispose();
  }
}

class LinkClient extends DeckClient {
  LinkClient(this.info, this.prefs, {required this.label, required this.have, required bool mayPair})
    : _mayPair = mayPair,
      _repair = mayPair {
    _connect();
  }

  PcInfo info;
  final Prefs prefs;
  final String label;
  final List<String> Function() have;
  final bool _repair;
  bool _mayPair;

  static int _sessions = 0;
  int _session = 0;
  int _calls = 0;
  final _pending = <int, Completer<Json>>{};
  StreamSubscription<rust.LinkEvent>? _sub;
  Timer? _timer;
  int _attempts = 0;
  int _url = 0;
  bool _suspended = false;
  bool _closed = false;

  void _drop() {
    _timer?.cancel();
    _sub?.cancel();
    _sub = null;
    rust.close(session: _session);
    for (final c in _pending.values) {
      c.completeError('connection closed');
    }
    _pending.clear();
  }

  void _connect({bool resuming = false}) {
    if (_closed || _suspended) return;
    _drop();
    final session = _session = ++_sessions;
    setPhase(resuming ? Phase.resuming : Phase.connecting);
    unawaited(_openLink(session));
  }

  Future<void> _openLink(int session) async {
    var url = info.urls[_url % info.urls.length];
    if (info.urls.length > 1) {
      // Several addresses (LAN, Tailscale): start with one that answers now, so an address that
      // only works at home doesn't cost a timeout away from it. None answering: take turns.
      final first = await firstReachable(info.urls, id: info.id);
      if (session != _session || _closed || _suspended) return;
      if (first != null) {
        url = first;
        _url = info.urls.indexOf(first);
      }
    }
    final key = info.key;
    _sub = rust
        .connect(
          session: session,
          args: rust.ConnectArgs(
            url: url,
            label: label,
            keyHex: prefs.keyHex,
            phoneId: prefs.phoneId,
            pinned: prefs.pairing(key)?.pcKey,
            pcId: info.id,
            pair: _mayPair,
            have: have(),
          ),
        )
        .listen((e) {
          if (session == _session) enqueue(() => session == _session ? _handle(e) : null);
        });
  }

  Future<void> _handle(rust.LinkEvent e) async {
    switch (e.kind) {
      case 'pairing':
        pairingCode = e.text.isEmpty ? null : e.text;
        setPhase(Phase.pending);
      case 'approved':
        prefs.savePairing(info.key, Pairing(e.text, true));
        _mayPair = _repair;
        _attempts = 0;
        failures = 0;
        denyReason = null;
        pairingCode = null;
        wasApproved = true;
        setPhase(Phase.approved);
        reopenDeck();
      case 'asset':
        // The phone's picture is named by its SHA-256; the deck's icon ids are shorter.
        if (e.text.length == 64) {
          onPicture?.call(e.text, e.bytes);
        } else {
          await takeImage(e.text, e.bytes);
        }
      case 'event':
        final m = jsonDecode(e.text) as Json;
        final payload = m['payload'];
        if (payload is! Map) return;
        final p = payload.cast<String, dynamic>();
        switch (m['event']) {
          case 'deck-view':
            showView(p);
          case 'deck-tiles':
            patchView(p);
          default:
            onEvent?.call(m['event'] as String, p);
        }
      case 'answer':
        final c = _pending.remove(e.id);
        if (c == null) return;
        if (!e.ok) return c.completeError(e.text);
        final result = jsonDecode(e.text);
        final map = result is Map ? result.cast<String, dynamic>() : <String, dynamic>{};
        // `deck_view_open` answers with the view, an intent with `{ view }`.
        final v = map['view'] ?? map;
        if (v is Map && v['rev'] != null) showView(v.cast<String, dynamic>());
        c.complete(map);
      case 'closed':
        _closedBy(e.text);
    }
  }

  void _closedBy(String why) {
    final approved = phase == Phase.approved;
    _drop();
    pairingCode = null;
    if (why.isEmpty || why == 'other-pc') {
      if (!approved) _url++;
      if (!approved) failures++;
      setPhase(Phase.closed);
      _schedule();
      return;
    }
    denyReason = why.startsWith('denied:') ? why.substring(7) : why;
    setPhase(Phase.denied);
  }

  void _schedule() {
    if (_closed || _suspended) return;
    final seconds = (2 << _attempts.clamp(0, 3)).clamp(2, 15);
    _attempts++;
    _timer = Timer(Duration(seconds: seconds), _connect);
  }

  @override
  Future<Json> call(String cmd, Json params) {
    if (phase != Phase.approved) return Future.error('connection closed');
    final id = ++_calls;
    final c = _pending[id] = Completer<Json>();
    rust.call(session: _session, id: id, cmd: cmd, params: jsonEncode(params));
    return c.future;
  }

  /// The addresses or name changed.
  void retarget(PcInfo next) {
    info = next;
    _url = 0;
  }

  @override
  void retry() {
    // A changed PC key: the user chose to pair again.
    if (denyReason == 'pc-key-changed') prefs.savePairing(info.key, null);
    denyReason = null;
    _mayPair = true;
    _attempts = 0;
    _connect();
  }

  @override
  void reconnectNow() {
    if (phase == Phase.denied || phase == Phase.approved || phase == Phase.pending) return;
    _attempts = 0;
    _connect();
  }

  @override
  void suspend() {
    if (_closed || _suspended) return;
    _suspended = true;
    _drop();
    _session = 0;
    if (phase != Phase.denied) setPhase(Phase.suspended);
  }

  @override
  void resume() {
    if (_closed || !_suspended) return;
    _suspended = false;
    if (phase == Phase.denied) return;
    _attempts = 0;
    _connect(resuming: true);
  }

  @override
  void dispose() {
    _closed = true;
    _drop();
    super.dispose();
  }
}
