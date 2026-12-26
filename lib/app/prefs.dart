/// Everything the app remembers: settings, known computers, this phone's identity.
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../src/rust/api/link.dart' as rust;

/// A computer: `key` is `id:<its id>`, or its address when it has none. `urls` are its
/// WebSocket addresses, newest first.
class PcInfo {
  PcInfo({this.id, required this.name, required this.urls, this.demo = false});
  final String? id;
  final String name;
  final List<String> urls;
  final bool demo;

  String get url => urls.first;
  String get host => Uri.tryParse(url)?.host ?? url;
  String get key => id != null ? 'id:$id' : url;
  bool get hasFallbackName => name == fallbackName(url);

  static String fallbackName(String url) => 'NerveDeck on ${Uri.tryParse(url)?.host ?? url}';

  /// How many addresses are kept per computer (LAN, Tailscale, older ones as hints).
  static const maxUrls = 6;

  /// True for a `ws://` or `wss://` address with a host.
  static bool isWsUrl(Object? url) {
    if (url is! String || url.isEmpty) return false;
    final uri = Uri.tryParse(url);
    return uri != null && (uri.scheme == 'ws' || uri.scheme == 'wss') && uri.host.isNotEmpty;
  }

  /// The valid `ws://` addresses in a JSON list (a QR's or `host-info`'s `urls`), in order.
  static List<String> wsUrls(Object? list) => [
    if (list is List)
      for (final u in list)
        if (isWsUrl(u)) u as String,
  ];

  /// From a pairing QR or a `/discover` answer: `{ws | http, urls?, name, id}`. `urls` (newer
  /// computers) holds every address, the LAN one first, then e.g. a Tailscale one.
  static PcInfo? from(Object? json) {
    if (json is! Map) return null;
    var ws = json['ws'];
    if (ws is! String || ws.isEmpty) {
      final http = Uri.tryParse('${json['http'] ?? ''}');
      if (http == null || http.host.isEmpty) return null;
      ws = 'ws://${http.authority}/ws';
    }
    if (!isWsUrl(ws)) return null;
    final id = json['id'];
    final name = json['name'];
    return PcInfo(
      id: id is String && id.isNotEmpty ? id : null,
      name: name is String && name.trim().isNotEmpty ? name.trim() : fallbackName(ws),
      urls: {ws, ...wsUrls(json['urls'])}.take(maxUrls).toList(),
    );
  }

  /// `this` updated with what [found] says now: its addresses first, older ones kept as hints.
  PcInfo merged(PcInfo found) => PcInfo(
    id: found.id ?? id,
    name: found.hasFallbackName && !hasFallbackName ? name : found.name,
    urls: {...found.urls, ...urls}.take(maxUrls).toList(),
  );

  /// `this` with the addresses the computer says it has (`host-info`) first, older ones kept as hints.
  PcInfo withUrls(List<String> more) => PcInfo(id: id, name: name, urls: {...more, ...urls}.take(maxUrls).toList());

  Map<String, dynamic> toJson() => {'id': ?id, 'name': name, 'urls': urls};
  static PcInfo fromSaved(Map<String, dynamic> j) =>
      PcInfo(id: j['id'] as String?, name: j['name'] as String, urls: List<String>.from(j['urls'] as List));
}

class Pairing {
  const Pairing(this.pcKey, this.approved);
  final String pcKey;
  final bool approved;
}

enum Appearance {
  system('System', 'Dark or light, as your phone is'),
  dark('Dark', 'Always dark'),
  light('Light', 'Always light');

  const Appearance(this.label, this.hint);
  final String label, hint;
}

enum ScreenMode {
  on('Always on', 'The deck stays lit while it is open', null),
  dim1('Dim after 1 min', 'Stays on, dims when untouched; a touch wakes it', 1),
  dim5('Dim after 5 min', 'Stays on, dims when untouched; a touch wakes it', 5),
  dim15('Dim after 15 min', 'Stays on, dims when untouched; a touch wakes it', 15),
  system('Phone timeout', 'Turns off after your phone’s screen timeout', null);

  const ScreenMode(this.label, this.hint, this.dimMinutes);
  final String label, hint;
  final int? dimMinutes;
}

enum Orientations {
  auto('Dynamic', 'Rotates with your device'),
  portrait('Portrait', 'Always upright'),
  landscape('Landscape', 'Always sideways');

  const Orientations(this.label, this.hint);
  final String label, hint;
}

const maxGrid = 8;

class Prefs extends ChangeNotifier {
  Prefs._(this._p, this.keyHex, this.phoneId);
  @visibleForTesting
  Prefs.test(SharedPreferences p) : this._(p, '', 'bd-test');
  final SharedPreferences _p;

  /// This phone's Noise private key (kept in the Android keystore) and stable id.
  final String keyHex, phoneId;

