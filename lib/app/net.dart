/// Finding computers on any network this phone is on (mDNS, a /24 sweep on Wi-Fi, their saved
/// addresses, an address typed by hand), and waking one up (Wake-on-LAN). A computer is known by
/// its id, so one reached on the LAN and on a VPN (Tailscale, ZeroTier, Hamachi, …) is one computer.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bonsoir/bonsoir.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

import 'about.dart';
import 'prefs.dart';

bool onLocalNetwork(List<ConnectivityResult> r) =>
    r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet);

/// Any network at all (mobile data or a VPN such as Tailscale counts): worth reconnecting.
bool online(List<ConnectivityResult> r) => r.any((c) => c != ConnectivityResult.none);

/// This phone's IPv4 address on Wi-Fi or Ethernet.
Future<String?> _localAddress() async {
  if (!onLocalNetwork(await Connectivity().checkConnectivity())) return null;
  final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
  // Not a VPN's or the mobile network's.
  final lan = all.where((i) => RegExp(r'^(wlan|eth|swlan|ap)').hasMatch(i.name)).firstOrNull;
  return lan?.addresses.firstOrNull?.address;
}

/// The computer answering `/discover` at [host]:[port], or null. [wait] is longer for an address
/// that may go through a VPN relay (Tailscale's DERP) than for a LAN sweep.
Future<PcInfo?> _probe(
  HttpClient http,
  String host, {
  int port = defaultPort,
  Duration wait = const Duration(milliseconds: 700),
}) async {
  try {
    final req = await http.getUrl(Uri(scheme: 'http', host: host, port: port, path: '/discover')).timeout(wait);
    final res = await req.close().timeout(wait);
    if (res.statusCode != 200) return null;
    final body = jsonDecode(await res.transform(utf8.decoder).join().timeout(wait));
    if (body is! Map || body['nervedeck'] != true) return null;
    final at = body['port'] is int ? body['port'] as int : port;
    final path = body['ws_path'] is String ? body['ws_path'] as String : '/ws';
    final ws = Uri(scheme: 'ws', host: host, port: at, path: path).toString();
    return PcInfo.from({'ws': ws, 'name': body['name'], 'id': body['id']});
  } catch (_) {
    return null;
  }
}

const _farWait = Duration(seconds: 3);

/// What someone typed to add a computer by hand: an IP, a host name such as a Tailscale MagicDNS
/// name (`my-pc` or `my-pc.tailnet.ts.net`), with or without `:port` or a scheme. Null if unusable.
({String host, int port})? parseAddress(String text) {
  var t = text.trim();
  if (t.isEmpty) return null;
  if (!t.contains('://')) t = 'http://$t';
  final uri = Uri.tryParse(t);
  if (uri == null || uri.host.isEmpty) return null;
  final port = uri.hasPort ? uri.port : defaultPort;
  if (port <= 0 || port > 65535) return null;
  return (host: uri.host, port: port);
}

/// The computer at an address typed by hand (see [parseAddress]), or null when none answers.
Future<PcInfo?> probeAddress(String text) async {
  final a = parseAddress(text);
  if (a == null) return null;
  final http = HttpClient()..connectionTimeout = _farWait;
  try {
    return await _probe(http, a.host, port: a.port, wait: _farWait);
  } finally {
    http.close(force: true);
  }
}

/// Of a computer's saved addresses (LAN, Tailscale, …), the one to connect to: all are asked at
/// once, so an address that only works at home doesn't hold up the Tailscale one; an earlier
/// address (the LAN one) still wins if it answers within [grace] of a later one, so a phone at home
/// keeps the direct route. Only an answer as that computer counts ([id]; any NerveDeck when
/// null). Null when none answers.
Future<String?> firstReachable(
  List<String> urls, {
  String? id,
  Duration grace = const Duration(milliseconds: 400),
}) async {
  if (urls.isEmpty) return null;
  final http = HttpClient()..connectionTimeout = _farWait;
  final done = Completer<String?>();
  // null = still asking, true = answered as this computer, false = no.
  final answered = List<bool?>.filled(urls.length, null);
  Timer? wait;
  void settle({bool force = false}) {
    if (done.isCompleted) return;
    for (var i = 0; i < urls.length; i++) {
      if (answered[i] == true) return done.complete(urls[i]);
      if (answered[i] == null) {
        if (force) continue;
        // A later address answered: give this earlier one a moment, then take the best so far.
        if (answered.skip(i + 1).contains(true)) wait ??= Timer(grace, () => settle(force: true));
        return;
      }
    }
    done.complete(null);
  }

  for (final (i, url) in urls.indexed) {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) {
      answered[i] = false;
      continue;
    }
    unawaited(_probe(http, u.host, port: u.hasPort ? u.port : defaultPort, wait: _farWait).then((pc) {
      answered[i] = pc != null && (id == null || pc.id == id);
      settle();
    }));
  }
  settle();
  try {
    return await done.future;
  } finally {
    wait?.cancel();
    http.close(force: true);
  }
}

/// Find computers three ways at once: the [known] computers at every saved address (on any
/// network, so a VPN one works on mobile data), an mDNS browse (any network that carries
/// multicast), and, on Wi-Fi, every address of this /24. Each answers `/discover` before it counts.
Future<void> scanNetwork({
  List<PcInfo> known = const [],
  required void Function(PcInfo) onFound,
  required bool Function() cancelled,
}) async {
  final far = HttpClient()..connectionTimeout = _farWait;
  final knownTargets = <(String, int)>{
    for (final pc in known)
      if (!pc.demo)
        for (final u in pc.urls.map(Uri.tryParse).whereType<Uri>())
          if (u.host.isNotEmpty) (u.host, u.hasPort ? u.port : defaultPort),
  };
  final knownProbes = Future.wait([
    for (final (host, port) in knownTargets)
      _probe(far, host, port: port, wait: _farWait).then((found) {
        if (found != null && !cancelled()) onFound(found);
      }),
  ]);
  try {
    await Future.wait([
      _scanLan(known: knownTargets, onFound: onFound, cancelled: cancelled),
      _scanMdns(onFound: onFound, cancelled: cancelled),
      knownProbes,
    ]);
  } finally {
    far.close(force: true);
  }
}

