import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/ai/face_guard.dart';
import '../core/ai/face_guard_store.dart';
import '../core/ai/face_geometry.dart';
import '../core/ai/face_model_spec.dart';
import '../core/api/models.dart';
export '../core/ai/face_guard.dart' show PeerVerdict, PeerVerdictKind;
import '../core/ble/mosque_mesh_service.dart';
import '../core/crypto/ble_token_service.dart';
import '../core/sync/offline_outbox_service.dart';
import '../core/time/offline_clock_service.dart';

enum ProbeOutcome { bluetoothOff, nearby, nobody }

enum TodayCheckinStatus {
  none,
  savedLocally,
  pendingApproval,
  approved,
  rejected,
}

class TodayCheckinState {
  final TodayCheckinStatus status;
  final String? rejectionReason;

  const TodayCheckinState({
    this.status = TodayCheckinStatus.none,
    this.rejectionReason,
  });

  static const none = TodayCheckinState();
}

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

  /// Last resort when no peer is around (one phone in the mosque): records the check-in on
  /// the door GPS fix alone. Returns false when no location fix could be taken.
  /// The server still enforces geofence, time window, clock drift and mock-location gates.
  Future<bool> prepareGpsOnly();

  Future<void> saveSelfCheckin({required int mosqueId, required int userId, required double liveness});

  Future<void> saveAssisted({
    required int mosqueId,
    required int recorderId,
    required bool asSupervisor,
    required AssistTarget target,
    required FaceCapture face,
  });

  Future<List<AssistTarget>> searchRoster(String query, {int? excludeId});

  Future<int> pendingCount();

  /// Flushes the outbox whenever connectivity returns; [onSynced] receives server decisions.
  void startAutoSync(void Function(OutboxSyncReport report) onSynced);

  /// Did this phone already record today's Fajr? (offline, per device)
  Future<bool> checkedInToday(int userId);

  /// Exact locally-known status for today's Fajr (none / savedLocally / pendingApproval / approved / rejected).
  Future<TodayCheckinState> todayCheckinState(int userId);

  /// Null when the live face matches the account owner, otherwise a message.
  Future<String?> validateOwnFace(FaceCapture capture);

  /// Decides, on the phone and offline, whether [capture] is really [target]'s live face.
  /// Nothing may be saved unless this says verified (or needsCosign for a supervisor).
  Future<PeerVerdict> verifyPeerFace({
    required AssistTarget target,
    required FaceCapture capture,
    required int recorderId,
    required bool asSupervisor,
  });

  Future<void> saveOwnFace(FaceCapture capture);
}

/// Real device implementation over the existing services.
class DeviceCheckinEngine implements CheckinEngine {
  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const _lastDayKey = 'fajr_last_self_checkin_day';
  static const _todayStateKey = 'fajr_today_checkin_state';
  static const _faceModelKey = 'fajr_self_face_model';

  final BleTokenService crypto;
  final OfflineClockService clock;
  final MosqueMeshService mesh;
  final OfflineOutboxService outbox;

  DoorGpsLock? _gps;

  /// A location fix still being taken in the background: the Bluetooth sweep is short, but
  /// indoors a satellite fix can take longer, so it keeps going while the face is scanned.
  Future<DoorGpsLock?>? _pendingGps;
  List<CapturedBleSighting> _sightings = const [];
  bool _usedQr = false;
  bool _usedGpsOnly = false;
  int? _activeUserId;

  DeviceCheckinEngine({required this.crypto, required this.clock, required this.mesh, required this.outbox});

  static Future<void> persistSyncedSelfOutcome({
    required int userId,
    required SyncedSelfCheckinOutcome outcome,
  }) async {
    final statusName = outcome.isApproved
        ? TodayCheckinStatus.approved.name
        : outcome.isRejected
            ? TodayCheckinStatus.rejected.name
            : TodayCheckinStatus.pendingApproval.name;
    try {
      await _storage.write(
        key: _todayStateKey,
        value: jsonEncode({
          'user_id': userId,
          'day': outcome.fajrDate,
          'status': statusName,
          'reason': outcome.rejectionReason,
        }),
      );
    } catch (_) {
      // Ignore secure storage error in background isolate.
    }
  }

