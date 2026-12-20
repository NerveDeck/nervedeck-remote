/// The computers as a grid of tiles; searching is a quiet line, not the hero. The last tile
/// pairs with the QR code, on its own page.
library;

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../app/about.dart';
import '../app/client.dart';
import '../app/demo.dart';
import '../app/devices.dart';
import '../app/net.dart';
import '../app/platform.dart';
import '../app/prefs.dart';
import 'back.dart';
import 'common.dart';
import 'icons.dart';
import 'loader.dart';

const _tileMin = 232.0, _tileGap = 12.0, _tileHeight = 168.0;

class DiscoveryScreen extends StatefulWidget {
  const DiscoveryScreen({
    super.key,
    required this.devices,
    required this.startWithQr,
    required this.onTap,
    required this.onScanned,
    required this.onDemo,
    required this.onRetry,
  });
  final Devices devices;
  final bool startWithQr;
  final ValueChanged<PcInfo> onTap, onScanned;
  final VoidCallback onDemo;
  final ValueChanged<String> onRetry;

  @override
  State<DiscoveryScreen> createState() => _DiscoveryState();
}

class _DiscoveryState extends State<DiscoveryScreen> with WidgetsBindingObserver {
  late bool _qr = widget.startWithQr;
  final _found = <PcInfo>[];
  bool _scanning = false;
  bool _probing = false;
  bool _scanned = false;
  int _run = 0;
  DateTime _last = DateTime.now();
  Timer? _settle;
  StreamSubscription<List<ConnectivityResult>>? _network;

