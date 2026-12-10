package app.fajr.fajr_mobile

import android.os.SystemClock
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Native Android security bridge for "رجال الفجر":
 * 1. `app.fajr/screen_security`: toggles FLAG_SECURE to block screenshots & screen-recording on Peer QR screens.
 * 2. `app.fajr/monotonic_clock`: exposes hardware `SystemClock.elapsedRealtime()` & `Settings.Global.BOOT_COUNT`
 *    so offline check-in timestamps remain completely immune to manual OS wall-clock tampering.
 */
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.fajr/screen_security"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "enableSecure" -> {
                    runOnUiThread {
                        window.setFlags(
                            WindowManager.LayoutParams.FLAG_SECURE,
                            WindowManager.LayoutParams.FLAG_SECURE
                        )
                    }
                    result.success(true)
                }
                "disableSecure" -> {
                    runOnUiThread {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.fajr/monotonic_clock"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getMonotonicSnapshot" -> {
                    val elapsedMs = SystemClock.elapsedRealtime()
                    val bootCount = try {
                        Settings.Global.getInt(contentResolver, Settings.Global.BOOT_COUNT, 0)
                    } catch (_: Exception) {
                        0
                    }
                    result.success(
                        mapOf(
                            "elapsed_realtime_ms" to elapsedMs,
                            "boot_count" to bootCount
                        )
                    )
                }
                else -> result.notImplemented()
            }
        }
    }
}
