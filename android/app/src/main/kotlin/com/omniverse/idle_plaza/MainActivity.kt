package com.omniverse.idle_plaza

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var lock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Spades LAN tables: hold the Wi-Fi multicast lock while hosting or
        // listening so the phone does not drop broadcast packets.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "idle_plaza/multicast")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "acquire" -> {
                            if (lock == null) {
                                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                                lock = wm.createMulticastLock("idle_plaza_spades").apply {
                                    setReferenceCounted(false)
                                }
                            }
                            lock?.acquire()
                            result.success(true)
                        }
                        "release" -> {
                            lock?.let { if (it.isHeld) it.release() }
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.success(false)
                }
            }
    }

    override fun onDestroy() {
        lock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }
}
