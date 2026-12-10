package app.fajr.fajr_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.os.ParcelUuid
import android.os.SystemClock
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/**
 * Native Android security & BLE bridge for "رجال الفجر":
 * 1. `app.fajr/screen_security`: toggles FLAG_SECURE to block screenshots & screen-recording on Peer QR screens.
 * 2. `app.fajr/monotonic_clock`: exposes hardware `SystemClock.elapsedRealtime()` & `Settings.Global.BOOT_COUNT`
 *    so offline check-in timestamps remain completely immune to manual OS wall-clock tampering.
 * 3. `app.fajr/ble_mesh`: requests all BLE runtime permissions atomically (SCAN + CONNECT + ADVERTISE on API 31+),
 *    checks Bluetooth / Location state without Play Services side effects, and runs crash-proof non-connectable
 *    BLE Service-UUID advertising without mutating the device Bluetooth name or leaking a GATT server.
 */
class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val REQ_BLE_PERMISSIONS = 41021
    }

    private var pendingBlePermResult: MethodChannel.Result? = null
    private var activeAdvertiseCallback: AdvertiseCallback? = null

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

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.fajr/ble_mesh"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestBlePermissions" -> requestBlePermissions(result)
                "isBluetoothEnabled" -> result.success(isBluetoothEnabled())
                "isLocationEnabled" -> result.success(isLocationEnabled())
                "startAdvertising" -> {
                    val uuid = call.argument<String>("uuid")
                    result.success(startBleAdvertising(uuid))
                }
                "stopAdvertising" -> {
                    stopBleAdvertising()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_BLE_PERMISSIONS) {
            val callback = pendingBlePermResult
            pendingBlePermResult = null
            if (callback != null) {
                try {
                    callback.success(blePermissionMap())
                } catch (_: Throwable) {
                }
            }
        }
    }

    override fun onDestroy() {
        stopBleAdvertising()
        pendingBlePermResult = null
        super.onDestroy()
    }

    private fun hasPermission(permission: String): Boolean {
        return ContextCompat.checkSelfPermission(this, permission) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun blePermissionMap(): Map<String, Boolean> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            mapOf(
                "scan" to hasPermission(Manifest.permission.BLUETOOTH_SCAN),
                "connect" to hasPermission(Manifest.permission.BLUETOOTH_CONNECT),
                "advertise" to hasPermission(Manifest.permission.BLUETOOTH_ADVERTISE),
            )
        } else {
            val loc = hasPermission(Manifest.permission.ACCESS_FINE_LOCATION)
            mapOf(
                "scan" to loc,
                "connect" to true,
                "advertise" to true,
            )
        }
    }

    private fun requestBlePermissions(result: MethodChannel.Result) {
        val required = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            listOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT,
                Manifest.permission.BLUETOOTH_ADVERTISE,
            )
        } else {
            listOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }
        val missing = required.filter { !hasPermission(it) }
        if (missing.isEmpty()) {
            result.success(blePermissionMap())
            return
        }
        pendingBlePermResult?.let { prev ->
            pendingBlePermResult = null
            try {
                prev.success(blePermissionMap())
            } catch (_: Throwable) {
            }
        }
        pendingBlePermResult = result
        try {
            ActivityCompat.requestPermissions(this, missing.toTypedArray(), REQ_BLE_PERMISSIONS)
        } catch (_: Throwable) {
            pendingBlePermResult = null
            try {
                result.success(blePermissionMap())
            } catch (_: Throwable) {
            }
        }
    }

    private fun isBluetoothEnabled(): Boolean {
        return try {
            val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            manager?.adapter?.isEnabled == true
        } catch (_: Throwable) {
            false
        }
    }

    private fun isLocationEnabled(): Boolean {
        return try {
            val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                lm.isLocationEnabled
            } else {
                @Suppress("DEPRECATION")
                lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                    lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            }
        } catch (_: Throwable) {
            false
        }
    }

    @SuppressLint("MissingPermission")
    private fun startBleAdvertising(uuidString: String?): Boolean {
        if (uuidString.isNullOrBlank()) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            !hasPermission(Manifest.permission.BLUETOOTH_ADVERTISE)
        ) {
            return false
        }
        return try {
            val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                ?: return false
            val adapter = manager.adapter ?: return false
            if (!adapter.isEnabled) return false
            val advertiser = adapter.bluetoothLeAdvertiser ?: return false

            stopBleAdvertising()

            val settings = AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
                .setConnectable(false)
                .setTimeout(0)
                .build()

            val data = AdvertiseData.Builder()
                .setIncludeDeviceName(false)
                .setIncludeTxPowerLevel(false)
                .addServiceUuid(ParcelUuid(UUID.fromString(uuidString)))
                .build()

            val callback = object : AdvertiseCallback() {
                override fun onStartFailure(errorCode: Int) {
                    if (activeAdvertiseCallback === this) {
                        activeAdvertiseCallback = null
                    }
                }
            }
            activeAdvertiseCallback = callback
            advertiser.startAdvertising(settings, data, callback)
            true
        } catch (_: Throwable) {
            activeAdvertiseCallback = null
            false
        }
    }

    @SuppressLint("MissingPermission")
    private fun stopBleAdvertising() {
        val callback = activeAdvertiseCallback ?: return
        activeAdvertiseCallback = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            !hasPermission(Manifest.permission.BLUETOOTH_ADVERTISE)
        ) {
            return
        }
        try {
            val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                ?: return
            val adapter = manager.adapter ?: return
            if (!adapter.isEnabled) return
            adapter.bluetoothLeAdvertiser?.stopAdvertising(callback)
        } catch (_: Throwable) {
            // Safe no-op if Bluetooth turned off or stack tore down mid-sweep.
        }
    }
}
