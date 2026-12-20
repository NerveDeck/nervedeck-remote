import 'package:flutter/services.dart';

/// The few things Flutter has no API for (MainActivity.kt).
const _channel = MethodChannel('nervedeck/system');

/// Hold the Wi-Fi radio awake (no power-save delay on pushes), or let it sleep.
Future<void> setRadioAwake(bool on) => _channel.invokeMethod('setRadioAwake', on);

/// `(plugged in, battery percent)`.
Future<(bool, int)> power() async {
  final m = await _channel.invokeMapMethod<String, dynamic>('power');
  return (m?['plugged'] == true, (m?['level'] as int?) ?? 0);
}

/// `{name}`: the make and model, shown in the PC's approval prompt.
Future<String> deviceName() async => (await _channel.invokeMethod<String>('deviceName')) ?? 'Android';

/// Let Back leave the app (from the first screen).
Future<void> moveToBack() => _channel.invokeMethod('moveToBack');

/// This app's page in the system settings (to allow the camera again).
Future<void> openAppSettings() => _channel.invokeMethod('openAppSettings');
