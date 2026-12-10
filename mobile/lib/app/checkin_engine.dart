import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/ai/face_geometry.dart';
import '../core/ai/face_model_spec.dart';
import '../core/api/models.dart';
import '../core/ble/mosque_mesh_service.dart';
import '../core/crypto/ble_token_service.dart';
import '../core/sync/offline_outbox_service.dart';
import '../core/time/offline_clock_service.dart';

enum ProbeOutcome { bluetoothOff, nearby, nobody }

class AssistTarget {
  final int id;
  final String name;
  final String? shortCode;
  final String ageGroup;
  final bool hasBiometric;

  const AssistTarget({required this.id, required this.name, this.shortCode, this.ageGroup = 'child', this.hasBiometric = false});
}

/// Everything the check-in flow does on the device (BLE mesh, door GPS, offline outbox,
/// local face match). The UI depends only on this interface, so it is testable with a fake.
abstract class CheckinEngine {
  /// Turns Bluetooth on if needed and sweeps for nearby Fajr devices (≈4 s).
  Future<ProbeOutcome> probe({required int mosqueId, required int userId});

  /// Adds a sighting obtained from a peer's QR code (fallback when BLE finds nobody).
  void addPeerSighting(CapturedBleSighting sighting);

  Future<void> saveSelfCheckin({required int mosqueId, required int userId, required double liveness});

  Future<void> saveAssisted({
    required int mosqueId,
    required int recorderId,
    required bool asSupervisor,
    required AssistTarget target,
    String? pin,
    FaceCapture? face,
  });

  Future<List<AssistTarget>> searchRoster(String query, {int? excludeId});

  Future<int> pendingCount();

  /// Flushes the outbox whenever connectivity returns; [onSynced] gets the count.
  void startAutoSync(void Function(int synced) onSynced);

  /// Did this phone already record today's Fajr? (offline, per device)
  Future<bool> checkedInToday(int userId);

  /// Null when the live face matches the account owner, otherwise a message.
  Future<String?> validateOwnFace(FaceCapture capture);

  /// Null when the face is NOT the recorder's own face (assisted check-in).
  Future<String?> validatePeerFace(FaceCapture capture);

  Future<void> saveOwnFace(FaceCapture capture);
}

/// Real device implementation over the existing services.
class DeviceCheckinEngine implements CheckinEngine {
  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const _lastDayKey = 'fajr_last_self_checkin_day';
  static const _faceModelKey = 'fajr_self_face_model';

  final BleTokenService crypto;
  final OfflineClockService clock;
  final MosqueMeshService mesh;
  final OfflineOutboxService outbox;

  DoorGpsLock? _gps;
  List<CapturedBleSighting> _sightings = const [];
  bool _usedQr = false;

  DeviceCheckinEngine({required this.crypto, required this.clock, required this.mesh, required this.outbox});

  Future<String> _dayKey() async {
    final now = await clock.currentMonotonicUtcMs();
    return DateTime.fromMillisecondsSinceEpoch(now, isUtc: true).toIso8601String().substring(0, 10);
  }

  @override
  Future<ProbeOutcome> probe({required int mosqueId, required int userId}) async {
    _usedQr = false;
    if (!await mesh.ensureBluetoothEnabled()) return ProbeOutcome.bluetoothOff;

    // Request location permission sequentially after BLE permissions settle:
    // overlapping Android permission dialogs cancel one another and trigger an
    // ArrayIndexOutOfBoundsException inside Geolocator's PermissionManager.
    await clock.ensureLocationPermission();

    final now = await clock.currentMonotonicUtcMs();
    final gpsFuture = clock.captureDoorGpsPreLock().catchError((_) => null);
    final bleFuture = mesh
        .runMutualMeshSweep(mosqueId: mosqueId, userId: userId, currentUtcMs: now)
        .catchError((_) => <CapturedBleSighting>[]);

    _gps = await gpsFuture;
    _sightings = await bleFuture;
    return _sightings.isEmpty ? ProbeOutcome.nobody : ProbeOutcome.nearby;
  }

  @override
  void addPeerSighting(CapturedBleSighting sighting) {
    _sightings = [..._sightings, sighting];
    _usedQr = true;
  }

