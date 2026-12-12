package app.fajr.fajr_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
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
 * 4. The mosque-pack relay: while this phone holds a sealed mosque pack it advertises a beacon in the scan
 *    response and serves the pack, in chunks, from a small read-only GATT service. The pack is encrypted
 *    and signed by the server: this phone only hands over bytes it cannot change.
 */
class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val REQ_BLE_PERMISSIONS = 41021
        private val PACK_SERVICE: UUID = UUID.fromString("fa1b5e57-0000-4000-8000-000000000001")
        private val PACK_CHUNK: UUID = UUID.fromString("fa1b5e57-0000-4000-8000-000000000002")
        private const val PACK_CHUNK_BYTES = 500
    }

    private var packServer: BluetoothGattServer? = null
    private var packBytes: ByteArray = ByteArray(0)
    private val packChunkByDevice = HashMap<String, Int>()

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
                    val beacon = call.argument<String>("beacon")
                    result.success(startBleAdvertising(uuid, beacon))
                }
                "stopAdvertising" -> {
                    stopBleAdvertising()
                    result.success(true)
                }
                "startPackServer" -> {
                    val payload = call.argument<ByteArray>("payload")
                    result.success(startPackServer(payload))
                }
                "stopPackServer" -> {
                    stopPackServer()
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
        stopPackServer()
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
    private fun startBleAdvertising(uuidString: String?, beaconString: String?): Boolean {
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
                // Connectable only while serving the mosque pack, so a peer can read it.
                .setConnectable(!beaconString.isNullOrBlank() && packServer != null)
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
            if (beaconString.isNullOrBlank()) {
                advertiser.startAdvertising(settings, data, callback)
            } else {
                // Two 128-bit UUIDs do not fit one 31-byte packet: the beacon rides in the scan response.
                val scanResponse = AdvertiseData.Builder()
                    .setIncludeDeviceName(false)
                    .setIncludeTxPowerLevel(false)
                    .addServiceUuid(ParcelUuid(UUID.fromString(beaconString)))
                    .build()
                advertiser.startAdvertising(settings, data, scanResponse, callback)
            }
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

    private fun chunkCount(): Int = (packBytes.size + PACK_CHUNK_BYTES - 1) / PACK_CHUNK_BYTES

    /** `[total chunks: u16][chunk index: u16][bytes]` for the chunk this peer asked for last. */
    private fun chunkFor(device: BluetoothDevice): ByteArray {
        val index = packChunkByDevice[device.address] ?: 0
        val total = chunkCount()
        val start = (index * PACK_CHUNK_BYTES).coerceAtMost(packBytes.size)
        val end = (start + PACK_CHUNK_BYTES).coerceAtMost(packBytes.size)
        val body = packBytes.copyOfRange(start, end)
        val out = ByteArray(4 + body.size)
        out[0] = (total shr 8).toByte()
        out[1] = total.toByte()
        out[2] = (index shr 8).toByte()
        out[3] = index.toByte()
        System.arraycopy(body, 0, out, 4, body.size)
        return out
    }

    @SuppressLint("MissingPermission")
    private fun startPackServer(payload: ByteArray?): Boolean {
        if (payload == null || payload.isEmpty()) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            !hasPermission(Manifest.permission.BLUETOOTH_CONNECT)
        ) {
            return false
        }
        packBytes = payload
        packChunkByDevice.clear()
        if (packServer != null) return true
        return try {
            val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                ?: return false
            if (manager.adapter?.isEnabled != true) return false
            var server: BluetoothGattServer? = null
            val callback = object : BluetoothGattServerCallback() {
                override fun onCharacteristicReadRequest(
                    device: BluetoothDevice,
                    requestId: Int,
                    offset: Int,
                    characteristic: BluetoothGattCharacteristic
                ) {
                    try {
                        val value = chunkFor(device)
                        val from = offset.coerceIn(0, value.size)
                        server?.sendResponse(
                            device, requestId, BluetoothGatt.GATT_SUCCESS, offset,
                            value.copyOfRange(from, value.size)
                        )
                    } catch (_: Throwable) {
                    }
                }

                override fun onCharacteristicWriteRequest(
                    device: BluetoothDevice,
                    requestId: Int,
                    characteristic: BluetoothGattCharacteristic,
                    preparedWrite: Boolean,
                    responseNeeded: Boolean,
                    offset: Int,
                    value: ByteArray?
                ) {
                    try {
                        val ok = value != null && value.size == 2
                        if (ok) {
                            val index = ((value!![0].toInt() and 0xff) shl 8) or (value[1].toInt() and 0xff)
                            packChunkByDevice[device.address] = index.coerceIn(0, maxOf(chunkCount() - 1, 0))
                        }
                        if (responseNeeded) {
                            server?.sendResponse(
                                device, requestId,
                                if (ok) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE,
                                offset, null
                            )
                        }
                    } catch (_: Throwable) {
                    }
                }
            }
            server = manager.openGattServer(this, callback) ?: return false
            val service = BluetoothGattService(PACK_SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY)
            service.addCharacteristic(
                BluetoothGattCharacteristic(
                    PACK_CHUNK,
                    BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_WRITE,
                    BluetoothGattCharacteristic.PERMISSION_READ or BluetoothGattCharacteristic.PERMISSION_WRITE
                )
            )
            server.addService(service)
            packServer = server
            true
        } catch (_: Throwable) {
            stopPackServer()
            false
        }
    }

    @SuppressLint("MissingPermission")
    private fun stopPackServer() {
        val server = packServer ?: return
        packServer = null
        packChunkByDevice.clear()
        try {
            server.clearServices()
            server.close()
        } catch (_: Throwable) {
        }
    }
}