  Devices get devices => widget.devices;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scan();
    // A (different) Wi-Fi: let it settle, then look again.
    var first = true;
    _network = Connectivity().onConnectivityChanged.listen((r) {
      if (!first && onLocalNetwork(r)) _rescanSoon();
      first = false;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The nearby list is only as fresh as its scan.
    if (state == AppLifecycleState.resumed && DateTime.now().difference(_last).inSeconds > 60) _rescanSoon();
  }

  void _rescanSoon() {
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 1500), _scan);
  }

  @override
  void dispose() {
    _run++;
    _settle?.cancel();
    _network?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _scan() async {
    if (!mounted) return;
    final run = ++_run;
    _last = DateTime.now();
    setState(() {
      _found.clear();
      _scanning = true;
    });
    try {
      await scanNetwork(
        known: devices.known,
        cancelled: () => run != _run,
        onFound: (pc) {
          if (run != _run || !mounted) return;
          // A known computer on a new address takes it at once (no second tile).
          if (pc.id != null) devices.noteAddress(pc);
          if (!_found.any((f) => f.url == pc.url)) setState(() => _found.add(pc));
        },
      );
    } catch (e) {
      debugPrint('scan: $e');
    }
    if (run == _run && mounted) setState(() => _scanning = false);
  }

  Future<void> _actions(PcInfo pc, bool connected) async {
    if (pc.demo) {
      if (await confirm(context, 'Demo device', 'Close the demo device?', 'Close demo') == true) devices.disconnect(pc.key);
      return;
    }
    final answer = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(pc.name),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(connected
                ? 'Disconnect for now, or forget it so it no longer connects automatically.'
                : 'Forget this computer so it no longer connects automatically?'),
          ),
          if (connected) SimpleDialogOption(onPressed: () => Navigator.pop(context, 'disconnect'), child: const Text('Disconnect')),
          SimpleDialogOption(onPressed: () => Navigator.pop(context, 'forget'), child: const Text('Forget')),
          SimpleDialogOption(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ],
      ),
    );
    if (answer == 'disconnect') devices.disconnect(pc.key);
    if (answer == 'forget') devices.forget(pc.key);
  }

  void _onCode(BarcodeCapture capture) {
    if (_scanned) return;
    for (final code in capture.barcodes) {
      try {
        final json = jsonDecode(code.rawValue ?? '');
        var pc = PcInfo.from(json);
        if (pc == null) continue;
        final saved = devices.known.where((p) => p.key == pc!.key).firstOrNull;
        if (saved != null) pc = saved.merged(pc);
        // The code carries the computer's key: pin it, so this pairing needs no number.
        final key = json['link_key'];
        if (key is String && key.isNotEmpty) devices.prefs.savePairing(pc.key, Pairing(key, false));
        _scanned = true;
        setState(() => _qr = false);
        widget.onScanned(pc);
        return;
      } catch (_) {
        // Not a pairing code.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    return BackHandler(
      onBack: () {
        if (!_qr) return false;
        setState(() => _qr = false);
        return true;
      },
      child: ColoredBox(color: t.bg, child: SafeArea(child: _qr ? _qrPage(context) : _home(context))),
    );
  }

  Widget _qrPage(BuildContext context) {
    final t = ThemeScope.of(context);
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width > screen.height;
    final side = wide
        ? (screen.height - 96).clamp(120.0, screen.width * 0.46)
        : (screen.width - 48).clamp(120.0, screen.height * 0.46);
    final copy = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        IconButton(
          tooltip: 'Back',
          onPressed: () => setState(() => _qr = false),
          icon: Ico('chevronLeft', size: 22, color: t.text),
        ),
        const SizedBox(width: 8),
        Text('Pair a computer', style: textStyle(t.text, size: 22, weight: FontWeight.w700)),
      ]),
      const SizedBox(height: 16),
      for (final (i, step) in const ['Open NerveDeck on your computer', 'Go to Devices', 'Point this camera at the code'].indexed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: t.chip, shape: BoxShape.circle),
              child: Text('${i + 1}', style: textStyle(t.text, size: 13, weight: FontWeight.w700)),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(step, style: textStyle(t.text))),
          ]),
        ),
    ]);
    final camera = Container(
      width: side,
      height: side,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: t.panel, borderRadius: BorderRadius.circular(24), border: Border.all(color: t.line)),
      child: MobileScanner(
        onDetect: _onCode,
        errorBuilder: (context, error) {
          final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Ico('scan', size: 28, color: t.subtext),
                const SizedBox(height: 12),
                Text(
                  denied ? 'Camera access is off for $appName' : 'The camera is not available.',
                  textAlign: TextAlign.center,
                  style: textStyle(t.subtext),
                ),
                const SizedBox(height: 12),
                if (denied) const Pill('Open Settings', openAppSettings),
              ]),
            ),
          );
        },
      ),
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: wide
            ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [Flexible(child: copy), const SizedBox(width: 32), camera])
            : Column(children: [copy, const SizedBox(height: 24), camera]),
      ),
    );
  }

  Widget _home(BuildContext context) {
    final t = ThemeScope.of(context);
    final connections = devices.connections;
    final mine = <PcInfo>[
      ...devices.known,
      for (final c in connections.values)
        if (!c.info.demo && !devices.known.any((p) => p.key == c.info.key)) c.info,
    ];
    final nearby = [
      for (final f in _found)
        if (!mine.any((m) => m.key == f.key || (m.id == null && m.url == f.url))) f,
    ];
    final all = [...mine, ...nearby];
    // The demo is for when there is no computer: it hides (and closes) once one is connected.
    final real = connections.values.any((c) => !c.info.demo && c.client.phase == Phase.approved);
    if (real && connections.containsKey(demoPc.key)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => devices.disconnect(demoPc.key));
    }
    final wide = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
    final pad = wide ? 24.0 : 16.0;

    return RefreshIndicator(
      onRefresh: () async => unawaited(_scan()),
      color: t.accent,
      backgroundColor: t.panel,
      child: LayoutBuilder(builder: (context, box) {
        final avail = box.maxWidth - pad * 2;
        final cols = ((avail + _tileGap) / (_tileMin + _tileGap)).floor().clamp(1, 12);
        final width = ((avail - _tileGap * (cols - 1)) / cols).floorToDouble();
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(pad, 16, pad, 80),
          children: [
            Row(children: [
              Expanded(child: Text('Computers', style: textStyle(t.text, size: 28, weight: FontWeight.w700))),
              TextButton(
                onPressed: _scanning ? null : _scan,
                child: Row(children: [
                  if (_scanning) ...[KnobLoader(size: 16, color: t.accent), const SizedBox(width: 8)],
                  Text(_scanning ? 'Searching' : 'Search again', style: textStyle(_scanning ? t.subtext : t.accent, size: 13)),
                ]),
              ),
            ]),
            const SizedBox(height: 16),
            Wrap(spacing: _tileGap, runSpacing: _tileGap, children: [
              for (final pc in all) _tile(context, pc, width, known: devices.known.any((p) => p.key == pc.key)),
              _addTile(context, width),
            ]),
            if (!_scanning && all.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Text(
                  'No computers answered. Check that this device and your computer are on the same Wi-Fi, '
                  'or add it by address (on a VPN such as Tailscale, use its address there).',
                  style: textStyle(t.subtext),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _probing ? null : _addByAddress,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (_probing) ...[KnobLoader(size: 16, color: t.accent), const SizedBox(width: 8)],
                    Text(
                      _probing ? 'Looking for it…' : 'Add by address',
                      style: textStyle(_probing ? t.subtext : t.accent, size: 13),
                    ),
                  ]),
                ),
              ),
            ),
            if (!real)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Tap(
                  onTap: widget.onDemo,
                  onLongPress: connections.containsKey(demoPc.key) ? () => _actions(demoPc, true) : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Flexible(
                        child: Text(
                          connections.containsKey(demoPc.key) ? 'Demo is open' : 'No computer yet? Try the demo',
                          style: textStyle(t.subtext),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Ico('chevronRight', size: 16, color: t.faint),
                    ]),
                  ),
                ),
              ),
          ],
        );
      }),
    );
  }

  /// A computer the search can't see, such as one on a VPN (Tailscale, ZeroTier, …) while this
  /// phone is on mobile data: by its IP or name. It pairs like a tile tapped in the list (the code to compare).
  Future<void> _addByAddress() async {
    final text = await showDialog<String>(context: context, builder: (_) => const _AddressDialog());
    if (text == null || !mounted) return;
    final address = parseAddress(text);
    if (address == null) return _notFound(text.trim(), invalid: true);
    setState(() => _probing = true);
    final pc = await probeAddress(text);
    if (!mounted) return;
    setState(() => _probing = false);
    if (pc == null) return _notFound(address.host);
    final saved = devices.known.where((p) => p.key == pc.key).firstOrNull;
    if (saved != null) devices.noteAddress(pc);
    if (saved == null && !_found.any((f) => f.key == pc.key)) setState(() => _found.add(pc));
    widget.onTap(saved?.merged(pc) ?? pc);
  }

  Future<void> _notFound(String address, {bool invalid = false}) {
    final t = ThemeScope.of(context);
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: t.panel,
        title: Text(invalid ? 'Not an address' : 'No answer from $address',
            style: textStyle(t.text, size: 18, weight: FontWeight.w600)),
        content: Text(
          invalid
              ? 'Type the computer’s IP address or name, such as 192.168.1.20, 100.101.102.103 or my-pc.'
              : 'Check that NerveDeck is running there with the phone remote on, and that this phone is on the '
                  'same Wi-Fi or connected to a VPN the computer is on (Tailscale, ZeroTier, Hamachi…).',
          style: textStyle(t.subtext),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );
  }

  Widget _tile(BuildContext context, PcInfo pc, double width, {required bool known}) {
    final t = ThemeScope.of(context);
    final conn = devices.connections[pc.key];
    final status = conn == null ? null : statusOf(conn.client);
    final unavailable = known && (conn?.client.failures ?? 0) >= 2 && conn?.client.phase != Phase.approved;
    final line = unavailable
        ? (canWake(devices.prefs.powerInfo(pc.key)) ? 'Unavailable · tap to wake' : 'Unavailable · tap for help')
        : status?.text ?? (known ? 'Not connected · tap to connect' : 'Nearby · tap to pair');
    final code = status?.code;
    return SizedBox(
      width: width,
      child: Tap(
        onTap: () => widget.onTap(pc),
        onLongPress: known || conn != null ? () => _actions(pc, conn != null) : null,
        color: t.panel,
        border: status?.ready == true ? t.accentSoft : t.line,
        radius: 20,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _tileHeight),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Ico('monitor', size: 32, color: status?.ready == true ? t.accent : t.subtext),
                const Spacer(),
                if (status?.busy == true && !unavailable) KnobLoader(size: 18, color: t.subtext),
                if (status?.retry == true) TextButton(onPressed: () => widget.onRetry(pc.key), child: const Text('Retry')),
              ]),
              const SizedBox(height: 20),
              Text(pc.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: textStyle(t.text, size: 17, weight: FontWeight.w600)),
              const SizedBox(height: 4),
              if (code != null) ...[
                Text(spacedCode(code), style: textStyle(t.accent, size: 26, weight: FontWeight.w700)),
                Text('Approve on your computer only if it shows this code', style: textStyle(t.subtext, size: 13)),
              ] else
                Text(line, style: textStyle(t.subtext, size: 13)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _addTile(BuildContext context, double width) {
    final t = ThemeScope.of(context);
    return SizedBox(
      width: width,
      height: _tileHeight,
      child: Tap(
        onTap: () => setState(() {
          _scanned = false;
          _qr = true;
        }),
        border: t.line,
        radius: 20,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Ico('scan', size: 28, color: t.accent),
          const SizedBox(height: 10),
          Text('Pair with QR code', style: textStyle(t.text, weight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// Asks for a computer's address; pops the text, or null.
class _AddressDialog extends StatefulWidget {
  const _AddressDialog();

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    void done() => Navigator.pop(context, _text.text);
    return AlertDialog(
      backgroundColor: t.panel,
      title: Text('Add by address', style: textStyle(t.text, size: 18, weight: FontWeight.w600)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          'The computer’s IP address or name, as NerveDeck shows them under Devices. On a VPN such as '
          'Tailscale, ZeroTier or Hamachi, use its address or name there.',
          style: textStyle(t.subtext),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.go,
          style: textStyle(t.text),
          decoration: const InputDecoration(hintText: '192.168.1.20, 100.101.102.103 or my-pc'),
          onSubmitted: (_) => done(),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: done, child: const Text('Connect')),
      ],
    );
  }
}
