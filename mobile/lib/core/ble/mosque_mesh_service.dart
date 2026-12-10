import 'dart:async';

import 'package:ble_peripheral/ble_peripheral.dart';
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

/// Decentralized Zero-Trust Mutual BLE Mesh Service (Android + iOS Foreground + Huawei):
/// 1. Enforces Bluetooth ON at startup (1-tap system dialog on Android; smooth gate on iOS).
/// 2. Simultaneously advertises this device's 16-byte Rotating Service UUID (`0xFA1A...`)
///    AND scans all surrounding peers inside the mosque hall (`RSSI >= -80 dBm`).
/// 3. If >= 1 nearby verified Fajr device is detected -> proceeds straight to 2s Face Check!
///    If 0 detected after 4s -> gracefully exposes the 1-tap `Peer QR` fallback.
class MosqueMeshService {
  static const int minHallRssi = -80;

  final BleTokenService _crypto;

  MosqueMeshService(this._crypto);

  Future<bool> ensureBluetoothEnabled() async {
    final state = await FlutterBluePlus.adapterState.first;
    if (state == BluetoothAdapterState.on) return true;
    try {
      await FlutterBluePlus.turnOn();
      return (await FlutterBluePlus.adapterState.first) ==
          BluetoothAdapterState.on;
    } catch (_) {
      // iOS does not allow programmatic Bluetooth enable; UI shows clean prompt.
      return false;
    }
  }

  /// Runs simultaneous BLE advertising + scanning for [duration] (default 4 seconds).
  Future<List<CapturedBleSighting>> runMutualMeshSweep({
    required int mosqueId,
    required int userId,
    required int currentUtcMs,
    Duration duration = const Duration(seconds: 4),
  }) async {
    final seedHex = await _crypto.readBleSeed();
    final currentSec = currentUtcMs ~/ 1000;
    final slot = currentSec ~/ BleTokenService.bleSlotSeconds;

    String? myUuid;
    if (seedHex != null) {
      myUuid = await _crypto.generateRotatingBleUuid(
        seedHex: seedHex,
        mosqueId: mosqueId,
        userId: userId,
        unixSecondsUtc: currentSec,
      );
      try {
        await BlePeripheral.initialize();
        await BlePeripheral.startAdvertising(
          services: [myUuid],
          localName: 'FJ',
        );
      } catch (_) {
        // Older budget Android phones lacking peripheral hardware can still scan cleanly!
      }
    }

    final Map<String, CapturedBleSighting> discovered = {};
    StreamSubscription<List<ScanResult>>? sub;

    try {
      sub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          if (r.rssi < minHallRssi) continue;
          for (final guid in r.advertisementData.serviceUuids) {
            final normalized = guid.str.toLowerCase();
            if (normalized.startsWith('fa1a') && normalized != myUuid) {
              discovered[normalized] = CapturedBleSighting(
                ephemeralUuid: normalized,
                rssi: r.rssi,
                timeSlot: slot,
                observedAtUtcMs: currentUtcMs,
              );
            }
          }
        }
      });

      await FlutterBluePlus.startScan(timeout: duration);
      await Future.delayed(duration);
    } finally {
      await sub?.cancel();
      await FlutterBluePlus.stopScan();
      try {
        await BlePeripheral.stopAdvertising();
      } catch (_) {}
    }

    return discovered.values.toList();
  }
}
