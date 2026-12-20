/// A known computer this phone cannot reach. The phone cannot tell "off" from "app closed" or
/// "other network", so it says what to check, keeps retrying, and offers Wake-on-LAN (the
/// computer's own feature: the phone only sends the magic packet).
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/client.dart';
import '../app/net.dart';
import 'back.dart';
import 'common.dart';
import 'icons.dart';
import 'loader.dart';

const _checks = ['It is turned on', 'It is on the same Wi-Fi network as this phone', 'NerveDeck is running on it'];

enum _Wake { idle, sending, waking, timeout }

class UnavailableScreen extends StatefulWidget {
  const UnavailableScreen({
    super.key,
    required this.name,
    required this.powerInfo,
    required this.client,
    required this.onBack,
    this.onSwitch,
    this.haptics = true,
  });
  final String name;
  final Map<String, dynamic>? powerInfo;
  final DeckClient? client;
  final VoidCallback onBack;
  final VoidCallback? onSwitch;
  final bool haptics;

  @override
  State<UnavailableScreen> createState() => _UnavailableState();
}

class _UnavailableState extends State<UnavailableScreen> {
  var _wake = _Wake.idle;
  String? _error;
  DateTime _since = DateTime.now();
  Timer? _poll;
  bool _help = false;

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _tick() {
    if (widget.haptics) HapticFeedback.selectionClick();
  }

  void _retry() {
    _tick();
    widget.client?.reconnectNow();
  }

  Future<void> _sendWake() async {
    _tick();
    _poll?.cancel();
    setState(() {
      _wake = _Wake.sending;
      _error = null;
    });
    try {
      await wake(widget.powerInfo);
    } catch (e) {
      if (mounted) {
        setState(() {
          _wake = _Wake.idle;
          _error = '$e';
        });
      }
      return;
    }
    if (!mounted) return;
    _since = DateTime.now();
    setState(() => _wake = _Wake.waking);
    widget.client?.reconnectNow();
    // A computer takes some 10-60 s to boot and log in: knock every 3 s for 2 minutes.
    var ticks = 0;
    _poll = Timer.periodic(const Duration(seconds: 1), (t) {
      if (DateTime.now().difference(_since) > const Duration(minutes: 2)) {
        t.cancel();
        setState(() => _wake = _Wake.timeout);
        return;
      }
      if (++ticks % 3 == 0) widget.client?.reconnectNow();
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    final name = widget.name;
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width > screen.height;
    final canSend = canWake(widget.powerInfo);
    final busy = _wake == _Wake.sending || _wake == _Wake.waking;
    final status = switch (_wake) {
      _Wake.sending => 'Sending the wake signal…',
      _Wake.waking => 'Wake signal sent · waiting for $name · ${DateTime.now().difference(_since).inSeconds} s',
      _Wake.timeout => "$name didn't answer the wake signal",
      _Wake.idle => _error ?? 'Trying to reconnect…',
    };

    final intro = Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 96,
        height: 96,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: t.panel, shape: BoxShape.circle, border: Border.all(color: t.line)),
        child: Ico('monitor-off', size: 52, color: t.text),
      ),
      const SizedBox(height: 16),
      Text('Device unavailable', style: textStyle(t.text, size: 24, weight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text("$name isn't answering. Make sure:", textAlign: TextAlign.center, style: textStyle(t.subtext)),
      const SizedBox(height: 14),
      Panel(children: [
        for (final line in _checks)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(children: [
              Container(width: 6, height: 6, decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle)),
              const SizedBox(width: 12),
              Expanded(child: Text(line, style: textStyle(t.text))),
            ]),
          ),
      ]),
    ]);

    final what = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (_wake != _Wake.timeout && _error == null) ...[KnobLoader(size: 18, color: t.subtext), const SizedBox(width: 10)],
          Flexible(child: Text(status, maxLines: 2, textAlign: TextAlign.center, style: textStyle(t.subtext, size: 13))),
        ]),
      ),
      if (canSend)
        Panel(padding: const EdgeInsets.all(16), borderColor: busy ? t.accent : null, children: [
          Column(children: [
            Pill(busy ? 'Waking…' : 'Wake-on-LAN', busy ? null : _sendWake, icon: 'power'),
            const SizedBox(height: 10),
            Text('If $name supports Wake-on-LAN, you can start it with this button.', textAlign: TextAlign.center, style: textStyle(t.subtext, size: 13)),
            TextButton(
              onPressed: () => setState(() => _help = !_help),
              child: Text(_help ? 'Hide' : "Doesn't start?", style: textStyle(t.accent, size: 13, weight: FontWeight.w600)),
            ),
            if (_help)
              Text(
                'Wake-on-LAN is set up on the computer, not in NerveDeck: it usually needs a network cable (not Wi-Fi), '
                '"Wake on LAN" on in its BIOS / UEFI, and the network adapter allowed to wake it. Some computers wake only '
                'from sleep, not when shut down.',
                style: textStyle(t.subtext, size: 13),
              ),
          ]),
        ]),
      const SizedBox(height: 4),
      Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
        Pill('Try again', _retry, primary: !canSend),
        if (widget.onSwitch != null) Pill('Switch device', widget.onSwitch, primary: false),
        Pill('Back to devices', widget.onBack, primary: false),
      ]),
    ]);

    return BackHandler(
      onBack: () {
        widget.onBack();
        return true;
      },
      child: ColoredBox(
        color: t.bg,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? 860 : 440),
                child: wide
                    ? Row(children: [Expanded(child: intro), const SizedBox(width: 28), Expanded(child: what)])
                    : Column(children: [intro, const SizedBox(height: 8), what]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