  /// Brings the phone's "today" state in line with the server's record. The server is
  /// the source of truth once a check-in has been uploaded: if an admin removed it (for
  /// example purged test check-ins) the phone forgets it too. A check-in still waiting in
  /// the outbox is never discarded.
  static Future<void> reconcileTodayWithServer({
    required int userId,
    required SyncedSelfCheckinOutcome? server,
    required bool hasUnsyncedRecords,
  }) async {
    if (server != null) {
      await persistSyncedSelfOutcome(userId: userId, outcome: server);
      return;
    }
    try {
      final raw = await _storage.read(key: _todayStateKey);
      if (raw == null) return;
      final j = (jsonDecode(raw) as Map).cast<String, dynamic>();
      if ((j['user_id'] as num?)?.toInt() != userId) return;
      final unsynced = j['status'] == TodayCheckinStatus.savedLocally.name && hasUnsyncedRecords;
      if (unsynced) return;
      await _storage.delete(key: _todayStateKey);
      await _storage.delete(key: _lastDayKey);
    } catch (_) {
      // Leave the local state as it is if storage is unavailable.
    }
  }

  Future<String> _dayKey() async {
    final now = await clock.currentMonotonicUtcMs();
    return DateTime.fromMillisecondsSinceEpoch(now, isUtc: true).toIso8601String().substring(0, 10);
  }

  @override
  Future<ProbeOutcome> probe({required int mosqueId, required int userId}) async {
    _usedQr = false;
    _usedGpsOnly = false;
    if (!await mesh.ensureBluetoothEnabled()) return ProbeOutcome.bluetoothOff;

    // Request location permission sequentially after BLE permissions settle:
    // overlapping Android permission dialogs cancel one another and trigger an
    // ArrayIndexOutOfBoundsException inside Geolocator's PermissionManager.
    await clock.ensureLocationPermission();

    final now = await clock.currentMonotonicUtcMs();
    _gps = null;
    final gpsFuture = clock
        .captureDoorGpsPreLock(timeout: const Duration(seconds: 20))
        .then<DoorGpsLock?>((g) => freshFix(g))
        .catchError((_) => null);
    _pendingGps = gpsFuture;
    gpsFuture.then((g) {
      if (identical(_pendingGps, gpsFuture) && g != null) _gps = g;
    });
    _sightings = await mesh
        .runMutualMeshSweep(mosqueId: mosqueId, userId: userId, currentUtcMs: now)
        .catchError((_) => <CapturedBleSighting>[]);
    return _sightings.isEmpty ? ProbeOutcome.nobody : ProbeOutcome.nearby;
  }

  /// A fix is only evidence when it was taken now. A cached "last known" position may come
  /// from home or from yesterday: the server would read it as "outside the mosque" (or its
  /// old timestamp as clock tampering), so it is dropped instead of being sent.
  static DoorGpsLock? freshFix(DoorGpsLock? g) {
    if (g == null) return null;
    if (g.latitude == 0 && g.longitude == 0) return null;
    if ((g.gpsSatelliteUtcMs - g.monotonicUtcMs).abs() > 120000) return null;
    return g;
  }

  @override
  void addPeerSighting(CapturedBleSighting sighting) {
    _sightings = [..._sightings, sighting];
    _usedQr = true;
    _usedGpsOnly = false;
  }

  @override
  Future<bool> prepareGpsOnly() async {
    if (!await clock.ensureLocationPermission()) return false;
    // Indoors before dawn a satellite fix can take a while: wait longer than the BLE path.
    final gps = freshFix(await clock.captureDoorGpsPreLock(timeout: const Duration(seconds: 15)).catchError((_) => null));
    if (gps == null) return false;
    _pendingGps = null;
    _gps = gps;
    _usedGpsOnly = true;
    return true;
  }

