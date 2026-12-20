/// The app's flow: introduction (first run) → computers → a computer's deck, full screen.
/// Several computers can be connected at once; known ones reconnect at launch and the locked
/// one (else the last viewed) opens by itself. Also here: keeping the screen and the Wi-Fi
/// radio awake, the idle dim, burn-in protection, orientation and Back.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../app/client.dart';
import '../app/demo.dart';
import '../app/devices.dart';
import '../app/platform.dart';
import '../app/prefs.dart';
import '../app/themes.dart';
import 'back.dart';
import 'common.dart';
import 'deck.dart';
import 'discovery.dart';
import 'icons.dart';
import 'loader.dart';
import 'menu.dart';
import 'onboarding.dart';
import 'settings.dart';
import 'sweep.dart';
import 'unavailable.dart';

/// After launch the preferred computer may still take over from the one that opened first,
/// only within this long.
const _preferenceWindow = Duration(seconds: 10);
const _unavailableGrace = Duration(milliseconds: 1500);
const _interruptedSleep = Duration(minutes: 2);
const _radioBatteryFloor = 30;

class App extends StatefulWidget {
  const App({super.key, required this.prefs, required this.themes, required this.devices});
  final Prefs prefs;
  final ThemeStore themes;
  final Devices devices;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WidgetsBindingObserver {
  Prefs get prefs => widget.prefs;
  Devices get devices => widget.devices;

  /// The computer whose deck is (or was last) on screen, and whether it is shown.
  String? _active;
  bool _onDeck = false;

  /// A tapped computer that opens as soon as it is ready.
  String? _pending;

  /// A tapped known computer that is not answering.
  String? _unreachable;
  bool _settings = false;
  bool _menu = false;
  bool _locked = false;
  bool _pairOnOpen = false;

  bool _autoOpen = true;
  String? _preferred;
  bool _preferredLocked = false;
  DateTime? _openedAt;

  bool _interrupted = false;
  bool _showUnavailable = false;
  bool _longGone = false;
  Timer? _graceTimer, _goneTimer;

  bool _dimmed = false;
  Timer? _dimTimer;
  Duration? _dimAfter;
  DateTime _lastTouch = DateTime.now();

  bool _foreground = true;
  bool _awake = false;
  bool _immersive = false;
  bool _radio = false;
  Orientations? _orientation;
  Timer? _radioTimer;
  (bool, int)? _radioInputs;

  AppTheme? _theme;
  Brightness? _themeBrightness;
  Object? _shownTheme;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    devices.addListener(_changed);
    prefs.addListener(_changed);
    widget.themes.addListener(_themeChanged);
    // Someone who already paired never sees the introduction.
    if (prefs.onboarded == null && devices.known.isNotEmpty) prefs.onboarded = true;
    final locked = devices.known.where((p) => prefs.isLocked(p.key)).firstOrNull;
    _preferred = locked?.key ?? (devices.known.any((p) => p.key == prefs.lastPc) ? prefs.lastPc : null);
    _preferredLocked = locked != null;
    _radioTimer = Timer.periodic(const Duration(seconds: 30), (_) => _updateRadio());
    _changed();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    devices.removeListener(_changed);
    prefs.removeListener(_changed);
    widget.themes.removeListener(_themeChanged);
    for (final t in [_graceTimer, _goneTimer, _dimTimer, _radioTimer]) {
      t?.cancel();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _updateRadio();
    if (_foreground) _poke();
  }

  @override
  void didChangePlatformBrightness() => _themeChanged();

  void _themeChanged() => setState(() => _theme = null);

  Conn? get _conn => _active == null ? null : devices.connections[_active];

  bool _ready(String? key) => devices.connections[key]?.ready ?? false;

  bool get _showDeck => _onDeck && (_conn?.client.wasApproved ?? false) && !_settings;
  bool get _keepAwake => _onDeck && prefs.screenMode != ScreenMode.system && !_longGone;

  /// What follows from a change of connections or settings.
  void _changed() {
    final connections = devices.connections;

    if (_pending != null) {
      if (!connections.containsKey(_pending)) {
        _pending = null;
      } else if (_ready(_pending)) {
        final key = _pending!;
        _pending = null;
        _open(key);
      } else if (_unreachable == null) {
        // A tapped known computer whose connect fails.
        final c = connections[_pending]!.client;
        if (c.phase != Phase.approved && c.failures >= 1 && devices.known.any((p) => p.key == _pending)) {
          _unreachable = _pending;
        }
      }
    } else if (_autoOpen) {
      final preferred = connections.containsKey(_preferred) ? _preferred : null;
      if (preferred != null && _ready(preferred)) {
        _autoOpen = false;
        if (_active != preferred) _open(preferred);
      } else if (_active != null) {
        if (_openedAt != null && DateTime.now().difference(_openedAt!) > _preferenceWindow) _autoOpen = false;
      } else if (!(preferred != null && _preferredLocked)) {
        final first = connections.keys.where(_ready).firstOrNull;
        if (first != null) {
          _openedAt = DateTime.now();
          if (preferred == null) _autoOpen = false;
          _open(first);
        }
      }
    }

    if (_active != null && !connections.containsKey(_active)) {
      _active = null;
      _locked = false;
      _onDeck = false;
      _menu = false;
    }

    final theme = _conn?.client.theme;
    if (theme != null && !identical(theme, _shownTheme)) {
      _shownTheme = theme;
      widget.themes.show(theme);
    }

    _watchConnection();
    setState(() {});
  }

  /// The computer on screen gone for a moment: say so. Gone for a while: stop keeping the
  /// phone awake for it.
  void _watchConnection() {
    final client = _conn?.client;
    final quiet = const {Phase.approved, Phase.suspended, Phase.resuming};
    final interrupted = _onDeck && client != null && client.wasApproved && !quiet.contains(client.phase);
    // A retry passes through `resuming` or `connecting`; only approval ends the interruption.
    if (interrupted == _interrupted) return;
    _interrupted = interrupted;
    _graceTimer?.cancel();
    _goneTimer?.cancel();
    _showUnavailable = false;
    _longGone = false;
    if (!interrupted) return;
    _graceTimer = Timer(_unavailableGrace, () => setState(() => _showUnavailable = true));
    _goneTimer = Timer(_interruptedSleep, () => setState(() => _longGone = true));
  }

  void _open(String key, {bool keepMenu = false}) {
    if (_active != key) _locked = false;
    _unreachable = null;
    _active = key;
    _onDeck = true;
    if (!keepMenu) _menu = false;
    if (key != demoPc.key) prefs.lastPc = key;
    _poke();
  }

  void _tap(PcInfo pc) {
    _autoOpen = false;
    final conn = devices.connections[pc.key];
    if (conn?.ready ?? false) return setState(() => _open(pc.key));
    if (conn?.client.phase == Phase.denied) {
      _retry(pc.key);
      return;
    }
    final known = devices.known.any((p) => p.key == pc.key);
    if (known && conn != null && conn.client.phase != Phase.approved && conn.client.failures >= 1) {
      setState(() => _pending = _unreachable = pc.key);
      conn.client.reconnectNow();
      return;
    }
    // Tapping a first connect again cancels it.
    if (conn != null && !conn.client.wasApproved && !conn.auto && _pending == pc.key) {
      _pending = null;
      devices.disconnect(pc.key);
      return;
    }
    _pending = pc.key;
    devices.connect(pc);
    _changed();
  }

  /// Pair again after a denial. A changed computer key is the user's call, never silent.
  Future<void> _retry(String key) async {
    final conn = devices.connections[key];
    if (conn == null) return;
    if (conn.client.denyReason == 'pc-key-changed') {
      final ok = await confirm(
        _navigator.currentContext!,
        '${conn.info.name} has a new identity',
        'Its key is not the one this phone paired with. That happens when NerveDeck was reinstalled or reset on it, '
            'but it is also what a computer posing as it would look like. Pair again only if you just reset or '
            'reinstalled NerveDeck there; the computer will show a code to compare.',
        'Pair again',
      );
      if (ok != true) return;
    }
    _pending = key;
    conn.client.retry();
  }

  void _scanned(PcInfo pc) {
    _autoOpen = false;
    // Start over, so the key from the code is the one used.
    if (!_ready(pc.key)) devices.disconnect(pc.key);
    devices.noteAddress(pc);
    _pending = pc.key;
    devices.connect(pc);
    _changed();
  }

  void _demo() {
    _autoOpen = false;
    if (_ready(demoPc.key)) return setState(() => _open(demoPc.key));
    _pending = demoPc.key;
    devices.connect(demoPc);
    _changed();
  }

  void _toComputers() => setState(() {
    _autoOpen = false;
    _onDeck = false;
    _menu = false;
    _settings = false;
    _watchConnection();
  });

  void _finishIntro({required bool pair}) {
    _pairOnOpen = pair;
    prefs.onboarded = true;
  }

  // ── Screen, radio, orientation ──
  void _poke() {
    _lastTouch = DateTime.now();
    if (_dimmed) {
      setState(() => _dimmed = false);
      ScreenBrightness.instance.resetApplicationScreenBrightness().ignore();
    }
    _armDim();
  }

  void _armDim() {
    _dimTimer?.cancel();
    final after = _dimAfter;
    if (after == null) return;
    _dimTimer = Timer(after, () {
      setState(() => _dimmed = true);
      ScreenBrightness.instance.setApplicationScreenBrightness(0.03).ignore();
    });
  }

  Future<void> _updateRadio() async {
    var want = false;
    if (_foreground && prefs.radioAwake && devices.connections.values.any((c) => !c.info.demo)) {
      final (plugged, level) = await power();
      want = plugged || level > _radioBatteryFloor;
    }
    if (want == _radio) return;
    _radio = want;
    await setRadioAwake(want);
  }

  /// Bring the system in line with what is on screen.
  void _apply() {
    if (_keepAwake != _awake) {
      _awake = _keepAwake;
      WakelockPlus.toggle(enable: _awake).ignore();
    }
    if (_showDeck != _immersive) {
      _immersive = _showDeck;
      SystemChrome.setEnabledSystemUIMode(_immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    }
    if (prefs.orientation != _orientation) {
      _orientation = prefs.orientation;
      SystemChrome.setPreferredOrientations(switch (prefs.orientation) {
        Orientations.auto => const [],
        Orientations.portrait => const [DeviceOrientation.portraitUp],
        Orientations.landscape => const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      });
    }
    final minutes = _showDeck && _keepAwake ? prefs.screenMode.dimMinutes : null;
    final dimAfter = minutes == null ? null : Duration(minutes: minutes);
    if (dimAfter != _dimAfter) {
      _dimAfter = dimAfter;
      if (dimAfter == null) {
        _dimTimer?.cancel();
        if (_dimmed) _poke();
      } else {
        _armDim();
      }
    }
    final radioInputs = (prefs.radioAwake, devices.connections.length);
    if (radioInputs != _radioInputs) {
      _radioInputs = radioInputs;
      _updateRadio();
    }
  }

  final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final brightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (_theme == null || brightness != _themeBrightness) {
      _themeBrightness = brightness;
      _theme = widget.themes.current(brightness);
    }
    final theme = _theme!;
    WidgetsBinding.instance.addPostFrameCallback((_) => _apply());
    final overlay = theme.light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigator,
      theme: theme.material,
      builder: (context, child) => ThemeScope(
        theme: theme,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay.copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.transparent),
          child: child!,
        ),
      ),
      home: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !handleBack()) moveToBack();
        },
        child: Builder(builder: _home),
      ),
    );
  }

  Widget _home(BuildContext context) {
    final t = ThemeScope.of(context);
    devices.screen = MediaQuery.sizeOf(context);
    final conn = _conn;
    final showDeck = _showDeck;
    final unreachable = _unreachable == null
        ? null
        : devices.connections[_unreachable]?.info ?? devices.known.where((p) => p.key == _unreachable).firstOrNull;
    final switchLocked = _locked && !_interrupted;
    final otherReady = devices.connections.keys.any((k) => k != _active && _ready(k));

    final Widget main;
    if (showDeck) {
      main = DeckScreen(
        key: const ValueKey('deck'),
        client: conn!.client,
        prefs: prefs,
        deviceKey: _active!,
        serverName: conn.info.name,
        onLeave: _toComputers,
        onOpenMenu: () => setState(() => _menu = true),
        onProfile: _poke,
        onLock: (v) => setState(() => _locked = v),
      );
    } else if (unreachable != null && !_settings) {
      main = UnavailableScreen(
        key: ValueKey(_unreachable),
        name: unreachable.name,
        powerInfo: prefs.powerInfo(_unreachable!),
        client: devices.connections[_unreachable]?.client,
        haptics: prefs.haptics,
        onBack: () => setState(() => _unreachable = _pending = null),
      );
    } else if (prefs.onboarded != true) {
      main = OnboardingScreen(
        onPair: () => _finishIntro(pair: true),
        onDemo: () {
          _finishIntro(pair: false);
          _demo();
        },
        onSkip: () => _finishIntro(pair: false),
      );
    } else {
      final qr = _pairOnOpen;
      _pairOnOpen = false;
      main = DiscoveryScreen(
        key: const ValueKey('computers'),
        devices: devices,
        startWithQr: qr,
        onTap: _tap,
        onScanned: _scanned,
        onDemo: _demo,
        onRetry: _retry,
      );
    }

    return BackHandler(
      priority: BackPriority.app,
      onBack: () {
        if (!_onDeck) return false;
        _toComputers();
        return true;
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _poke(),
        child: Material(
          color: t.bg,
          child: Stack(fit: StackFit.expand, children: [
            main,
            if (_onDeck && !showDeck && !_settings) const Center(child: KnobLoader(size: 64)),
            if (showDeck && _showUnavailable)
              UnavailableScreen(
                key: const ValueKey('dropped'),
                name: conn!.info.name,
                powerInfo: prefs.powerInfo(_active!),
                client: conn.client,
                haptics: prefs.haptics,
                onBack: _toComputers,
                onSwitch: otherReady ? () => setState(() => _menu = true) : null,
              ),
            if (showDeck)
              DeviceMenu(
                key: const ValueKey('menu'),
                open: _menu,
                devices: devices,
                activeKey: _active,
                locked: switchLocked,
                onClose: () => setState(() => _menu = false),
                onSelect: (key) {
                  _autoOpen = false;
                  if (key == _active) return setState(() => _menu = false);
                  if (switchLocked || !_ready(key)) return;
                  _open(key, keepMenu: true);
                  _changed();
                },
                onAdd: _toComputers,
                onSettings: () => setState(() {
                  _menu = false;
                  _settings = true;
                }),
              ),
            if (!_settings && !showDeck && unreachable == null && prefs.onboarded == true)
              Positioned(
                right: 16,
                bottom: 16 + MediaQuery.paddingOf(context).bottom,
                child: Tap(
                  radius: 22,
                  color: t.panel,
                  border: t.line,
                  onTap: () => setState(() => _settings = true),
                  child: Semantics(
                    button: true,
                    label: 'Settings',
                    child: SizedBox.square(dimension: 44, child: Center(child: Ico('settings', color: t.text))),
                  ),
                ),
              ),
            if (_settings)
              SettingsScreen(
                key: const ValueKey('settings'),
                prefs: prefs,
                devices: devices,
                active: _onDeck ? conn : null,
                onClose: () => setState(() => _settings = false),
                onDisconnect: () {
                  _settings = false;
                  _onDeck && _active != null ? devices.disconnect(_active!) : devices.disconnectAll();
                },
                onDisconnectAll: () {
                  _settings = false;
                  _onDeck = false;
                  devices.disconnectAll();
                },
                onShowIntro: () {
                  _settings = false;
                  _onDeck = false;
                  _unreachable = null;
                  prefs.onboarded = false;
                },
              ),
            BurnInSweep(
              enabled: prefs.burnInSweep && showDeck && _keepAwake && !_dimmed && !_menu,
              lastTouch: () => _lastTouch,
            ),
            // The screen saver: over everything, and it takes the waking touch.
            IgnorePointer(
              ignoring: !_dimmed,
              child: AnimatedOpacity(
                opacity: _dimmed ? 1 : 0,
                duration: Duration(milliseconds: _dimmed ? 600 : 120),
                child: const ModalBarrier(color: Color(0xcc000000), dismissible: false, semanticsLabel: 'Wake the deck'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
