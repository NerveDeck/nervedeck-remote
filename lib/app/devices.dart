/// Every connected computer, once per app run. Several can be connected at once; each keeps its
/// socket open, so switching is instant. Computers that approved this phone are reconnected on
/// start; a few seconds after the app leaves the screen every connection is suspended.
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';

import 'client.dart';
import 'demo.dart';
import 'net.dart';
import 'platform.dart';
import 'prefs.dart';
import 'themes.dart';

class Conn {
  Conn(this.info, this.client, this.auto);
  PcInfo info;
  final DeckClient client;

  /// A background reconnect: it never asks the computer to approve the phone.
  final bool auto;

  bool get ready => client.phase == Phase.approved && client.wasApproved;
}

class Devices extends ChangeNotifier with WidgetsBindingObserver {
  Devices(this.prefs, this.look) {
    look.addListener(_look);
  }
  final Prefs prefs;
  final Look look;

  /// By device key, in connect order.
  final Map<String, Conn> connections = {};
  late List<PcInfo> known = prefs.knownPcs;
  String _label = 'NerveDeck';

  /// Logical screen size, told to the computer so it can draw this phone true to shape.
  Size screen = Size.zero;

  final _lastLocate = <String, DateTime>{};
  bool _locating = false;
  Timer? _suspend;
  StreamSubscription<List<ConnectivityResult>>? _network;

