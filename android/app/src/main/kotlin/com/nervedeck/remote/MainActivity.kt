package com.nervedeck.remote

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var wifiLock: WifiManager.WifiLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nervedeck/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "setRadioAwake" -> {
                    setRadioAwake(call.arguments == true)
                    result.success(null)
                }
                "power" -> {
                    val battery = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                    val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, 0) ?: 0
                    val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
                    val plugged = (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
                    result.success(mapOf("plugged" to plugged, "level" to level * 100 / maxOf(scale, 1)))
                }
                "deviceName" -> {
                    val model = Build.MODEL ?: ""
                    val maker = Build.MANUFACTURER ?: ""
                    val name = if (model.startsWith(maker, ignoreCase = true)) model else "$maker $model"
                    result.success(name.trim().take(60))
                }
                "moveToBack" -> {
                    moveTaskToBack(true)
                    result.success(null)
                }
                "openAppSettings" -> {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Without it Wi-Fi power saving can hold a push from the computer for 100 ms and more. */
    private fun setRadioAwake(on: Boolean) {
        if (!on) {
            wifiLock?.let { if (it.isHeld) it.release() }
            return
        }
        val lock = wifiLock ?: run {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            val mode = if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            else WifiManager.WIFI_MODE_FULL_HIGH_PERF
            wifi.createWifiLock(mode, "nervedeck:deck").apply { setReferenceCounted(false) }.also { wifiLock = it }
        }
        lock.acquire()
    }

    override fun onDestroy() {
        setRadioAwake(false)
        super.onDestroy()
    }
}
