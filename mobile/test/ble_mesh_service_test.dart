import 'package:fajr_mobile/app/checkin_engine.dart';
import 'package:fajr_mobile/core/ble/mosque_mesh_service.dart';
import 'package:fajr_mobile/core/crypto/ble_token_service.dart';
import 'package:fajr_mobile/core/sync/offline_outbox_service.dart';
import 'package:fajr_mobile/core/time/offline_clock_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubTokenService extends BleTokenService {
  static const defaultSeed =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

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

  @override
  Future<bool> startAdvertising(String serviceUuid) async {
    log.add('startAdvertising');
    lastAdvertisedUuid = serviceUuid;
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
    required void Function(String uuid, int rssi) onAdvertisement,
  }) async {
    log.add('scanAdvertisements');
    for (final (uuid, rssi) in advertisements) {
      onAdvertisement(uuid, rssi);
    }
    if (throwOnScan) throw StateError('scan failed');
  }
}

class _FakeClock extends OfflineClockService {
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
          ('FA1A0001-0000-0099-0000-AABBCCDDEEFF', -62),
          ('fa1a0001-0000-0098-0000-112233445566', -95), // too far (< -80 dBm)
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
      expect(sightings.single.ephemeralUuid, 'fa1a0001-0000-0099-0000-aabbccddeeff');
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
          ('fa1a0001-0000-0011-0000-112233445566', -65),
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
      expect(sightings.single.ephemeralUuid, 'fa1a0001-0000-0011-0000-112233445566');
    });

    test('still scans cleanly and skips stopAdvertising when peripheral advertising is unsupported', () async {
      final crypto = _StubTokenService();
      final platform = _FakeBlePlatform(
        advertiseSucceeds: false,
        advertisements: const [('fa1a0001-0000-0022-0000-112233445566', -70)],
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
        advertisements: const [('fa1a0001-0000-0011-0000-112233445566', -60)],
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
      expect(locPermIdx, greaterThan(blePermIdx));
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
      expect(log, isNot(contains('ensureLocationPermission')));
      expect(log, isNot(contains('scanAdvertisements')));
    });
  });
}