  @override
  Future<void> saveSelfCheckin({required int mosqueId, required int userId, required double liveness}) async {
    final now = await clock.currentMonotonicUtcMs();
    final day = await _dayKey();
    final gps = _gps;
    final key = 'self_${userId}_$day';
    await outbox.enqueueOutboxPayload(
      idempotencyKey: key,
      payload: {
        'mosque_id': mosqueId,
        'self_checkin': {
          'idempotency_key': key,
          'primary_method': _usedQr ? 'peer_qr' : 'ble_mesh',
          'gps_lat': gps?.latitude ?? 0.0,
          'gps_lng': gps?.longitude ?? 0.0,
          'gps_utc_ms': gps?.gpsSatelliteUtcMs ?? now,
          'monotonic_utc_ms': gps?.monotonicUtcMs ?? now,
          'is_mock_location': gps?.isMockLocation ?? false,
          'self_face_liveness_score': liveness,
        },
        'ble_sightings': _sightings.map((s) => s.toJson()).toList(),
      },
    );
    await _storage.write(key: _lastDayKey, value: '$userId:$day');
  }

  @override
  Future<void> saveAssisted({
    required int mosqueId,
    required int recorderId,
    required bool asSupervisor,
    required AssistTarget target,
    String? pin,
    FaceCapture? face,
  }) async {
    final now = await clock.currentMonotonicUtcMs();
    final day = await _dayKey();
    await outbox.enqueueOutboxPayload(
      idempotencyKey: 'assist_${recorderId}_${target.id}_$day',
      payload: {
        'mosque_id': mosqueId,
        'assisted_checkins': [
          {
            'student_id': target.id,
            'captured_at_utc_ms': now,
            'as_supervisor': asSupervisor,
            if (pin != null && pin.isNotEmpty) 'pin': pin,
            if (face != null) 'face_probe_vector': face.embedding,
            if (face != null) 'face_liveness_score': face.livenessScore,
          },
        ],
      },
    );
  }

  @override
  Future<List<AssistTarget>> searchRoster(String query, {int? excludeId}) async {
    final rows = await outbox.searchOfflineRoster(query);
    return rows
        .where((r) => r.id != excludeId)
        .map((r) => AssistTarget(id: r.id, name: r.name, shortCode: r.shortCode, ageGroup: r.ageGroup, hasBiometric: r.hasBiometric))
        .toList();
  }

  @override
  Future<int> pendingCount() => outbox.pendingOutboxCount();

  @override
  void startAutoSync(void Function(int synced) onSynced) => outbox.startInstantConnectivitySync(onSynced: onSynced);

  @override
  Future<bool> checkedInToday(int userId) async {
    final v = await _storage.read(key: _lastDayKey);
    return v == '$userId:${await _dayKey()}';
  }

  Future<(List<double>?, String?)> _ownFace() async =>
      (await crypto.readSelfFaceCentroid(), await _storage.read(key: _faceModelKey));

  /// Shown when the enrolled face was made by another recognition model: vectors of
  /// different models cannot be compared, so the user must enrol again (once).
  static const reEnrollMessage = 'حدّثنا نظام التعرف على الوجه — أعد تسجيل وجهك مرة واحدة من «حسابي»';

  static bool _comparable(List<double> centroid, String? storedModel, FaceCapture capture) =>
      centroid.length == capture.embedding.length && (storedModel == null || storedModel == capture.modelVersion);

  @override
  Future<String?> validateOwnFace(FaceCapture capture) async {
    final (centroid, model) = await _ownFace();
    if (centroid == null) return null; // no local enrolment yet
    if (!_comparable(centroid, model, capture)) return reEnrollMessage;
    return FaceGeometry.cosine(capture.embedding, centroid) >= FaceModelSpec.of(capture.modelVersion).match
        ? null
        : 'لم يتطابق الوجه مع صاحب الحساب — جرّب إضاءة أوضح وأعد المحاولة';
  }

  @override
  Future<String?> validatePeerFace(FaceCapture capture) async {
    final (centroid, model) = await _ownFace();
    // Without a comparable local enrolment the server still checks the recorder's face.
    if (centroid == null || !_comparable(centroid, model, capture)) return null;
    return FaceGeometry.cosine(capture.embedding, centroid) >= FaceModelSpec.of(capture.modelVersion).duplicate
        ? 'هذا وجهك أنت! وجّه الكاميرا إلى وجه صديقك'
        : null;
  }

  @override
  Future<void> saveOwnFace(FaceCapture capture) async {
    await crypto.saveSelfFaceCentroid(capture.embedding);
    await _storage.write(key: _faceModelKey, value: capture.modelVersion);
  }
}
