import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nervedeck_remote/app/client.dart';
import 'package:nervedeck_remote/app/demo.dart';
import 'package:nervedeck_remote/app/devices.dart';
import 'package:nervedeck_remote/app/prefs.dart';
import 'package:nervedeck_remote/app/themes.dart';
import 'package:nervedeck_remote/ui/common.dart';
import 'package:nervedeck_remote/ui/settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final a = 'a' * 64, b = 'b' * 64;

Future<Prefs> prefsWith(Map<String, Object> saved) async {
  SharedPreferences.setMockInitialValues(saved);
  return Prefs.test(await SharedPreferences.getInstance());
}

Directory tempDir() {
  final dir = Directory.systemTemp.createTempSync('nervedeck-look');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// A computer that only notes what the phone tells it.
class Recorder extends DeckClient {
  final calls = <(String, Json)>[];

  @override
  Future<Json> call(String cmd, Json params) async {
    calls.add((cmd, params));
    return {'rev': 1, 'tiles': <Json>[], 'profiles': <Json>[]};
  }

  void approve() {
    setPhase(Phase.approved);
    reopenDeck();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  void phoneIs(Brightness b) => binding.platformDispatcher.platformBrightnessTestValue = b;
  tearDown(binding.platformDispatcher.clearPlatformBrightnessTestValue);

  test('the setting wins over the phone, System follows it', () async {
    phoneIs(Brightness.dark);
    final prefs = await prefsWith({});
    final look = await Look.open(prefs, tempDir());
    addTearDown(look.dispose);
    var told = 0;
    look.addListener(() => told++);
    expect((prefs.appearance, look.mode), (Appearance.system, 'dark'));

    phoneIs(Brightness.light);
    expect((look.mode, look.theme, told), ('light', AppTheme.bright, 1));

    prefs.appearance = Appearance.dark;
    expect((look.mode, look.theme, told), ('dark', AppTheme.dark, 2));
    phoneIs(Brightness.dark);
    phoneIs(Brightness.light);
    prefs.haptics = false;
    expect(told, 2, reason: 'nothing on screen changed');
  });

  test('what whole themes left behind goes once, settings and computers stay', () async {
    final dir = tempDir();
    File('${dir.path}/themes/$a')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1]);
    final prefs = await prefsWith({
      'theme_specs': jsonEncode({'x': {'format': 1}}),
      'last_theme': jsonEncode({'id': 'x', 'background': a}),
      'cols': 5,
      'pcs': jsonEncode({'id:pc': {'id': 'pc', 'name': 'PC', 'urls': ['ws://10.0.0.1:7878/ws']}}),
    });
    final look = await Look.open(prefs, dir);
    addTearDown(look.dispose);
    final left = (await SharedPreferences.getInstance()).getKeys();
    expect(left, {'cols', 'pcs'});
    expect(Directory('${dir.path}/themes').existsSync(), isFalse);
    expect(look.have, isEmpty, reason: 'so the computer sends its picture again');
    expect((prefs.cols, prefs.knownPcs.single.name), (5, 'PC'));
  });

  test('each computer has its own picture, kept while one uses it', () async {
    final dir = tempDir();
    final prefs = await prefsWith({});
    var look = await Look.open(prefs, dir);
    look.takePicture(a, Uint8List.fromList([1]));
    look.takePicture(b, Uint8List.fromList([2]));
    look.takePicture('../escape', Uint8List.fromList([3]));
    look.choosePicture('id:one', a);
    look.choosePicture('id:two', '../escape');
    expect(look.picture('id:one')!.readAsBytesSync(), [1]);
    expect(look.picture('id:two'), isNull);
    expect(look.picture(demoPc.key), isNull);
    expect(look.have.toSet(), {a, b});
    look.dispose();

    look = await Look.open(prefs, dir);
    expect(look.have, [a], reason: 'no computer uses the other one');
    look.choosePicture('id:one', null);
    expect(look.picture('id:one'), isNull);
    look.dispose();
  });

  test('forgetting a computer forgets its picture', () async {
    final prefs = await prefsWith({});
    prefs.savePicture('id:one', a);
    prefs.forgetPc('id:one');
    expect(prefs.pictures, isEmpty);
  });

  test('a computer is told the mode with the deck, then only when it changes', () async {
    final pc = Recorder()..setAppearance('light');
    addTearDown(pc.dispose);
    pc.openDeck(4, 2);
    pc.setAppearance('dark');
    pc.setAppearance('light');
    expect(pc.calls, isEmpty, reason: 'not connected yet');

    pc.approve();
    expect(pc.calls.single.$1, 'deck_view_open');
    expect(pc.calls.single.$2, {'cols': 4, 'rows': 2, 'appearance': 'light'});

    pc.setAppearance('light');
    pc.setAppearance('dark');
    expect(pc.calls.skip(1), hasLength(1));
    expect(pc.calls.last.$1, 'deck_view_intent');
    expect(pc.calls.last.$2, {'intent': 'set_appearance', 'appearance': 'dark'});

    pc.setPhase(Phase.closed);
    pc.setAppearance('light');
    expect(pc.calls, hasLength(2));
    pc.approve();
    expect(pc.calls.last.$2['appearance'], 'light', reason: 'said when it is back');
  });

  testWidgets('choosing Light in Settings redraws the deck of a connected computer', (tester) async {
    phoneIs(Brightness.dark);
    final dir = tempDir();
    late Prefs prefs;
    late Look look;
    await tester.runAsync(() async {
      prefs = await prefsWith({});
      look = await Look.open(prefs, dir);
    });
    addTearDown(look.dispose);
    final devices = Devices(prefs, look);
    addTearDown(devices.dispose);
    Iterable<String> inks() => [
      for (final t in devices.connections[demoPc.key]!.client.view!['tiles'] as List)
        if (t['icon'] != null) '${t['icon']['id']}'.split(':').last,
    ];
    await tester.runAsync(() async {
      devices.connect(demoPc);
      devices.connections[demoPc.key]!.client.openDeck(4, 4);
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    expect(inks().toSet(), {'#ebebeb'});

    await tester.pumpWidget(ListenableBuilder(
      listenable: look,
      builder: (_, _) => MaterialApp(
        theme: look.theme.material,
        home: ThemeScope(
          theme: look.theme,
          child: SettingsScreen(
            prefs: prefs,
            devices: devices,
            active: null,
            onClose: () {},
            onDisconnect: () {},
            onDisconnectAll: () {},
            onShowIntro: () {},
          ),
        ),
      ),
    ));
    expect(find.text('Theme'), findsNothing);
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await tester.pumpAndSettle();
    expect((prefs.appearance, look.mode), (Appearance.light, 'light'));
    expect(inks().toSet(), {'#1c1c1e'});

    await tester.runAsync(() async {
      devices.disconnectAll();
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
  });
}
