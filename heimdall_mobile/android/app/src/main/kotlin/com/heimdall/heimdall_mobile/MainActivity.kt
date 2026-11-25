package com.heimdall.heimdall_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val settingsExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val storage = SecureSettingsStore(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.heimdall/settings")
            .setMethodCallHandler { call, result ->
                if (call.method !in listOf("load", "save")) {
                    result.notImplemented()
                } else settingsExecutor.execute {
                    try {
                        val value: Any = if (call.method == "load") storage.load() else storage.save(
                            call.argument<String>("api_base_url") ?: throw IllegalArgumentException(),
                            call.argument<Int>("refresh_seconds") ?: throw IllegalArgumentException(),
                            call.argument<String>("auth_token") ?: throw IllegalArgumentException()
                        )
                        runOnUiThread { result.success(value) }
                    } catch (_: Exception) {
                        // Exception messages and call arguments can contain credentials.
                        runOnUiThread { result.error("secure_storage_failed", "Secure settings are unavailable. Re-enter your token or clear app data.", null) }
                    }
                }
            }
    }

    override fun onDestroy() {
        settingsExecutor.shutdown()
        super.onDestroy()
    }
}
