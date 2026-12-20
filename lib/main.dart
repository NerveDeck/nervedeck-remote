import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/devices.dart';
import 'app/prefs.dart';
import 'app/themes.dart';
import 'src/rust/frb_generated.dart';
import 'ui/root.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final prefs = await Prefs.load();
  final themes = await ThemeStore.load(prefs);
  final devices = Devices(prefs, themes);
  await devices.start();
  runApp(App(prefs: prefs, themes: themes, devices: devices));
}
