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
import '../core/location/mosque_fence.dart';
import '../core/sync/offline_outbox_service.dart';
import '../core/time/offline_clock_service.dart';

enum ProbeOutcome { gps, bluetoothOff, nearby, nobody }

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

  const AssistTarget(
      {required this.id, required this.name, this.shortCode, this.ageGroup = 'child', this.hasBiometric = false});
}

/// Everything the check-in flow does on the device (BLE mesh, door GPS, offline outbox,
/// local face match). The UI depends only on this interface, so it is testable with a fake.
abstract class CheckinEngine {
  /// Turns Bluetooth on if needed and sweeps for nearby Fajr devices (≈4 s).
  Future<ProbeOutcome> probe({required int mosqueId, required int userId});

  /// Wait for local evidence before opening the face camera, including on QR/BLE.
  Future<void> prepareForFace({
    required int mosqueId,
    required int userId,
    required FajrDayWindow window,
    CapturedBleSighting? qr,
  });

  Future<int> nowUtcMs();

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

  Future<void> saveOwnFace(FaceCapture capture, {required int userId});
}

/// Real device implementation over the existing services.
class DeviceCheckinEngine implements CheckinEngine {
  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const _lastDayKey = 'fajr_last_self_checkin_day';
  static const _todayStateKey = 'fajr_today_checkin_state';

  final BleTokenService crypto;
  final OfflineClockService clock;
  final MosqueMeshService mesh;
  final OfflineOutboxService outbox;

