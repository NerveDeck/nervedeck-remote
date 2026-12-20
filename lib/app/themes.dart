/// How a theme spec becomes what the app draws with. The computer picks the theme; the phone
/// ships two built-ins (Midnight and Daylight) and keeps what the computer pushes.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'prefs.dart';

/// `#rgb`, `#rrggbb`, `#rrggbbaa`, `rgb()` or `rgba()`.
Color parseColor(Object? v, [Color fallback = const Color(0xff000000)]) {
  if (v is! String) return fallback;
  final s = v.trim();
  if (s.startsWith('#')) {
    var h = s.substring(1);
    if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
    final n = int.tryParse(h, radix: 16);
    if (n == null) return fallback;
    return h.length == 8 ? Color((n >> 8) | ((n & 0xff) << 24)) : Color(0xff000000 | n);
  }
  final m = RegExp(r'rgba?\(([^)]*)\)').firstMatch(s);
  final p = m?.group(1)?.split(',').map((x) => double.tryParse(x.trim())).toList();
  if (p == null || p.length < 3 || p.any((x) => x == null)) return fallback;
  return Color.fromRGBO(p[0]!.round(), p[1]!.round(), p[2]!.round(), p.length > 3 ? p[3]! : 1);
}

class AppTheme {
  AppTheme(Map<String, dynamic> spec, {required this.name, this.image}) {
    final colors = spec['colors'] as Map? ?? {};
    final cell = spec['cell'] as Map? ?? {};
    background = spec['background'] as Map? ?? {};
    light = spec['mode'] == 'light';
    Color c(String k, Color d) => parseColor(colors[k], d);
    bg = c('bg', Colors.black);
    panel = c('panel', const Color(0xff0d0d0d));
    panelAlt = c('panelAlt', panel);
    text = c('text', light ? Colors.black : Colors.white);
    subtext = c('subtext', text);
    faint = c('faint', subtext);
    accent = c('accent', const Color(0xff6ce39a));
    onAccent = c('onAccent', Colors.black);
    onBackground = c('onBackground', text);
    line = c('line', text.withValues(alpha: 0.12));
    danger = c('danger', light ? const Color(0xffdc2626) : const Color(0xfff87171));
    chip = text.withValues(alpha: light ? 0.06 : 0.08);
    blur = '${cell['blur'] ?? (light ? 'light' : 'dark')}';
    cellFill = parseColor(cell['fill'], panel);
    cellEmptyFill = parseColor(cell['emptyFill'], panelAlt);
    cellBorder = parseColor(cell['border'], line);
    cellEmptyBorder = parseColor(cell['emptyBorder'], line);
    cellBorderWidth = (cell['borderWidth'] as num?)?.toDouble() ?? 1.5;
    final radius = cell['radius'] as Map? ?? {};
    radiusFactor = (radius['factor'] as num?)?.toDouble() ?? 0.16;
    radiusMin = (radius['min'] as num?)?.toDouble() ?? 8;
    radiusMax = (radius['max'] as num?)?.toDouble() ?? 24;
    icon = parseColor(cell['icon'], text);
    label = parseColor(cell['label'], icon);
    pressed = parseColor(cell['pressed'], icon.withValues(alpha: 0.12));
    mono = cell['font'] == 'mono';
    uppercase = cell['uppercase'] != false;
    final w = int.tryParse('${cell['weight'] ?? 700}') ?? 700;
    weight = FontWeight.values[(w ~/ 100 - 1).clamp(0, 8)];
    final extra = cell['extra'] as Map? ?? {};
    borderRight = (extra['borderRightWidth'] as num?)?.toDouble() ?? cellBorderWidth;
    borderBottom = (extra['borderBottomWidth'] as num?)?.toDouble() ?? cellBorderWidth;
  }

  final String name;

  /// The backdrop image on disk, if the theme (or the computer, for this phone) has one.
  final File? image;
  late final Map background;
  late final bool light, mono, uppercase;
  late final Color bg, panel, panelAlt, text, subtext, faint, accent, onAccent, onBackground, line, danger, chip;
  late final Color cellFill, cellEmptyFill, cellBorder, cellEmptyBorder, icon, label, pressed;
  late final double cellBorderWidth, borderRight, borderBottom, radiusFactor, radiusMin, radiusMax;
  late final String blur;
  late final FontWeight weight;

  Color get accentSoft => accent.withValues(alpha: 0.45);
  double cellRadius(double size) => (size * radiusFactor).clamp(radiusMin, radiusMax);

  late final ThemeData material = ThemeData(
    brightness: light ? Brightness.light : Brightness.dark,
    scaffoldBackgroundColor: bg,
    colorScheme: ColorScheme.fromSeed(seedColor: accent, brightness: light ? Brightness.light : Brightness.dark)
        .copyWith(primary: accent, onPrimary: onAccent, surface: panel, onSurface: text),
  );
}

