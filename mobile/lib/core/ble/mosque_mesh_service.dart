import 'dart:async';

import 'package:ble_peripheral/ble_peripheral.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../crypto/ble_token_service.dart';

class CapturedBleSighting {
  final String ephemeralUuid;
  final int rssi;
  final int timeSlot;
  final int observedAtUtcMs;

  const CapturedBleSighting({
    required this.ephemeralUuid,
    required this.rssi,
    required this.timeSlot,
    required this.observedAtUtcMs,
  });

  Map<String, dynamic> toJson() => {
        'observed_ephemeral_token': ephemeralUuid,
        'rssi': rssi,
        'time_slot': timeSlot,
        'observed_at_utc_ms': observedAtUtcMs,
      };
}

class BlePermissions {
  final bool scan;
  final bool connect;
  final bool advertise;

  const BlePermissions({
    required this.scan,
    required this.connect,
    required this.advertise,
  });

  static const none = BlePermissions(scan: false, connect: false, advertise: false);
  static const all = BlePermissions(scan: true, connect: true, advertise: true);
}

/// Platform seam for BLE permissions, advertising and scanning so [MosqueMeshService]
/// can be verified deterministically in unit tests without hardware radios.
abstract class BleMeshPlatform {
  Future<BlePermissions> requestPermissions();
  Future<bool> isBluetoothOn();
  Future<bool> turnOnBluetooth();
  Future<bool> startAdvertising(String serviceUuid);
  Future<void> stopAdvertising();
  Future<void> scanAdvertisements({
    required Duration timeout,
    required void Function(String uuid, int rssi) onAdvertisement,
  });
}

class _DeviceBleMeshPlatform implements BleMeshPlatform {
  static const _channel = MethodChannel('app.fajr/ble_mesh');

  bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<BlePermissions> requestPermissions() async {
    if (!_isAndroid) return BlePermissions.all;
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('requestBlePermissions');
      if (map == null) return BlePermissions.none;
      return BlePermissions(
        scan: map['scan'] == true,
        connect: map['connect'] == true,
        advertise: map['advertise'] == true,
      );
    } catch (_) {
      return BlePermissions.none;
    }
  }

  @override
  Future<bool> isBluetoothOn() async {
    if (_isAndroid) {
      try {
        final on = await _channel.invokeMethod<bool>('isBluetoothEnabled');
        if (on != null) return on;
      } catch (_) {}
    }
    try {
      final state = await FlutterBluePlus.adapterState
          .where((s) => s != BluetoothAdapterState.unknown)
          .first
          .timeout(const Duration(seconds: 3), onTimeout: () => BluetoothAdapterState.unknown);
      return state == BluetoothAdapterState.on;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> turnOnBluetooth() async {
    try {
      await FlutterBluePlus.turnOn(timeout: 20);
      return await isBluetoothOn();
    } catch (_) {
      // iOS does not allow programmatic Bluetooth enable; UI shows clean prompt.
      return false;
    }
  }

  @override
  Future<bool> startAdvertising(String serviceUuid) async {
    if (_isAndroid) {
      // Use the native Kotlin bridge on Android instead of `ble_peripheral`:
      // `ble_peripheral` posts `startAdvertising`/`stopAdvertising` to the main looper
      // without try/catch (crashing the process on SecurityException/IllegalStateException),
      // mutates the system Bluetooth adapter name, and leaks a GATT server.
      try {
        final started = await _channel.invokeMethod<bool>('startAdvertising', {'uuid': serviceUuid});
        return started == true;
      } catch (_) {
        return false;
      }
    }
    try {
      await BlePeripheral.initialize();
      await BlePeripheral.startAdvertising(services: [serviceUuid]);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopAdvertising() async {
    if (_isAndroid) {
      try {
        await _channel.invokeMethod('stopAdvertising');
      } catch (_) {}
      return;
    }
    try {
      await BlePeripheral.stopAdvertising();
    } catch (_) {}
  }

  @override
  Future<void> scanAdvertisements({
    required Duration timeout,
    required void Function(String uuid, int rssi) onAdvertisement,
  }) async {
    StreamSubscription<List<ScanResult>>? sub;
    try {
      sub = FlutterBluePlus.onScanResults.listen((results) {
        for (final r in results) {
          for (final guid in r.advertisementData.serviceUuids) {
            onAdvertisement(guid.str128.toLowerCase(), r.rssi);
          }
        }
      });

      await FlutterBluePlus.startScan(timeout: timeout);
      await Future.delayed(timeout);
    } finally {
      await sub?.cancel();
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
  }
}

/// Decentralized Zero-Trust Mutual BLE Mesh Service (Android + iOS Foreground + Huawei):
/// 1. Atomically requests all required Bluetooth permissions (SCAN + CONNECT + ADVERTISE on Android 12+)
///    before turning Bluetooth on, so native plugins never crash on missing permissions.
/// 2. Simultaneously advertises this device's 16-byte Rotating Service UUID (`0xFA1A...`)
///    AND scans all surrounding peers inside the mosque hall (`RSSI >= -80 dBm`).
/// 3. If >= 1 nearby verified Fajr device is detected -> proceeds straight to 2s Face Check!
///    If 0 detected after 4s -> gracefully exposes the 1-tap `Peer QR` fallback.
class MosqueMeshService {
  static const int minHallRssi = -80;

  final BleTokenService _crypto;
  final BleMeshPlatform _platform;

  MosqueMeshService(this._crypto, {BleMeshPlatform? platform})
      : _platform = platform ?? _DeviceBleMeshPlatform();

  Future<bool> ensureBluetoothEnabled() async {
    final perms = await _platform.requestPermissions();
    if (!perms.scan || !perms.connect) return false;
    if (await _platform.isBluetoothOn()) return true;
    return _platform.turnOnBluetooth();
  }

  /// Runs simultaneous BLE advertising + scanning for [duration] (default 4 seconds).
  Future<List<CapturedBleSighting>> runMutualMeshSweep({
    required int mosqueId,
    required int userId,
    required int currentUtcMs,
    Duration duration = const Duration(seconds: 4),
  }) async {
    final perms = await _platform.requestPermissions();
    if (!perms.scan || !await _platform.isBluetoothOn()) {
      return const [];
    }

    final seedHex = await _crypto.readBleSeed();
    final currentSec = currentUtcMs ~/ 1000;
    final slot = currentSec ~/ BleTokenService.bleSlotSeconds;

    String? myUuid;
    var startedAdvertising = false;
    if (seedHex != null) {
      myUuid = (await _crypto.generateRotatingBleUuid(
        seedHex: seedHex,
        mosqueId: mosqueId,
        userId: userId,
        unixSecondsUtc: currentSec,
      ))
          .toLowerCase();
      if (perms.advertise) {
        try {
          startedAdvertising = await _platform.startAdvertising(myUuid);
        } catch (_) {
          // Older budget Android phones lacking peripheral hardware can still scan cleanly!
          startedAdvertising = false;
        }
      }
    }

    final Map<String, CapturedBleSighting> discovered = {};
    try {
      await _platform.scanAdvertisements(
        timeout: duration,
        onAdvertisement: (uuid, rssi) {
          if (rssi < minHallRssi) return;
          final normalized = uuid.toLowerCase();
          if (normalized.startsWith('fa1a') && normalized != myUuid) {
            discovered[normalized] = CapturedBleSighting(
              ephemeralUuid: normalized,
              rssi: rssi,
              timeSlot: slot,
              observedAtUtcMs: currentUtcMs,
            );
          }
        },
      );
    } catch (_) {
      // Return whatever sightings were collected before any radio error.
    } finally {
      if (startedAdvertising) {
        try {
          await _platform.stopAdvertising();
        } catch (_) {}
      }
    }

    return discovered.values.toList();
  }
}