  static Future<Prefs> load() async {
    final p = await SharedPreferences.getInstance();
    const secure = FlutterSecureStorage();
    String? key;
    try {
      key = await secure.read(key: 'link_key');
    } catch (_) {
      // A restored backup cannot be decrypted: a new phone to the PCs.
    }
    if (key == null) {
      key = rust.newKey();
      await secure.write(key: 'link_key', value: key);
    }
    var id = p.getString('phone_id');
    if (id == null) {
      final r = Random.secure();
      id = 'bd-${List.generate(24, (_) => r.nextInt(16).toRadixString(16)).join()}';
      await p.setString('phone_id', id);
    }
    return Prefs._(p, key, id);
  }

  // ── Settings ──
  int get cols => _p.getInt('cols') ?? 4;
  int get rows => _p.getInt('rows') ?? 4;
  void setGrid(int cols, int rows) {
    _p.setInt('cols', cols.clamp(1, maxGrid));
    _p.setInt('rows', rows.clamp(1, maxGrid));
    notifyListeners();
  }

  Appearance get appearance => Appearance.values[_p.getInt('appearance') ?? 0];
  set appearance(Appearance v) => _set(() => _p.setInt('appearance', v.index));
  Orientations get orientation => Orientations.values[_p.getInt('orientation') ?? 0];
  set orientation(Orientations v) => _set(() => _p.setInt('orientation', v.index));
  ScreenMode get screenMode => ScreenMode.values[_p.getInt('screen_mode') ?? 0];
  set screenMode(ScreenMode v) => _set(() => _p.setInt('screen_mode', v.index));
  bool get burnInSweep => _p.getBool('burn_in') ?? true;
  set burnInSweep(bool v) => _set(() => _p.setBool('burn_in', v));
  bool get glassBlur => _p.getBool('glass_blur') ?? false;
  set glassBlur(bool v) => _set(() => _p.setBool('glass_blur', v));
  bool get haptics => _p.getBool('haptics') ?? true;
  set haptics(bool v) => _set(() => _p.setBool('haptics', v));
  bool get animatedIcons => _p.getBool('animate_icons') ?? true;
  set animatedIcons(bool v) => _set(() => _p.setBool('animate_icons', v));
  bool get radioAwake => _p.getBool('radio_awake') ?? true;
  set radioAwake(bool v) => _set(() => _p.setBool('radio_awake', v));
  bool? get onboarded => _p.getBool('onboarded');
  set onboarded(bool? v) => _set(() => v == null ? _p.remove('onboarded') : _p.setBool('onboarded', v));

  void _set(Future<bool> Function() write) {
    write();
    notifyListeners();
  }

  // ── Computers ──
  Map<String, dynamic> _map(String key) {
    try {
      return jsonDecode(_p.getString(key) ?? '{}') as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  void _put(String key, String entry, Object? value) {
    final m = _map(key);
    value == null ? m.remove(entry) : m[entry] = value;
    _p.setString(key, jsonEncode(m));
  }

  List<PcInfo> get knownPcs =>
      [for (final v in _map('pcs').values) PcInfo.fromSaved(v as Map<String, dynamic>)];
  void savePc(PcInfo pc) => _put('pcs', pc.key, pc.toJson());

  Pairing? pairing(String key) {
    final v = _map('pairing')[key];
    return v is Map ? Pairing(v['pcKey'] as String, v['approved'] == true) : null;
  }

  void savePairing(String key, Pairing? v) =>
      _put('pairing', key, v == null ? null : {'pcKey': v.pcKey, 'approved': v.approved});

  Map<String, dynamic>? powerInfo(String key) => _map('power')[key] as Map<String, dynamic>?;
  void savePowerInfo(String key, Object? info) => _put('power', key, info);

  /// The computers that hold this phone's profile lock (the lock itself is the PC's).
  bool isLocked(String key) => _map('locks')[key] == true;
  void setLocked(String key, bool v) => _put('locks', key, v ? true : null);

  /// The picture a computer chose for this phone, by its SHA-256.
  String? picture(String key) => _map('pictures')[key] as String?;
  Set<String> get pictures => {for (final v in _map('pictures').values) v as String};
  void savePicture(String key, String? hash) => _put('pictures', key, hash);

  String? get lastPc => _p.getString('last_pc');
  set lastPc(String? v) => v == null ? _p.remove('last_pc') : _p.setString('last_pc', v);

  void forgetPc(String key) {
    for (final m in ['pcs', 'pairing', 'power', 'locks', 'pictures']) {
      _put(m, key, null);
    }
  }

  /// What the app kept while computers sent it whole themes.
  void dropThemes() {
    _p.remove('theme_specs');
    _p.remove('last_theme');
  }
}