  int _run = 0;
  int? _activeUserId;
  int? _mosqueId;
  Future<DoorGpsLock?>? _pendingGps;
  bool? _permission;
  List<CapturedBleSighting> _sightings = const [];
  ({FajrDayWindow window, DoorGpsLock? gps, String method})? _ready;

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
      final raw = await _storage.read(key: _todayStateKey);
      if (raw != null) {
        final previous = jsonDecode(raw);
        if (previous is Map &&
            previous['user_id'] == userId &&
            previous['day'] is String &&
            (previous['day'] as String).compareTo(outcome.fajrDate) > 0) return;
      }
    } catch (_) {
      // A broken marker may be safely replaced by a server receipt.
    }
    try {
      await _storage.write(
        key: _todayStateKey,
        value: jsonEncode({
          'user_id': userId,
          'day': outcome.fajrDate,
          'campaign_id': outcome.campaignId,
          'is_test': outcome.isTest,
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

  @override
  Future<int> nowUtcMs() => clock.currentMonotonicUtcMs();

  Future<String> _dayKey() async {
    final now = await nowUtcMs();
    final offset = int.tryParse(await _storage.read(key: 'fajr_mosque_offset_minutes') ?? '') ?? 0;
    return DateTime.fromMillisecondsSinceEpoch(now, isUtc: true)
        .add(Duration(minutes: offset))
        .toIso8601String()
        .substring(0, 10);
  }

  int _begin(int mosqueId, int userId) {
    _activeUserId = userId;
    _mosqueId = mosqueId;
    _pendingGps = null;
    _sightings = const [];
    _permission = null;
    _ready = null;
    return ++_run;
  }

  Future<DoorGpsLock?> _locate() => clock.captureDoorGpsPreLock(timeout: const Duration(seconds: 15)).catchError((_) => null);

  @override
  Future<ProbeOutcome> probe({required int mosqueId, required int userId}) async {
    final run = _begin(mosqueId, userId);
    if (!await clock.ensureLocationPermission()) throw CheckinFailure.denied;
    if (!await clock.hasPreciseLocation()) throw CheckinFailure.approximate;
    if (run != _run) throw CheckinFailure.interrupted;
    _permission = true;
    final gps = await (_pendingGps = _locate());
    if (run != _run) throw CheckinFailure.interrupted;
    if (gps?.isMockLocation == true) throw CheckinFailure.simulated;
    final fence = gps == null ? null : await MosqueFence.load(mosqueId);
    if (gps != null && fence == null) throw CheckinFailure.missingMosque;
    final precise =
        gps != null && fence != null && fence.isPrecise(gps.accuracyM);
    final now = await nowUtcMs();
    if (run != _run) throw CheckinFailure.interrupted;
    final nearby = mesh.recentSightings(mosqueId, userId, now);
    if (!await mesh.ensureBluetoothEnabled().catchError((_) => false)) return ProbeOutcome.bluetoothOff;
    final scan = mesh
        .runMutualMeshSweep(mosqueId: mosqueId, userId: userId, currentUtcMs: now)
        .catchError((_) => <CapturedBleSighting>[]);
    // Advertise for other phones while a precise fix can proceed immediately.
    if (precise) return ProbeOutcome.gps;
    final sightings = nearby.isNotEmpty ? nearby : await scan;
    if (run != _run) throw CheckinFailure.interrupted;
    _sightings = sightings;
    return sightings.isEmpty ? ProbeOutcome.nobody : ProbeOutcome.nearby;
  }

  Future<FajrDayWindow?> _window(String day) async {
    final schedule = jsonDecode(await _storage.read(key: 'fajr_schedule_json') ?? '[]') as List;
    for (final item in schedule) {
      if (item['fajr_date'] == day) return FajrDayWindow.fromJson(item as Map<String, dynamic>);
    }
    return null;
  }

  Future<void> _validateLocation(int mosqueId, FajrDayWindow window, DoorGpsLock? gps, String method) async {
    final now = await nowUtcMs();
    if (now < window.adhanUtcMs || now > window.windowClosesUtcMs) throw CheckinFailure.closed;
    // The quorum protocol permits a mutual sighting when indoor GPS is absent.
    // Once a fix exists, no method can discard contradictory evidence.
    if (gps == null) {
      if (method == 'gps_only') throw CheckinFailure.missing;
      return;
    }
    final fence = await MosqueFence.load(mosqueId);
    if (fence == null) throw CheckinFailure.missingMosque;
    fence.check(gps, now, window);
  }

  @override
  Future<void> prepareForFace({
    required int mosqueId,
    required int userId,
    required FajrDayWindow window,
    CapturedBleSighting? qr,
  }) async {
    if (qr != null) {
      _begin(mosqueId, userId);
      _sightings = [qr];
    }
    final run = _run;
    if (mosqueId != _mosqueId || userId != _activeUserId) throw CheckinFailure.interrupted;
    var method = qr != null
        ? 'peer_qr'
        : _sightings.isEmpty
            ? 'gps_only'
            : 'ble_mesh';
    final allowed = _permission ?? await clock.ensureLocationPermission();
    if (!allowed) throw CheckinFailure.denied;
    var gps = await (_pendingGps ?? _locate());
    if (gps?.isMockLocation == true) throw CheckinFailure.simulated;
    if (gps != null && method != 'gps_only') {
      final fence = await MosqueFence.load(mosqueId);
      if (fence == null) throw CheckinFailure.missingMosque;
      // A usable fix plus the face scan is sufficient on its own: never trade it for
      // nearby-device evidence, which leaves a student praying alone waiting forever.
      if (fence.isPrecise(gps.accuracyM)) {
        method = 'gps_only';
      } else {
        if (fence.distanceM(gps.latitude, gps.longitude) > fence.radiusM + gps.accuracyM.clamp(0, 120))
          throw CheckinFailure.outside;
        gps = null;
      }
    }
    await _validateLocation(mosqueId, window, gps, method);
    if (run != _run) throw CheckinFailure.interrupted;
    _ready = (window: window, gps: gps, method: method);
  }

  @override
  Future<void> saveSelfCheckin({required int mosqueId, required int userId, required double liveness}) async {
    final ready = _ready;
    final run = _run;
    if (ready == null || userId != _activeUserId || mosqueId != _mosqueId) throw CheckinFailure.interrupted;
    _ready = null;
    if (!liveness.isFinite || liveness < 0.65 || liveness > 1) throw CheckinFailure.invalidFace;
    final gps = ready.gps;
    final now = await nowUtcMs();
    await _validateLocation(mosqueId, ready.window, gps, ready.method);
    if (run != _run) throw CheckinFailure.interrupted;
    final day = ready.window.recordDay;
    final key = 'self_${userId}_$day';
    // The SQLite row is the durable local receipt, including after process death.
    await outbox.enqueueOutboxPayload(
      idempotencyKey: key,
      payload: {
        'mosque_id': mosqueId,
        ...ready.window.proof,
        'self_checkin': {
          'captured_at_utc_ms': now,
          'gps_accuracy_m': gps?.accuracyM,
          'idempotency_key': key,
          'primary_method': ready.method,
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
    final window = await _window(await _dayKey());
    if (window == null) throw CheckinFailure.closed;
    if (!await checkedInToday(recorderId)) throw CheckinFailure.presence;
    final gps = await _locate();
    await _validateLocation(mosqueId, window, gps, 'gps_only');
    final now = await clock.currentMonotonicUtcMs();
    final day = window.recordDay;
    await outbox.enqueueOutboxPayload(
      idempotencyKey: 'assist_${recorderId}_${target.id}_$day',
      payload: {
        'mosque_id': mosqueId,
        ...window.proof,
        'assisted_checkins': [
          {
            'student_id': target.id,
            'captured_at_utc_ms': now,
            'as_supervisor': asSupervisor,
            'gps_lat': gps!.latitude,
            'gps_lng': gps.longitude,
            'gps_accuracy_m': gps.accuracyM,
            'gps_utc_ms': gps.gpsSatelliteUtcMs,
            'is_mock_location': gps.isMockLocation,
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
        .map((r) =>
            AssistTarget(id: r.id, name: r.name, shortCode: r.shortCode, ageGroup: r.ageGroup, hasBiometric: r.hasBiometric))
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
    if (state.status == TodayCheckinStatus.approved) return true;
    if (state.status != TodayCheckinStatus.savedLocally) return false;
    final day = await _dayKey();
    final window = await _window(day);
    return outbox.hasQueuedLocationProof(userId, window?.recordDay ?? day);
  }

  @override
  Future<TodayCheckinState> todayCheckinState(int userId) async {
    _activeUserId = userId;
    final day = await _dayKey();
    final window = await _window(day);
    if (await outbox.hasPendingSelf(userId, window?.recordDay ?? day) ||
        (window?.campaignId != null && !window!.isTest && await outbox.hasPendingSelf(userId, day))) {
      return const TodayCheckinState(status: TodayCheckinStatus.savedLocally);
    }
    try {
      final raw = await _storage.read(key: _todayStateKey);
      if (raw != null) {
        final j = (jsonDecode(raw) as Map).cast<String, dynamic>();
        if ((j['user_id'] as num?)?.toInt() == userId &&
            j['day'] == day &&
            (window == null ||
                ((j['is_test'] == true) == window.isTest &&
                    (j['campaign_id'] == null || j['campaign_id'] == window.campaignId)))) {
          final statusName = j['status'] as String?;
          final status = TodayCheckinStatus.values.firstWhere(
            (s) => s.name == statusName,
            orElse: () => TodayCheckinStatus.none,
          );
          if (status == TodayCheckinStatus.savedLocally) return TodayCheckinState.none;
          return TodayCheckinState(
            status: status,
            rejectionReason: j['reason'] as String?,
          );
        }
      }
    } catch (_) {
      // A stale marker is not a receipt. Pending records were checked above.
    }
    final rejected = await outbox.lastSelfRejection(userId, window?.recordDay ?? day);
    if (rejected != null) return TodayCheckinState(status: TodayCheckinStatus.rejected, rejectionReason: rejected);
    return TodayCheckinState.none;
  }

  Future<(List<double>?, String?)> _ownFace() => crypto.readSelfFaceCentroid(_activeUserId);

  /// Shown when the enrolled face was made by another recognition model: vectors of
  /// different models cannot be compared, so the user must enrol again (once).
  static const reEnrollMessage = 'حدّثنا نظام التعرف على الوجه — أعد تسجيل وجهك مرة واحدة من «حسابي»';

  static bool _comparable(List<double> centroid, String? storedModel, FaceCapture capture) =>
      centroid.length == capture.embedding.length && (storedModel == null || storedModel == capture.modelVersion);

  @override
  Future<String?> validateOwnFace(FaceCapture capture) async {
    final owner = _activeUserId;
    final (centroid, model) = await _ownFace();
    if (!capture.livenessScore.isFinite || capture.livenessScore < 0.65) return CheckinFailure.invalidFace.message;
    if (centroid == null) {
      // PIN/passkey sign-in on a new device has no raw reference. Match the
      // account's own protected template before trusting a local reference.
      final pack = await FaceGuardStore.load();
      final own = owner == null ? null : pack?.templateOf(owner);
      if (pack == null ||
          own == null ||
          !pack.isValidAt(await nowUtcMs()) ||
          !_comparable(own.vector, own.modelVersion, capture)) {
        return 'سجّل وجهك من «حسابي» أولًا.';
      }
      final transformed = await FaceGuardTransform.apply(pack.key, capture.embedding);
      if (FaceGeometry.cosine(transformed, own.vector) >= FaceModelSpec.of(capture.modelVersion).match) {
        if (owner == null || owner != _activeUserId) return CheckinFailure.interrupted.message;
        await saveOwnFace(capture, userId: owner);
        return null;
      }
      return 'لم يتطابق الوجه مع صاحب الحساب';
    }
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
      serverCanVerify: target.hasBiometric,
      probe: capture.embedding,
      liveness: capture.livenessScore,
      probeModel: capture.modelVersion,
      ownLocalCentroid: own,
    );
  }

  @override
  Future<void> saveOwnFace(FaceCapture capture, {required int userId}) async {
    await crypto.saveSelfFaceCentroid(userId, capture.embedding, capture.modelVersion);
  }
}
