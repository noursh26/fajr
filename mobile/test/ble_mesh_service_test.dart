import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fajr_mobile/app/checkin_engine.dart';
import 'package:fajr_mobile/core/ble/mosque_mesh_service.dart';
import 'package:fajr_mobile/core/crypto/ble_token_service.dart';
import 'package:fajr_mobile/core/mesh/mesh_pack_vault.dart';
import 'package:fajr_mobile/core/sync/offline_outbox_service.dart';
import 'package:fajr_mobile/core/time/offline_clock_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubTokenService extends BleTokenService {
  static const defaultSeed = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  @override
  Future<String?> readBleSeed() async => defaultSeed;
}

class _FakeBlePlatform implements BleMeshPlatform {
  final List<String> log;
  BlePermissions permissions;
  bool bluetoothOn;
  bool turnOnSucceeds;
  bool advertiseSucceeds;
  bool throwOnScan;
  bool throwOnStopAdvertising;
  List<(String uuid, int rssi)> advertisements;
  String? lastAdvertisedUuid;

  _FakeBlePlatform({
    List<String>? log,
    this.permissions = BlePermissions.all,
    this.bluetoothOn = true,
    this.turnOnSucceeds = true,
    this.advertiseSucceeds = true,
    this.throwOnScan = false,
    this.throwOnStopAdvertising = false,
    this.advertisements = const [],
  }) : log = log ?? [];

  @override
  Future<BlePermissions> requestPermissions() async {
    log.add('requestBlePermissions');
    return permissions;
  }

  @override
  Future<bool> isBluetoothOn() async {
    log.add('isBluetoothOn');
    return bluetoothOn;
  }

  @override
  Future<bool> turnOnBluetooth() async {
    log.add('turnOnBluetooth');
    if (turnOnSucceeds) bluetoothOn = true;
    return turnOnSucceeds;
  }

  String? lastBeaconUuid;
  Uint8List? served;
  Map<String, Uint8List> packsByDevice = {};
  List<String> fetchedFrom = [];

  @override
  Future<bool> startAdvertising(String serviceUuid, {String? beaconUuid}) async {
    log.add('startAdvertising');
    lastAdvertisedUuid = serviceUuid;
    lastBeaconUuid = beaconUuid;
    return advertiseSucceeds;
  }

  @override
  Future<void> stopAdvertising() async {
    log.add('stopAdvertising');
    if (throwOnStopAdvertising) throw StateError('adapter turned off');
  }

  @override
  Future<void> scanAdvertisements({
    required Duration timeout,
    required void Function(String uuid, int rssi, String deviceId) onAdvertisement,
  }) async {
    log.add('scanAdvertisements');
    for (final (i, (uuid, rssi)) in advertisements.indexed) {
      onAdvertisement(uuid, rssi, 'device-$i');
    }
    if (throwOnScan) throw StateError('scan failed');
  }

  @override
  Future<bool> startPackServer(Uint8List payload) async {
    log.add('startPackServer');
    served = payload;
    return true;
  }

  @override
  Future<void> stopPackServer() async {
    log.add('stopPackServer');
    served = null;
  }

  @override
  Future<Uint8List?> fetchPack(String deviceId) async {
    fetchedFrom.add(deviceId);
    final pack = packsByDevice[deviceId];
    if (pack == null) return null;
    // Goes through the same chunking as the GATT exchange.
    return MeshPackChunks.read((i) async => MeshPackChunks.chunk(pack, i));
  }
}

class _FakeClock extends OfflineClockService {
  @override
  Future<bool> hasPreciseLocation() async => true;

  final List<String> log;
  final bool throwOnGps;

  _FakeClock({
    required this.log,
    this.throwOnGps = false,
  });

  @override
  Future<int> currentMonotonicUtcMs() async => 1765340000000;

  @override
  Future<bool> ensureLocationPermission() async {
    log.add('ensureLocationPermission');
    return true;
  }