const _midnight = <String, dynamic>{
  'mode': 'dark',
  'colors': {
    'bg': '#000000', 'panel': '#0d0d0d', 'panelAlt': '#070707', 'text': '#f2f2f2', 'subtext': '#b4b4b8',
    'faint': '#7c7c82', 'accent': '#6ce39a', 'onAccent': '#04160b', 'line': 'rgba(255,255,255,0.16)',
  },
  'cell': {
    'fill': 'rgba(0,0,0,0.78)', 'emptyFill': 'rgba(0,0,0,0.4)', 'border': 'rgba(255,255,255,0.16)',
    'emptyBorder': 'rgba(255,255,255,0.07)', 'borderWidth': 1, 'icon': '#ebebeb',
  },
  'background': {
    'base': '#000000',
    'layers': [
      {'type': 'radial', 'cx': 0.5, 'cy': 0, 'r': 0.9, 'stops': [[0, '#6ce39a', 0.16], [1, '#000000', 0]]},
    ],
  },
};

const _daylight = <String, dynamic>{
  'mode': 'light',
  'colors': {
    'bg': '#f2f2f7', 'panel': '#ffffff', 'panelAlt': '#e6e6ec', 'text': '#1c1c1e', 'subtext': '#515154',
    'faint': '#8a8a8e', 'accent': '#007aff', 'onAccent': '#ffffff',
  },
  'cell': {
    'fill': 'rgba(250,250,252,0.8)', 'emptyFill': 'rgba(255,255,255,0.35)', 'border': 'rgba(0,0,0,0.12)',
    'emptyBorder': 'rgba(0,0,0,0.06)', 'borderWidth': 1, 'icon': '#1c1c1e',
  },
  'background': {
    'base': '#eef1f6',
    'layers': [
      {'type': 'linear', 'angle': 160, 'stops': [[0, '#fafbfd'], [1, '#dfe5f0']]},
      {'type': 'radial', 'cx': 0.85, 'cy': 0.1, 'r': 0.8, 'stops': [[0, '#8fc2ff', 0.35], [1, '#8fc2ff', 0]]},
    ],
  },
};

/// `base` with `patch` merged in (maps deeply; null removes a key).
Map<String, dynamic> _merge(Map base, Map patch) {
  final out = Map<String, dynamic>.from(base);
  patch.forEach((k, v) {
    if (v == null) {
      out.remove(k);
    } else {
      out['$k'] = v is Map && out[k] is Map ? _merge(out[k] as Map, v) : v;
    }
  });
  return out;
}

final _hash = RegExp(r'^[0-9a-f]{64}$');

/// The theme on screen, and the images the computers sent (kept on disk by their SHA-256, so
/// the next hello can say which are here).
class ThemeStore extends ChangeNotifier {
  ThemeStore(this._prefs, this._dir) : _ref = _prefs.lastTheme;
  final Prefs _prefs;
  final Directory _dir;
  Map<String, dynamic>? _ref;

  static Future<ThemeStore> load(Prefs prefs) async {
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/themes');
    await dir.create(recursive: true);
    return ThemeStore(prefs, dir);
  }

  File _file(String hash) => File('${_dir.path}/$hash');

  List<String> get have => [
    for (final f in _dir.listSync())
      if (_hash.hasMatch(f.uri.pathSegments.last)) f.uri.pathSegments.last,
  ];

  void takeAsset(String name, Uint8List bytes) {
    if (!_hash.hasMatch(name) || bytes.length > 4 * 1024 * 1024) return;
    if (!_file(name).existsSync()) _file(name).writeAsBytesSync(bytes);
  }

  /// A computer's `theme` event: keep its spec when it came with one.
  void takeSpec(Map<String, dynamic> payload) {
    final id = payload['id'];
    final spec = payload['spec'];
    if (id is String && spec is Map && spec['format'] == 1) _prefs.saveThemeSpec(id, spec);
  }

  /// Show the theme a computer's `theme` event named.
  void show(Map<String, dynamic> payload) {
    final ref = {for (final k in ['id', 'preset', 'background']) k: payload[k]};
    _ref = ref;
    _prefs.saveLastTheme(ref);
    notifyListeners();
  }

  File? _image(Object? hash) {
    if (hash is! String || !_hash.hasMatch(hash)) return null;
    final f = _file(hash);
    return f.existsSync() ? f : null;
  }

  AppTheme current(Brightness phone) {
    final id = _ref?['id'] as String?;
    final custom = _image(_ref?['background']);
    final spec = id == null ? null : _prefs.themeSpec(id);
    if (spec != null) {
      try {
        final preset = (spec['presets'] as Map?)?[_ref?['preset']];
        final chosen = preset is Map ? _merge(spec, preset) : spec;
        final own = (preset is Map ? preset['background'] : null) as Map?;
        final shown = (own?['image'] != null ? own : spec['background']) as Map?;
        return AppTheme(
          chosen,
          name: '${spec['name'] ?? id}',
          image: custom ?? _image('${shown?['imageSha256']}'.toLowerCase()),
        );
      } catch (e) {
        debugPrint('theme $id: unusable: $e');
      }
    }
    final light = id == 'nervedeck-light' || (id != 'nervedeck-dark' && phone == Brightness.light);
    return AppTheme(light ? _daylight : _midnight, name: light ? 'Daylight' : 'Midnight', image: custom);
  }
}