  @override
  Future<void> saveSelfCheckin({required int mosqueId, required int userId, required double liveness}) async {
    _activeUserId = userId;
    final now = await clock.currentMonotonicUtcMs();
    final day = await _dayKey();
    // Give a fix still being taken a few more seconds; without one, no location is sent at all.
    var gps = _gps;
    if (gps == null && _pendingGps != null) {
      gps = await _pendingGps!.timeout(const Duration(seconds: 5), onTimeout: () => null);
    }
    gps = freshFix(gps);
    final key = 'self_${userId}_$day';
    // Persist local pending state BEFORE enqueueing so an immediate online flush can
    // promote it to approved/pendingApproval/rejected without getting overwritten.
    await _storage.write(key: _lastDayKey, value: '$userId:$day');
    await _storage.write(
      key: _todayStateKey,
      value: jsonEncode({
        'user_id': userId,
        'day': day,
        'status': TodayCheckinStatus.savedLocally.name,
        'reason': null,
      }),
    );
    await outbox.enqueueOutboxPayload(
      idempotencyKey: key,
      payload: {
        'mosque_id': mosqueId,
        'self_checkin': {
          'idempotency_key': key,
          'primary_method': _usedQr
              ? 'peer_qr'
              : (_usedGpsOnly && _sightings.isEmpty)
                  ? 'gps_only'
                  : 'ble_mesh',
          'gps_lat': gps?.latitude,
          'gps_lng': gps?.longitude,
          'gps_utc_ms': gps?.gpsSatelliteUtcMs ?? now,
          'monotonic_utc_ms': gps?.monotonicUtcMs ?? now,
          'is_mock_location': gps?.isMockLocation ?? false,
          'self_face_liveness_score': liveness,
        },
        'ble_sightings': _sightings.map((s) => s.toJson()).toList(),
      },
    );
  }

  @override
  Future<void> saveAssisted({
    required int mosqueId,
    required int recorderId,
    required bool asSupervisor,
    required AssistTarget target,
    required FaceCapture face,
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
            'face_probe_vector': face.embedding,
            'face_liveness_score': face.livenessScore,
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
  void startAutoSync(void Function(OutboxSyncReport report) onSynced) => outbox.startInstantConnectivitySync(
        onSyncedReport: (report) async {
          if (report.selfOutcome != null && _activeUserId != null) {
            await persistSyncedSelfOutcome(userId: _activeUserId!, outcome: report.selfOutcome!);
          }
          onSynced(report);
        },
      );

  @override
  Future<bool> checkedInToday(int userId) async {
    final state = await todayCheckinState(userId);
    return state.status != TodayCheckinStatus.none && state.status != TodayCheckinStatus.rejected;
  }

  @override
  Future<TodayCheckinState> todayCheckinState(int userId) async {
    _activeUserId = userId;
    final day = await _dayKey();
    try {
      final raw = await _storage.read(key: _todayStateKey);
      if (raw != null) {
        final j = (jsonDecode(raw) as Map).cast<String, dynamic>();
        if ((j['user_id'] as num?)?.toInt() == userId && j['day'] == day) {
          final statusName = j['status'] as String?;
          final status = TodayCheckinStatus.values.firstWhere(
            (s) => s.name == statusName,
            orElse: () => TodayCheckinStatus.none,
          );
          return TodayCheckinState(
            status: status,
            rejectionReason: j['reason'] as String?,
          );
        }
      }
    } catch (_) {
      // Fall through to legacy day marker.
    }
    final legacy = await _storage.read(key: _lastDayKey);
    if (legacy == '$userId:$day') {
      return const TodayCheckinState(status: TodayCheckinStatus.savedLocally);
    }
    return TodayCheckinState.none;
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
  Future<PeerVerdict> verifyPeerFace({
    required AssistTarget target,
    required FaceCapture capture,
    required int recorderId,
    required bool asSupervisor,
  }) async {
    final (centroid, model) = await _ownFace();
    final own = centroid != null && _comparable(centroid, model, capture) ? centroid : null;
    return PeerFaceVerifier.verify(
      pack: await FaceGuardStore.load(),
      nowUtcMs: await clock.currentMonotonicUtcMs(),
      targetId: target.id,
      targetName: target.name,
      recorderId: recorderId,
      asSupervisor: asSupervisor,
      probe: capture.embedding,
      liveness: capture.livenessScore,
      probeModel: capture.modelVersion,
      ownLocalCentroid: own,
    );
  }

  @override
  Future<void> saveOwnFace(FaceCapture capture) async {
    await crypto.saveSelfFaceCentroid(capture.embedding);
    await _storage.write(key: _faceModelKey, value: capture.modelVersion);
  }
}