/// The computer's mDNS / DNS-SD service type (`mdns.rs` on the computer).
const mdnsType = '_nervedeck._tcp';

/// Browse mDNS for [window] and ask each computer it names at the addresses it gave. Works on any
/// network the phone's OS runs mDNS on (Wi-Fi, Ethernet, any subnet size); a VPN without multicast
/// (Tailscale) is covered by the saved addresses instead.
Future<void> _scanMdns({
  required void Function(PcInfo) onFound,
  required bool Function() cancelled,
  Duration window = const Duration(seconds: 4),
}) async {
  final discovery = BonsoirDiscovery(type: mdnsType);
  final http = HttpClient()..connectionTimeout = _farWait;
  final asked = <String>{};
  final probes = <Future<void>>[];
  StreamSubscription<dynamic>? sub;
  void ask(BonsoirService? service) {
    if (service == null) return;
    for (final address in service.hostAddresses) {
      // IPv6 link-local needs a zone the URL can't carry.
      if (address.toLowerCase().startsWith('fe80') || !asked.add('$address:${service.port}')) continue;
      probes.add(_probe(http, address, port: service.port, wait: _farWait).then((pc) {
        if (pc != null && !cancelled()) onFound(pc);
      }));
    }
  }

  try {
    await discovery.initialize();
    sub = discovery.eventStream?.listen((event) {
      switch (event) {
        case BonsoirDiscoveryServiceFoundEvent(:final service):
          final BonsoirService? found = service;
          if (found != null) unawaited(found.resolve(discovery.serviceResolver).catchError((_) {}));
        case BonsoirDiscoveryServiceResolvedEvent(:final service):
          ask(service);
        case BonsoirDiscoveryServiceUpdatedEvent(:final service):
          ask(service);
        default:
          break;
      }
    });
    await discovery.start();
    final end = DateTime.now().add(window);
    while (!cancelled() && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await Future.wait(probes);
  } catch (_) {
    // No mDNS on this device or network: the other ways still run.
  } finally {
    await sub?.cancel();
    try {
      await discovery.stop();
    } catch (_) {}
    http.close(force: true);
  }
}

Future<void> _scanLan({
  required Set<(String, int)> known,
  required void Function(PcInfo) onFound,
  required bool Function() cancelled,
}) async {
  final ip = await _localAddress();
  if (ip == null) return;
  final prefix = ip.substring(0, ip.lastIndexOf('.'));
  final targets = <String>[
    for (var n = 1; n < 255; n++)
      if ('$prefix.$n' != ip && !known.contains(('$prefix.$n', defaultPort))) '$prefix.$n',
  ];
  final http = HttpClient()..connectionTimeout = const Duration(milliseconds: 500);
  var next = 0;
  Future<void> worker() async {
    while (!cancelled() && next < targets.length) {
      final found = await _probe(http, targets[next++]);
      if (found != null && !cancelled()) onFound(found);
    }
  }

  try {
    await Future.wait([for (var i = 0; i < 24; i++) worker()]);
  } finally {
    http.close(force: true);
  }
}

/// 6 × 0xFF and the MAC 16 times; null for a malformed MAC.
Uint8List? _magic(String mac) {
  final b = [for (final p in mac.split(RegExp('[:-]'))) int.tryParse(p, radix: 16)];
  if (b.length != 6 || b.any((x) => x == null || x > 255)) return null;
  return Uint8List.fromList([...List.filled(6, 0xff), for (var i = 0; i < 16; i++) ...b.cast<int>()]);
}

/// What to send for a computer's `power-info`: every adapter that is not Wi-Fi (which cannot
/// wake it) unless nothing else is known, to its subnet broadcast and the global one.
(List<Uint8List>, List<String>) _targets(Map<String, dynamic>? info) {
  final all = [
    for (final a in info?['adapters'] as List? ?? const [])
      if (a is Map && a['mac'] is String) a,
  ];
  final wired = all.where((a) => a['wired'] != false).toList();
  final chosen = wired.isEmpty ? all : wired;
  return (
    [for (final mac in {for (final a in chosen) a['mac'] as String}) ?_magic(mac)],
    {for (final a in chosen) if (a['broadcast'] is String) a['broadcast'] as String, '255.255.255.255'}.toList(),
  );
}

bool canWake(Map<String, dynamic>? info) => _targets(info).$1.isNotEmpty;

/// Send the magic packets, three times over two seconds. Throws when none could go out.
Future<void> wake(Map<String, dynamic>? info) async {
  final (packets, hosts) = _targets(info);
  if (packets.isEmpty) throw 'This computer has not shared its network adapters yet.';
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  socket.broadcastEnabled = true;
  var sent = 0;
  try {
    for (var round = 0; round < 3; round++) {
      for (final p in packets) {
        for (final host in hosts) {
          for (final port in const [9, 7]) {
            try {
              if (socket.send(p, InternetAddress(host), port) > 0) sent++;
            } catch (_) {
              // Another address may still work.
            }
          }
        }
      }
      if (round < 2) await Future.delayed(const Duration(seconds: 1));
    }
  } finally {
    socket.close();
  }
  if (sent == 0) throw 'The wake signal could not be sent.';
}