  @override
  Future<DoorGpsLock?> captureDoorGpsPreLock({
    bool requestPermission = false,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    log.add('captureDoorGpsPreLock');
    if (throwOnGps) throw StateError('gps timeout');
    return null;
  }
}

void main() {
  group('MosqueMeshService', () {
    test('requests BLE permissions before checking or enabling Bluetooth', () async {
      final platform = _FakeBlePlatform(bluetoothOn: false, turnOnSucceeds: true);
      final mesh = MosqueMeshService(_StubTokenService(), platform: platform);

      expect(await mesh.ensureBluetoothEnabled(), isTrue);
      expect(platform.log, ['requestBlePermissions', 'isBluetoothOn', 'turnOnBluetooth']);
    });

    test('returns false without touching adapter when Nearby Devices permission is denied', () async {
      final platform = _FakeBlePlatform(
        permissions: const BlePermissions(scan: false, connect: false, advertise: false),
        bluetoothOn: false,
      );
      final mesh = MosqueMeshService(_StubTokenService(), platform: platform);

      expect(await mesh.ensureBluetoothEnabled(), isFalse);
      expect(platform.log, ['requestBlePermissions']);
    });

    test('skips advertising when advertise permission is missing but still scans peers safely', () async {
      final crypto = _StubTokenService();
      final platform = _FakeBlePlatform(
        permissions: const BlePermissions(scan: true, connect: true, advertise: false),
        advertisements: const [
          ('FA1A0001-0000-9903-CBF5-AABBCCDDEEFF', -62),
          ('fa1a0001-0000-9803-cbf5-112233445566', -95), // too far (< -80 dBm)
          ('0000180d-0000-1000-8000-00805f9b34fb', -50), // unrelated BLE device
        ],
      );
      final mesh = MosqueMeshService(crypto, platform: platform);

      final sightings = await mesh.runMutualMeshSweep(
        mosqueId: 1,
        userId: 7,
        currentUtcMs: 1765340000000,
        duration: Duration.zero,
      );

      expect(platform.log, isNot(contains('startAdvertising')));
      expect(platform.log, isNot(contains('stopAdvertising')));
      expect(sightings, hasLength(1));
      expect(sightings.single.ephemeralUuid, 'fa1a0001-0000-9903-cbf5-aabbccddeeff');
      expect(sightings.single.rssi, -62);
    });

    test('advertises self UUID, filters own echo, and safely stops even if scan/stop throw', () async {
      final crypto = _StubTokenService();
      final myUuid = await crypto.generateRotatingBleUuid(
        seedHex: _StubTokenService.defaultSeed,
        mosqueId: 1,
        userId: 7,
        unixSecondsUtc: 1765340000,
      );
      final platform = _FakeBlePlatform(
        advertisements: [
          (myUuid, -40), // own advertisement must be ignored
          ('fa1a0001-0000-1103-cbf5-112233445566', -65),
        ],
        throwOnScan: true,
        throwOnStopAdvertising: true,
      );
      final mesh = MosqueMeshService(crypto, platform: platform);

      final sightings = await mesh.runMutualMeshSweep(
        mosqueId: 1,
        userId: 7,
        currentUtcMs: 1765340000000,
        duration: Duration.zero,
      );

      expect(platform.lastAdvertisedUuid, myUuid);
      expect(platform.log, containsAllInOrder(['startAdvertising', 'scanAdvertisements', 'stopAdvertising']));
      expect(sightings, hasLength(1));
      expect(sightings.single.ephemeralUuid, 'fa1a0001-0000-1103-cbf5-112233445566');
    });

    test('still scans cleanly and skips stopAdvertising when peripheral advertising is unsupported', () async {
      final crypto = _StubTokenService();
      final platform = _FakeBlePlatform(
        advertiseSucceeds: false,
        advertisements: const [('fa1a0001-0000-2203-cbf5-112233445566', -70)],
      );
      final mesh = MosqueMeshService(crypto, platform: platform);

      final sightings = await mesh.runMutualMeshSweep(
        mosqueId: 1,
        userId: 7,
        currentUtcMs: 1765340000000,
        duration: Duration.zero,
      );

      expect(platform.log, contains('startAdvertising'));
      expect(platform.log, isNot(contains('stopAdvertising')));
      expect(sightings, hasLength(1));
    });
  });

  group('DeviceCheckinEngine.probe', () {
    test('requests BLE and location permissions sequentially and keeps BLE sightings if GPS fails', () async {
      final log = <String>[];
      final crypto = _StubTokenService();
      final platform = _FakeBlePlatform(
        log: log,
        advertisements: const [('fa1a0001-0000-1103-cbf5-112233445566', -60)],
      );
      final clock = _FakeClock(log: log, throwOnGps: true);
      final engine = DeviceCheckinEngine(
        crypto: crypto,
        clock: clock,
        mesh: MosqueMeshService(crypto, platform: platform),
        outbox: OfflineOutboxService(apiBaseUrl: 'https://example.com', crypto: crypto),
      );

      final outcome = await engine.probe(mosqueId: 1, userId: 7);

      expect(outcome, ProbeOutcome.nearby);
      final blePermIdx = log.indexOf('requestBlePermissions');
      final locPermIdx = log.indexOf('ensureLocationPermission');
      final scanIdx = log.indexOf('scanAdvertisements');
      expect(blePermIdx, greaterThanOrEqualTo(0));
      expect(locPermIdx, lessThan(blePermIdx));
      expect(log.indexOf('captureDoorGpsPreLock'), lessThan(blePermIdx));
      expect(scanIdx, greaterThan(locPermIdx));
    });

    test('stops cleanly with bluetoothOff when BLE permissions are denied', () async {
      final log = <String>[];
      final crypto = _StubTokenService();
      final platform = _FakeBlePlatform(log: log, permissions: BlePermissions.none);
      final clock = _FakeClock(log: log);
      final engine = DeviceCheckinEngine(
        crypto: crypto,
        clock: clock,
        mesh: MosqueMeshService(crypto, platform: platform),
        outbox: OfflineOutboxService(apiBaseUrl: 'https://example.com', crypto: crypto),
      );

      final outcome = await engine.probe(mosqueId: 1, userId: 7);

      expect(outcome, ProbeOutcome.bluetoothOff);
      expect(log, contains('ensureLocationPermission'));
      expect(log, isNot(contains('scanAdvertisements')));
    });
  });

  group('mosque pack relay', () {
    // Sealed by backend/app/Services/MeshPackService.php: "new" is newer than "old".
    final fixture = (jsonDecode(File('test/fixtures/mesh_pack.json').readAsStringSync()) as Map).cast<String, dynamic>();
    Uint8List bytesOf(String name) => Uint8List.fromList(utf8.encode(jsonEncode(fixture[name])));

    Future<MeshPackVault> vaultHolding(String name, {String? key}) async {
      final vault = MeshPackVault(storage: MemoryMeshVaultStorage());
      await vault.saveFromServer({
        'key': key ?? fixture['key'],
        'server_public_key': fixture['server_public_key'],
        'sealed': fixture[name],
      });
      return vault;
    }

    const nowMs = 1765340000000;
    const slot = nowMs ~/ 1000 ~/ BleTokenService.bleSlotSeconds;

    test('opens a newer pack the server sealed, and nothing else', () async {
      final vault = await vaultHolding('old');

      final content = await vault.openRelayed(bytesOf('new'));
      expect(content, isNotNull);
      expect((content!['fajr_schedule_30d'] as List).single['is_test'], isTrue);
      expect((content['mosque_roster'] as List).single['short_code'], isNull);

      expect(await vault.openRelayed(bytesOf('old')), isNull, reason: 'not newer');
      expect(await vault.openRelayed(bytesOf('other_mosque')), isNull, reason: 'another mosque');

      final edited = (fixture['new'] as Map).cast<String, dynamic>();
      final ct = base64Decode(edited['ct'] as String)..[3] ^= 1;
      final forged = Uint8List.fromList(utf8.encode(jsonEncode({...edited, 'ct': base64Encode(ct)})));
      expect(await vault.openRelayed(forged), isNull, reason: 'edited bytes');

      final relabelled =
          Uint8List.fromList(utf8.encode(jsonEncode({...edited, 'issued_at_ms': (edited['issued_at_ms'] as int) + 1})));
      expect(await vault.openRelayed(relabelled), isNull, reason: 'the version is signed');

      final outsider = await vaultHolding('old', key: base64Encode(List.filled(32, 7)));
      expect(await outsider.openRelayed(bytesOf('new')), isNull, reason: 'only members hold the key');
    });

    test('a beacon tells members of the same mosque which version is near', () async {
      final holder = await vaultHolding('new');
      final stale = await vaultHolding('old');
      final beacon = (await holder.beaconUuid(slot: slot))!;
      final newSec = (fixture['new']['issued_at_ms'] as int) ~/ 1000;

      expect(beacon, startsWith(MeshPackVault.beaconPrefix));
      expect(await stale.beaconIssuedSec(beacon, slot: slot + 1), newSec);
      expect(await stale.isNewer(newSec), isTrue);
      expect(await holder.isNewer(newSec), isFalse);
      expect(await stale.beaconIssuedSec(beacon, slot: slot + 20), isNull, reason: 'stale slot');

      final otherMosque = await vaultHolding('old', key: base64Encode(List.filled(32, 7)));
      expect(await otherMosque.beaconIssuedSec(beacon, slot: slot), isNull);
    });

    test('a phone holding a pack serves it during the sweep and keeps serving after', () async {
      final platform = _FakeBlePlatform();
      final vault = await vaultHolding('new');
      final mesh = MosqueMeshService(
        _StubTokenService(),
        platform: platform,
        relay: MeshPackRelay(vault: vault, apply: (_) async => fail('nothing to apply')),
      );

      await mesh.runMutualMeshSweep(mosqueId: 7, userId: 1, currentUtcMs: nowMs);

      expect(platform.log, containsAllInOrder(['startPackServer', 'startAdvertising', 'scanAdvertisements']));
      expect(platform.lastBeaconUuid, await vault.beaconUuid(slot: slot));
      expect(platform.served, bytesOf('new'));
      expect(platform.log, isNot(contains('stopAdvertising')), reason: 'lingers for friends who come later');
    });

    test('a stale phone takes a newer pack from a friend during its sweep', () async {
      final holder = await vaultHolding('new');
      final stale = await vaultHolding('old');
      final platform = _FakeBlePlatform(advertisements: [
        ((await holder.beaconUuid(slot: slot))!, -60),
        ('fa1a0007-0000-1103-cbf5-112233445566', -60),
      ])
        ..packsByDevice['device-0'] = bytesOf('new');
      Map<String, dynamic>? applied;
      final mesh = MosqueMeshService(
        _StubTokenService(),
        platform: platform,
        relay: MeshPackRelay(vault: stale, apply: (c) async => applied = c),
      );

      final sightings = await mesh.runMutualMeshSweep(mosqueId: 7, userId: 1, currentUtcMs: nowMs);

      expect(sightings, hasLength(1), reason: 'the beacon is not a presence sighting');
      expect(await mesh.lastRelay, isTrue);
      expect(platform.fetchedFrom, ['device-0']);
      expect((applied!['fajr_schedule_30d'] as List).single['is_test'], isTrue);
      expect((await stale.current())!.issuedAtMs, fixture['new']['issued_at_ms']);
    });

    test('a forged pack is never applied', () async {
      final holder = await vaultHolding('new');
      final stale = await vaultHolding('old');
      final forged = (fixture['new'] as Map).cast<String, dynamic>();
      final sig = base64Decode(forged['sig'] as String)..[0] ^= 1;
      final platform = _FakeBlePlatform(advertisements: [((await holder.beaconUuid(slot: slot))!, -60)])
        ..packsByDevice['device-0'] = Uint8List.fromList(utf8.encode(jsonEncode({...forged, 'sig': base64Encode(sig)})));
      final mesh = MosqueMeshService(
        _StubTokenService(),
        platform: platform,
        relay: MeshPackRelay(vault: stale, apply: (_) async => fail('forged pack applied')),
      );

      await mesh.runMutualMeshSweep(mosqueId: 7, userId: 1, currentUtcMs: nowMs);

      expect(await mesh.lastRelay, isFalse);
      expect((await stale.current())!.issuedAtMs, fixture['old']['issued_at_ms']);
    });

    test('chunks reassemble and refuse a reordered stream', () async {
      final payload = Uint8List.fromList(List.generate(1234, (i) => i % 251));
      expect(await MeshPackChunks.read((i) async => MeshPackChunks.chunk(payload, i)), payload);
      expect(await MeshPackChunks.read((i) async => MeshPackChunks.chunk(payload, i == 1 ? 2 : i)), isNull);
    });
  });
}