  Future<void> start() async {
    _label = await deviceName();
    WidgetsBinding.instance.addObserver(this);
    // Wi-Fi, mobile data or a VPN back: reconnect now instead of after the backoff.
    _network = Connectivity().onConnectivityChanged.listen((r) {
      if (online(r)) {
        for (final c in connections.values) {
          c.client.reconnectNow();
        }
      }
    });
    for (final pc in known) {
      if (prefs.pairing(pc.key)?.approved == true) connect(pc, auto: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _suspend?.cancel();
      _suspend = null;
      for (final c in connections.values) {
        c.client.resume();
      }
    } else if (state == AppLifecycleState.paused) {
      // Short on purpose: a frozen app's sockets stay open on the computer.
      _suspend ??= Timer(const Duration(seconds: 5), () {
        for (final c in connections.values) {
          c.client.suspend();
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    look.removeListener(_look);
    _network?.cancel();
    super.dispose();
  }

  /// Dark turned light or back: every computer draws its icons for it, not only the one on screen.
  void _look() {
    for (final c in connections.values) {
      c.client.setAppearance(look.mode);
    }
  }

  void connect(PcInfo info, {bool auto = false}) {
    final existing = connections[info.key];
    if (existing != null) {
      // A tap on a background connect that was never approved may pair.
      if (!auto && existing.auto && !existing.client.wasApproved) {
        _remove(info.key);
      } else {
        return;
      }
    }
    final key = info.key;
    final DeckClient client = info.demo
        ? DemoClient()
        : LinkClient(info, prefs, label: _label, have: () => look.have, mayPair: !auto);
    final conn = connections[key] = Conn(info, client, auto);
    client.setAppearance(look.mode);
    client.onPicture = look.takePicture;
    client.onEvent = (name, payload) => _event(conn, name, payload);
    client.onPhase = (phase) => _phase(conn, phase);
    client.addListener(notifyListeners);
    notifyListeners();
  }

  bool _current(Conn c) => connections[c.info.key] == c;

  void _phase(Conn conn, Phase phase) {
    if (!_current(conn)) return;
    if (phase == Phase.approved && !conn.info.demo) {
      _save(conn.info);
      final w = screen.shortestSide.round(), h = screen.longestSide.round();
      if (w > 0) conn.client.call('set_device_info', {'width': w, 'height': h}).ignore();
    }
    if (phase == Phase.closed && conn.client.failures >= 3 && (conn.client.wasApproved || conn.auto)) {
      unawaited(_locate(conn));
    }
    if (phase == Phase.denied && conn.client.denyReason == 'stale-token') {
      // The computer removed this phone: forget it quietly; tapping it again pairs.
      scheduleMicrotask(() => forget(conn.info.key));
    }
  }

  void _event(Conn conn, String name, Map<String, dynamic> payload) {
    if (!_current(conn)) return;
    switch (name) {
      case 'theme':
        // Only its picture for this phone: dark or light is the phone's own.
        look.choosePicture(conn.info.key, payload['background']);
        notifyListeners();
      case 'power-info':
        prefs.savePowerInfo(conn.info.key, payload);
      case 'host-info':
        final n = payload['name'];
        var info = conn.info;
        if (n is String && n.trim().isNotEmpty && n.trim() != info.name) {
          info = PcInfo(id: info.id, name: n.trim(), urls: info.urls);
        }
        // Every address it has (LAN, any VPN): a phone paired at home can connect away from it.
        final urls = PcInfo.wsUrls(payload['urls']);
        if (urls.isNotEmpty) info = info.withUrls(urls);
        if (info.name != conn.info.name || info.urls.join(' ') != conn.info.urls.join(' ')) _save(info);
    }
  }

  void _save(PcInfo info) {
    prefs.savePc(info);
    known = prefs.knownPcs;
    final conn = connections[info.key];
    if (conn != null) {
      conn.info = info;
      if (conn.client case final LinkClient c) c.retarget(info);
    }
    notifyListeners();
  }

  /// A known computer answered at [found]: make that its newest address and reconnect there.
  void noteAddress(PcInfo found) {
    final saved = known.where((p) => p.key == found.key).firstOrNull;
    if (saved == null || saved.url == found.url) return;
    _save(saved.merged(found));
    connections[found.key]?.client.reconnectNow();
  }

  /// A computer that stopped answering may have moved to a new address.
  Future<void> _locate(Conn conn) async {
    final key = conn.info.key;
    final last = _lastLocate[key];
    if (_locating || conn.info.id == null) return;
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 2)) return;
    _locating = true;
    _lastLocate[key] = DateTime.now();
    var found = false;
    try {
      await scanNetwork(
        known: [conn.info],
        onFound: (pc) {
          if (pc.id == conn.info.id) {
            found = true;
            noteAddress(pc);
          }
        },
        cancelled: () => found || !_current(conn) || conn.client.phase == Phase.approved,
      );
    } finally {
      _locating = false;
    }
  }

  void _remove(String key) {
    final c = connections.remove(key);
    if (c == null) return;
    c.client.removeListener(notifyListeners);
    c.client.onPhase = null;
    c.client.onEvent = null;
    // After the widgets that draw its images are gone.
    Timer(const Duration(milliseconds: 500), c.client.dispose);
  }

  void disconnect(String key) {
    _remove(key);
    notifyListeners();
  }

  void disconnectAll() {
    for (final key in connections.keys.toList()) {
      _remove(key);
    }
    notifyListeners();
  }

  void forget(String key) {
    _remove(key);
    prefs.forgetPc(key);
    known = prefs.knownPcs;
    notifyListeners();
  }
}

/// What a computer's tile or drawer row says about its connection.
({String text, bool ready, bool busy, bool retry, String? code}) statusOf(DeckClient c) {
  ({String text, bool ready, bool busy, bool retry, String? code}) s(
    String text, {
    bool ready = false,
    bool busy = false,
    bool retry = false,
    String? code,
  }) => (text: text, ready: ready, busy: busy, retry: retry, code: code);
  final code = c.pairingCode;
  return switch (c.phase) {
    Phase.approved => s('Connected', ready: true),
    Phase.pending when code != null => s('Approve on your computer if it shows ${spacedCode(code)}', busy: true, code: code),
    Phase.pending => s('Approve on your computer', busy: true),
    Phase.denied => s(
      switch (c.denyReason) {
        'pc-key-changed' => "This computer's identity changed: it was reset, or another computer is posing as it. "
            'Tap to pair again only if you trust it.',
        'update-pc' => 'Update NerveDeck on this computer to connect (the phone link is now encrypted).',
        'handshake-failed' => 'Could not set up a secure connection. Tap to try again.',
        final r => r ?? 'This device was not approved.',
      },
      retry: true,
    ),
    _ when c.wasApproved => s('Reconnecting…', busy: true),
    Phase.closed => s('Offline · retrying', busy: true),
    _ => s('Connecting…', busy: true),
  };
}

String spacedCode(String code) => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;
