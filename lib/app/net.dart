/// Finding computers on this Wi-Fi, and waking one up (Wake-on-LAN).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'about.dart';
import 'prefs.dart';

bool onLocalNetwork(List<ConnectivityResult> r) =>
    r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet);

/// This phone's IPv4 address on Wi-Fi or Ethernet.
Future<String?> _localAddress() async {
  if (!onLocalNetwork(await Connectivity().checkConnectivity())) return null;
  final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
  // Not a VPN's or the mobile network's.
  final lan = all.where((i) => RegExp(r'^(wlan|eth|swlan|ap)').hasMatch(i.name)).firstOrNull;
  return lan?.addresses.firstOrNull?.address;
}

Future<PcInfo?> _probe(HttpClient http, String host) async {
  try {
    final req = await http.getUrl(Uri.parse('http://$host:$defaultPort/discover'));
    final res = await req.close().timeout(const Duration(milliseconds: 700));
    if (res.statusCode != 200) return null;
    final body = jsonDecode(await res.transform(utf8.decoder).join());
    if (body is! Map || body['nervedeck'] != true) return null;
    final port = body['port'] is int ? body['port'] as int : defaultPort;
    final path = body['ws_path'] is String ? body['ws_path'] as String : '/ws';
    return PcInfo.from({'ws': 'ws://$host:$port$path', 'name': body['name'], 'id': body['id']});
  } catch (_) {
    return null;
  }
}

/// Knock on every address of this /24, the [known] computers' first.
Future<void> scanNetwork({
  List<PcInfo> known = const [],
  required void Function(PcInfo) onFound,
  required bool Function() cancelled,
}) async {
  final ip = await _localAddress();
  if (ip == null) return;
  final prefix = ip.substring(0, ip.lastIndexOf('.'));
  final targets = <String>{
    for (final pc in known)
      for (final u in pc.urls)
        if (Uri.parse(u).host.startsWith('$prefix.')) Uri.parse(u).host,
    for (var n = 1; n < 255; n++)
      if ('$prefix.$n' != ip) '$prefix.$n',
  }.toList();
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
