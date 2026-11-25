package com.heimdall.heimdall_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val preferences = getSharedPreferences("heimdall", MODE_PRIVATE)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.heimdall/settings")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "load" -> result.success(mapOf(
                        "api_base_url" to preferences.getString("api_base_url", null),
                        "refresh_seconds" to preferences.getInt("refresh_seconds", 5)
                    ))
                    "save" -> {
                        val url = call.argument<String>("api_base_url")
                        val interval = call.argument<Int>("refresh_seconds")
                        if (url == null || interval == null || interval !in 2..300) {
                            result.error("invalid_settings", "Invalid settings", null)
                        } else {
                            // Commit both values atomically off the platform UI thread.
                            Thread {
                                val saved = preferences.edit().putString("api_base_url", url)
                                    .putInt("refresh_seconds", interval).commit()
                                runOnUiThread { result.success(saved) }
                            }.start()
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
