import 'dart:async';
import 'dart:typed_data';

import 'package:ble_peripheral/ble_peripheral.dart' as peri;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../crypto/ble_token_service.dart';
import '../mesh/mesh_pack_vault.dart';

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

  /// Advertises [serviceUuid]; with [beaconUuid], also announces the mosque pack this
  /// phone serves (the advertisement then accepts connections).
  Future<bool> startAdvertising(String serviceUuid, {String? beaconUuid});
  Future<void> stopAdvertising();
  Future<void> scanAdvertisements({
    required Duration timeout,
    required void Function(String uuid, int rssi, String deviceId) onAdvertisement,
  });

  /// Serves [payload] (a sealed mosque pack) to nearby phones over GATT.
  Future<bool> startPackServer(Uint8List payload);
  Future<void> stopPackServer();

  /// Reads the pack a nearby phone serves; null if it cannot.
  Future<Uint8List?> fetchPack(String deviceId);
}

/// The GATT exchange of a sealed pack: the reader writes a chunk index (u16, big
/// endian), then reads `[total chunks: u16][chunk index: u16][up to 500 bytes]`.
class MeshPackChunks {
  static const serviceUuid = 'fa1b5e57-0000-4000-8000-000000000001';
  static const chunkUuid = 'fa1b5e57-0000-4000-8000-000000000002';
  static const chunkBytes = 500;

  /// A pack larger than this is not one the server sealed.
  static const maxChunks = 400;

  static int count(int length) => (length + chunkBytes - 1) ~/ chunkBytes;

  static Uint8List chunk(Uint8List payload, int index) {
    final total = count(payload.length);
    final start = (index * chunkBytes).clamp(0, payload.length);
    final end = (start + chunkBytes).clamp(0, payload.length);
    return Uint8List.fromList([total >> 8, total & 0xff, index >> 8, index & 0xff, ...payload.sublist(start, end)]);
  }

  /// Reassembles a pack, chunk by chunk, through [readChunk].
  static Future<Uint8List?> read(Future<List<int>> Function(int index) readChunk) async {
    final out = BytesBuilder(copy: false);
    int? total;
    for (var i = 0; total == null || i < total; i++) {
      final v = await readChunk(i);
      if (v.length < 4) return null;
      final t = (v[0] << 8) | v[1];
      final index = (v[2] << 8) | v[3];
      if (t == 0 || t > maxChunks || index != i || (total != null && t != total)) return null;
      total = t;
      out.add(v.sublist(4));
    }
    return out.takeBytes();
  }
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
  Future<bool> startAdvertising(String serviceUuid, {String? beaconUuid}) async {
    if (_isAndroid) {
      // Use the native Kotlin bridge on Android instead of `ble_peripheral`:
      // `ble_peripheral` posts `startAdvertising`/`stopAdvertising` to the main looper
      // without try/catch (crashing the process on SecurityException/IllegalStateException),
      // mutates the system Bluetooth adapter name, and leaks a GATT server.
      try {
        final started = await _channel.invokeMethod<bool>(
          'startAdvertising',
          {'uuid': serviceUuid, if (beaconUuid != null) 'beacon': beaconUuid},
        );
        return started == true;
      } catch (_) {
        return false;
      }
    }
    try {
      await peri.BlePeripheral.initialize();
      await peri.BlePeripheral.startAdvertising(services: [serviceUuid, if (beaconUuid != null) beaconUuid]);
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
      await peri.BlePeripheral.stopAdvertising();
    } catch (_) {}
  }

