/// How the app looks: dark or light by this phone's own setting, and the picture a computer
/// chose for this phone, which its deck is drawn on.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'prefs.dart';

class AppTheme {
  AppTheme._({
    required this.light,
    required this.bg,
    required this.deck,
    required this.panel,
    required this.panelAlt,
    required this.text,
    required this.subtext,
    required this.faint,
    required this.accent,
    required this.onAccent,
    required this.line,
    required this.danger,
    required this.chip,
    required this.cellFill,
    required this.cellEmptyFill,
    required this.cellBorder,
    required this.cellEmptyBorder,
    required this.icon,
  });

  static final dark = AppTheme._(
    light: false,
    bg: const Color(0xff000000),
    deck: const Color(0xff000000),
    panel: const Color(0xff0d0d0d),
    panelAlt: const Color(0xff070707),
    text: const Color(0xfff2f2f2),
    subtext: const Color(0xffb4b4b8),
    faint: const Color(0xff7c7c82),
    accent: const Color(0xff6ce39a),
    onAccent: const Color(0xff04160b),
    line: const Color.fromRGBO(255, 255, 255, 0.16),
    danger: const Color(0xfff87171),
    chip: const Color.fromRGBO(242, 242, 242, 0.08),
    cellFill: const Color.fromRGBO(0, 0, 0, 0.78),
    cellEmptyFill: const Color.fromRGBO(0, 0, 0, 0.4),
    cellBorder: const Color.fromRGBO(255, 255, 255, 0.16),
    cellEmptyBorder: const Color.fromRGBO(255, 255, 255, 0.07),
    icon: const Color(0xffebebeb),
  );

  static final bright = AppTheme._(
    light: true,
    bg: const Color(0xfff2f2f7),
    deck: const Color(0xffeef1f6),
    panel: const Color(0xffffffff),
    panelAlt: const Color(0xffe6e6ec),
    text: const Color(0xff1c1c1e),
    subtext: const Color(0xff515154),
    faint: const Color(0xff8a8a8e),
    accent: const Color(0xff007aff),
    onAccent: const Color(0xffffffff),
    line: const Color.fromRGBO(28, 28, 30, 0.12),
    danger: const Color(0xffdc2626),
    chip: const Color.fromRGBO(28, 28, 30, 0.06),
    cellFill: const Color.fromRGBO(250, 250, 252, 0.8),
    cellEmptyFill: const Color.fromRGBO(255, 255, 255, 0.35),
    cellBorder: const Color.fromRGBO(0, 0, 0, 0.12),
    cellEmptyBorder: const Color.fromRGBO(0, 0, 0, 0.06),
    icon: const Color(0xff1c1c1e),
  );

  final bool light;

  /// Behind the app's screens, and behind the deck.
  final Color bg, deck;
  final Color panel, panelAlt, text, subtext, faint, accent, onAccent, line, danger, chip;
  final Color cellFill, cellEmptyFill, cellBorder, cellEmptyBorder;

  /// What the phone draws on a key itself: its title, badge and loader. The icon comes from the
  /// computer, in an ink that suits the mode this phone says it shows.
  final Color icon;

  Color get accentSoft => accent.withValues(alpha: 0.45);
  Color get pressed => icon.withValues(alpha: 0.12);
  double cellRadius(double size) => (size * 0.16).clamp(8, 24);

  late final ThemeData material = ThemeData(
    brightness: light ? Brightness.light : Brightness.dark,
    scaffoldBackgroundColor: bg,
    colorScheme: ColorScheme.fromSeed(seedColor: accent, brightness: light ? Brightness.light : Brightness.dark)
        .copyWith(primary: accent, onPrimary: onAccent, surface: panel, onSurface: text),
  );
}

final _hash = RegExp(r'^[0-9a-f]{64}$');

/// Which mode is on screen, and the pictures the computers sent (kept on disk by their SHA-256,
/// so the next hello can say which are here).
class Look extends ChangeNotifier with WidgetsBindingObserver {
  Look(this._prefs, this._dir) : _light = _lightNow(_prefs) {
    WidgetsBinding.instance.addObserver(this);
    _prefs.addListener(_update);
  }
  final Prefs _prefs;
  final Directory _dir;
  bool _light;

  static Future<Look> load(Prefs prefs) async => open(prefs, await getApplicationSupportDirectory());

  /// The look kept under [support]. Pictures no computer uses any more go, and what the app kept
  /// while the computer sent whole themes; a computer sends its picture again when it is not here.
  static Future<Look> open(Prefs prefs, Directory support) async {
    prefs.dropThemes();
    final old = Directory('${support.path}/themes');
    if (old.existsSync()) old.deleteSync(recursive: true);
    final dir = Directory('${support.path}/pictures')..createSync(recursive: true);
    final used = prefs.pictures;
    for (final f in dir.listSync()) {
      if (!used.contains(f.uri.pathSegments.last)) f.deleteSync(recursive: true);
    }
    return Look(prefs, dir);
  }

  static bool _lightNow(Prefs prefs) => switch (prefs.appearance) {
    Appearance.dark => false,
    Appearance.light => true,
    Appearance.system => WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.light,
  };

  AppTheme get theme => _light ? AppTheme.bright : AppTheme.dark;

  /// The mode on screen, as a computer is told it.
  String get mode => _light ? 'light' : 'dark';

  void _update() {
    final light = _lightNow(_prefs);
    if (light == _light) return;
    _light = light;
    notifyListeners();
  }

  @override
  void didChangePlatformBrightness() => _update();

  File _file(String hash) => File('${_dir.path}/$hash');

  List<String> get have => [
    for (final f in _dir.listSync())
      if (_hash.hasMatch(f.uri.pathSegments.last)) f.uri.pathSegments.last,
  ];

  void takePicture(String name, Uint8List bytes) {
    if (!_hash.hasMatch(name) || bytes.length > 4 * 1024 * 1024) return;
    if (!_file(name).existsSync()) _file(name).writeAsBytesSync(bytes);
  }

  /// The computer `key` chose this picture for this phone, or none.
  void choosePicture(String key, Object? hash) =>
      _prefs.savePicture(key, hash is String && _hash.hasMatch(hash) ? hash : null);

  File? picture(String key) {
    final hash = _prefs.picture(key);
    if (hash == null) return null;
    final f = _file(hash);
    return f.existsSync() ? f : null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _prefs.removeListener(_update);
    super.dispose();
  }
}
