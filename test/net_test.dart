import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nervedeck_remote/app/net.dart';
import 'package:nervedeck_remote/app/prefs.dart';

/// A stand-in computer answering `/discover` on loopback as [id], after [delay].
Future<HttpServer> fakePc(String id, {Duration delay = Duration.zero}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    await Future<void>.delayed(delay);
    req.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'nervedeck': true, 'port': server.port, 'ws_path': '/ws', 'name': 'pc-$id', 'id': id, 'secure': 1}));
    await req.response.close();
  });
  return server;
}

String ws(HttpServer s) => 'ws://127.0.0.1:${s.port}/ws';

void main() {
  test('a pairing QR keeps every address, the first one first', () {
    final pc = PcInfo.from({
      'ws': 'ws://192.168.1.5:7878/ws',
      'urls': ['ws://192.168.1.5:7878/ws', 'ws://100.90.1.2:7878/ws', 'not a url', 'http://x/'],
      'name': 'pc',
      'id': 'abc',
    })!;
    expect(pc.urls, ['ws://192.168.1.5:7878/ws', 'ws://100.90.1.2:7878/ws']);
  });

  test('an older QR with one address still works', () {
    expect(PcInfo.from({'http': 'http://192.168.1.5:7878', 'name': 'pc'})!.urls, ['ws://192.168.1.5:7878/ws']);
  });

  test("host-info's addresses come first, older ones stay as hints, at most six", () {
    final pc = PcInfo(id: 'abc', name: 'pc', urls: ['ws://10.0.0.9:7878/ws']);
    final next = pc.withUrls([for (var n = 1; n <= 6; n++) 'ws://10.0.0.$n:7878/ws']);
    expect(next.urls.length, PcInfo.maxUrls);
    expect(next.urls.first, 'ws://10.0.0.1:7878/ws');
  });

  test('a typed address: IP, name, port, scheme', () {
    expect(parseAddress(' 100.101.102.103 '), (host: '100.101.102.103', port: 7878));
    expect(parseAddress('my-pc:9000'), (host: 'my-pc', port: 9000));
    expect(parseAddress('http://my-pc.tailnet.ts.net'), (host: 'my-pc.tailnet.ts.net', port: 7878));
    expect(parseAddress(''), isNull);
  });

  test('connecting skips an address that does not answer', () async {
    final pc = await fakePc('abc');
    addTearDown(() => pc.close(force: true));
    // Port 1 on loopback refuses at once, like a home address seen from mobile data.
    expect(await firstReachable(['ws://127.0.0.1:1/ws', ws(pc)], id: 'abc'), ws(pc));
  });

  test('another computer at a saved address does not count', () async {
    final other = await fakePc('someone-else');
    addTearDown(() => other.close(force: true));
    expect(await firstReachable([ws(other)], id: 'abc'), isNull);
  });

  test('the first address wins when it answers soon after a later one', () async {
    final lan = await fakePc('abc', delay: const Duration(milliseconds: 150));
    final vpn = await fakePc('abc');
    addTearDown(() => lan.close(force: true));
    addTearDown(() => vpn.close(force: true));
    expect(await firstReachable([ws(lan), ws(vpn)], id: 'abc'), ws(lan));
  });

  test('a slow first address does not hold up a later one for long', () async {
    final lan = await fakePc('abc', delay: const Duration(seconds: 2));
    final vpn = await fakePc('abc');
    addTearDown(() => lan.close(force: true));
    addTearDown(() => vpn.close(force: true));
    final clock = Stopwatch()..start();
    expect(await firstReachable([ws(lan), ws(vpn)], id: 'abc'), ws(vpn));
    expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('a typed address finds the computer there', () async {
    final pc = await fakePc('abc');
    addTearDown(() => pc.close(force: true));
    final found = await probeAddress('127.0.0.1:${pc.port}');
    expect(found?.id, 'abc');
    expect(found?.url, ws(pc));
  });
}