  @override
  Future<void> scanAdvertisements({
    required Duration timeout,
    required void Function(String uuid, int rssi, String deviceId) onAdvertisement,
  }) async {
    StreamSubscription<List<ScanResult>>? sub;
    try {
      sub = FlutterBluePlus.onScanResults.listen((results) {
        for (final r in results) {
          for (final guid in r.advertisementData.serviceUuids) {
            onAdvertisement(guid.str128.toLowerCase(), r.rssi, r.device.remoteId.str);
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
  // ------------------------------------------------------------------ mosque pack relay

  Uint8List _served = Uint8List(0);
  final Map<String, int> _chunkByPeer = {};
  bool _iosServing = false;

  @override
  Future<bool> startPackServer(Uint8List payload) async {
    if (payload.isEmpty) return false;
    if (_isAndroid) {
      try {
        return await _channel.invokeMethod<bool>('startPackServer', {'payload': payload}) == true;
      } catch (_) {
        return false;
      }
    }
    _served = payload;
    _chunkByPeer.clear();
    if (_iosServing) return true;
    try {
      await peri.BlePeripheral.initialize();
      peri.BlePeripheral.setWriteRequestCallback((deviceId, characteristicId, offset, value) {
        if (value != null && value.length == 2) {
          final last = MeshPackChunks.count(_served.length) - 1;
          _chunkByPeer[deviceId] = ((value[0] << 8) | value[1]).clamp(0, last < 0 ? 0 : last);
        }
        return null;
      });
      peri.BlePeripheral.setReadRequestCallback((deviceId, characteristicId, offset, value) {
        final chunk = MeshPackChunks.chunk(_served, _chunkByPeer[deviceId] ?? 0);
        return peri.ReadRequestResult(value: chunk.sublist(offset.clamp(0, chunk.length)));
      });
      await peri.BlePeripheral.addService(peri.BleService(
        uuid: MeshPackChunks.serviceUuid,
        primary: true,
        characteristics: [
          peri.BleCharacteristic(
            uuid: MeshPackChunks.chunkUuid,
            properties: [peri.CharacteristicProperties.read.index, peri.CharacteristicProperties.write.index],
            permissions: [peri.AttributePermissions.readable.index, peri.AttributePermissions.writeable.index],
          ),
        ],
      ));
      _iosServing = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopPackServer() async {
    if (_isAndroid) {
      try {
        await _channel.invokeMethod('stopPackServer');
      } catch (_) {}
      return;
    }
    if (!_iosServing) return;
    _iosServing = false;
    _chunkByPeer.clear();
    try {
      await peri.BlePeripheral.removeService(MeshPackChunks.serviceUuid);
    } catch (_) {}
  }

  @override
  Future<Uint8List?> fetchPack(String deviceId) async {
    final device = BluetoothDevice.fromId(deviceId);
    try {
      await device.connect(timeout: const Duration(seconds: 6));
      final services = await device.discoverServices();
      BluetoothCharacteristic? chunk;
      for (final s in services) {
        if (s.uuid.str128.toLowerCase() != MeshPackChunks.serviceUuid) continue;
        for (final c in s.characteristics) {
          if (c.uuid.str128.toLowerCase() == MeshPackChunks.chunkUuid) chunk = c;
        }
      }
      final c = chunk;
      if (c == null) return null;
      return await MeshPackChunks.read((i) async {
        await c.write([i >> 8, i & 0xff], timeout: 4);
        return c.read(timeout: 4);
      });
    } catch (_) {
      return null;
    } finally {
      try {
        await device.disconnect();
      } catch (_) {}
    }
  }
}

/// What the mesh needs to relay the sealed mosque pack: the vault that holds and checks
/// it, and how to apply a newer one (schedule, roster) once it has been verified.
class MeshPackRelay {
  final MeshPackVault vault;
  final Future<void> Function(Map<String, dynamic> content) apply;

  const MeshPackRelay({required this.vault, required this.apply});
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

  /// How long a phone keeps serving its pack after its own sweep, so a friend who
  /// checks in a little later can still take it.
  static const relayLinger = Duration(seconds: 45);

  final BleTokenService _crypto;
  final BleMeshPlatform _platform;

  /// Set once the vault and the app's storage exist; without it the mesh only sees peers.
  MeshPackRelay? relay;

  Timer? _lingerTimer;
  bool _lingering = false;

  /// The pack transfer started by the last sweep (true if a newer pack was taken).
  Future<bool>? lastRelay;

  MosqueMeshService(this._crypto, {BleMeshPlatform? platform, this.relay}) : _platform = platform ?? _DeviceBleMeshPlatform();

  final _recent = <String, CapturedBleSighting>{};
  List<CapturedBleSighting> recentSightings(int mosque, int user, int now) {
    final slot = now ~/ (1000 * BleTokenService.bleSlotSeconds);
    _recent.removeWhere((uuid, s) =>
        (now - s.observedAtUtcMs).abs() > 20000 ||
        !BleTokenService.matchesPeerHeader(uuid, mosqueId: mosque, userId: user, slot: slot));
    return _recent.values.take(24).toList();
  }

  Future<bool> ensureBluetoothEnabled() async {
    final perms = await _platform.requestPermissions();
    if (!perms.scan || !perms.connect) return false;
    if (await _platform.isBluetoothOn()) return true;
    return _platform.turnOnBluetooth();
  }

  Future<void> _stopLinger() async {
    _lingerTimer?.cancel();
    _lingerTimer = null;
    if (!_lingering) return;
    _lingering = false;
    try {
      await _platform.stopAdvertising();
    } catch (_) {}
    try {
      await _platform.stopPackServer();
    } catch (_) {}
  }

  /// Runs simultaneous BLE advertising + scanning for [duration] (default 4 seconds).
  ///
  /// With a [relay], the same sweep also passes the sealed mosque pack along: this phone
  /// announces the version it holds (and serves it for [relayLinger] afterwards), and if a
  /// nearby phone announces a newer one it is fetched in the background, verified and
  /// applied — the sweep itself is not slowed down.
  Future<List<CapturedBleSighting>> runMutualMeshSweep({
    required int mosqueId,
    required int userId,
    required int currentUtcMs,
    Duration duration = const Duration(seconds: 6),
  }) async {
    final perms = await _platform.requestPermissions();
    if (!perms.scan || !await _platform.isBluetoothOn()) {
      return const [];
    }
    await _stopLinger();

    final seedHex = await _crypto.readBleSeed();
    final currentSec = currentUtcMs ~/ 1000;
    final slot = currentSec ~/ BleTokenService.bleSlotSeconds;
    final relay = this.relay;

    String? myUuid;
    var startedAdvertising = false;
    var serving = false;
    if (seedHex != null) {
      myUuid = (await _crypto.generateRotatingBleUuid(
        seedHex: seedHex,
        mosqueId: mosqueId,
        userId: userId,
        unixSecondsUtc: currentSec,
      ))
          .toLowerCase();
      if (perms.advertise) {
        String? beacon;
        if (relay != null && perms.connect) {
          try {
            beacon = await relay.vault.beaconUuid(slot: slot);
            final pack = beacon == null ? null : await relay.vault.current();
            serving = pack != null && await _platform.startPackServer(pack.bytes);
          } catch (_) {
            serving = false;
          }
        }
        try {
          startedAdvertising = await _platform.startAdvertising(myUuid, beaconUuid: serving ? beacon : null);
        } catch (_) {
          // Older budget Android phones lacking peripheral hardware can still scan cleanly!
          startedAdvertising = false;
        }
        if (serving && !startedAdvertising) {
          serving = false;
          try {
            await _platform.stopPackServer();
          } catch (_) {}
        }
      }
    }

    final Map<String, CapturedBleSighting> discovered = {};
    final Map<String, String> beacons = {};
    try {
      await _platform.scanAdvertisements(
        timeout: duration,
        onAdvertisement: (uuid, rssi, deviceId) {
          if (rssi < minHallRssi) return;
          final normalized = uuid.toLowerCase();
          if (normalized.startsWith(MeshPackVault.beaconPrefix)) {
            if (relay != null) beacons[deviceId] = normalized;
          } else if (normalized != myUuid &&
              BleTokenService.matchesPeerHeader(normalized, mosqueId: mosqueId, userId: userId, slot: slot)) {
            if ((discovered[normalized]?.rssi ?? -200) >= rssi) return;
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
      if (serving) {
        _lingering = true;
        _lingerTimer = Timer(relayLinger, _stopLinger);
      } else if (startedAdvertising) {
        try {
          await _platform.stopAdvertising();
        } catch (_) {}
      }
    }

    if (relay != null && beacons.isNotEmpty) {
      lastRelay = _takeNewerPack(relay, beacons, slot).catchError((_) => false);
    }
    final ranked = discovered.values.toList()..sort((a, b) => b.rssi.compareTo(a.rssi));
    _recent
      ..clear()
      ..addEntries(ranked.take(24).map((s) => MapEntry(s.ephemeralUuid, s)));
    return ranked.take(24).toList();
  }

  /// Fetches the newest pack a nearby phone announced, if it is newer than ours, and
  /// applies it only once its signature and encryption check out.
  Future<bool> _takeNewerPack(MeshPackRelay relay, Map<String, String> beacons, int slot) async {
    final offers = <(String deviceId, int issuedSec)>[];
    for (final MapEntry(key: deviceId, value: uuid) in beacons.entries) {
      final issued = await relay.vault.beaconIssuedSec(uuid, slot: slot);
      if (issued != null && await relay.vault.isNewer(issued)) offers.add((deviceId, issued));
    }
    offers.sort((a, b) => b.$2.compareTo(a.$2));
    for (final (deviceId, _) in offers.take(2)) {
      final bytes = await _platform.fetchPack(deviceId);
      if (bytes == null) continue;
      final content = await relay.vault.openRelayed(bytes);
      if (content == null) continue;
      await relay.apply(content);
      await relay.vault.keepRelayed(bytes);
      return true;
    }
    return false;
  }
}
