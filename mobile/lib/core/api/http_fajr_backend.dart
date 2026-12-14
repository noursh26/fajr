import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../ai/face_guard.dart';
import '../ai/face_guard_store.dart';
import '../../app/checkin_engine.dart';
import '../crypto/ble_token_service.dart';
import '../location/mosque_fence.dart';
import '../mesh/mesh_pack_vault.dart';
import '../sync/offline_outbox_service.dart';
import '../time/offline_clock_service.dart';
import 'fajr_backend.dart';
import 'models.dart';

/// Production backend: Laravel `/api/v1` over Dio, with hardware Ed25519 device binding,
/// the daily offline pack (30-day Fajr schedule, mosque roster, BLE seed) and secure session storage.
class HttpFajrBackend implements FajrBackend {
  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const _sessionKey = 'fajr_session_json';
  static const _deviceUidKey = 'fajr_device_uid';
  static const _scheduleKey = 'fajr_schedule_json';

  final Dio _dio;
  final BleTokenService _crypto;
  final OfflineClockService _clock;
  final OfflineOutboxService _outbox;
  final MeshPackVault? _meshVault;
  UserSession? _session;

  HttpFajrBackend({
    required String apiBaseUrl,
    required BleTokenService crypto,
    required OfflineClockService clock,
    required OfflineOutboxService outbox,
    MeshPackVault? meshVault,
    Dio? dio,
  })  : _crypto = crypto,
        _meshVault = meshVault,
        _clock = clock,
        _outbox = outbox,
        _dio = dio ??
            Dio(BaseOptions(
              baseUrl: apiBaseUrl,
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
              headers: const {'Accept': 'application/json', 'Content-Type': 'application/json'},
            ));

  String get _platform {
    if (kIsWeb) return 'android';
    return Platform.isIOS ? 'ios' : 'android';
  }

  void _setToken(String token, int userId) {
    _dio.options.headers['Authorization'] = 'Bearer $token';
    _outbox.setAuthToken(token, userId: userId);
  }

  Future<String> _deviceUid() async {
    final existing = await _storage.read(key: _deviceUidKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final uid = 'dev_${DateTime.now().microsecondsSinceEpoch}';
    await _storage.write(key: _deviceUidKey, value: uid);
    return uid;
  }

  Future<Map<String, dynamic>> _deviceBinding() async => {
        'device_uid': await _deviceUid(),
        'platform': _platform,
        'sig_alg': 'ed25519',
        'public_key_ed25519': await _crypto.getPublicKeyEd25519Base64(),
      };

  /// Runs a request and converts server/network errors to a friendly [BackendException].
  Future<T> _guard<T>(Future<T> Function() run, {String fallback = 'تعذّر الاتصال بالخادم — تحقق من الإنترنت وحاول مجدداً.'}) async {
    try {
      return await run();
    } on BackendException {
      rethrow;
    } on DioException catch (e) {
      final body = e.response?.data;
      if (body is Map) {
        final errors = body['errors'];
        String? msg = body['message'] as String?;
        if (errors is Map && errors.isNotEmpty) {
          final first = errors.values.first;
          if (first is List && first.isNotEmpty) msg = '${first.first}';
        }
        if (msg != null && msg.isNotEmpty) {
          throw BackendException(msg, code: body['code'] as String?, status: e.response?.statusCode);
        }
      }
      throw BackendException(fallback, status: e.response?.statusCode);
    } catch (_) {
      throw BackendException(fallback);
    }
  }

  /// Common post-auth handling: store token, BLE seed, clock anchor, offline pack → session.
  Future<UserSession> _completeAuth(Map<String, dynamic> data, {FaceCapture? ownFace}) async {
    final token = data['token'] as String;
    final user = (data['user'] as Map).cast<String, dynamic>();
    _setToken(token, (user['id'] as num).toInt());

    if (data['ble_ephemeral_seed'] is String) await _crypto.saveBleSeed(data['ble_ephemeral_seed'] as String);
    if (data['server_utc_ms'] is num) await _clock.anchorToServerUtc((data['server_utc_ms'] as num).toInt());
    if (ownFace != null) {
      await _crypto.saveSelfFaceCentroid((user['id'] as num).toInt(), ownFace.embedding, ownFace.modelVersion);
    }

    var session = UserSession(
      token: token,
      userId: (user['id'] as num).toInt(),
      name: user['name'] as String? ?? '',
      username: user['username'] as String? ?? '',
      role: user['role'] as String? ?? 'student',
      mosqueId: (user['mosque_id'] as num?)?.toInt() ?? 1,
      mosqueName: data['mosque_name'] as String? ?? 'المسجد',
      trustScore: (user['trust_score'] as num?)?.toDouble() ?? 0.1,
      isAbsoluteTrusted: user['is_absolute_trusted'] == true,
      currentStreak: 0,
      totalPoints: 0,
    );
    _session = session;
    try {
      session = await refreshSession(session);
    } catch (_) {
      // Offline pack can be fetched later; the account itself is ready.
    }
    await _persist(session);
    return session;
  }

  Future<void> _persist(UserSession s) async {
    _session = s;
    await _storage.write(key: _sessionKey, value: jsonEncode(s.toJson()));
  }

  @override
  Future<List<MosqueOption>> fetchMosques() => _guard(() async {
        final res = await _dio.get('/auth/mosques');
        final list = (res.data as Map)['mosques'] as List? ?? const [];
        return list.map((e) => MosqueOption.fromJson((e as Map).cast<String, dynamic>())).toList();
      }, fallback: 'تعذّر تحميل قائمة المساجد — تحقق من الإنترنت.');

  @override
  Future<String> suggestUsername(String name) => _guard(() async {
        final res = await _dio.get('/auth/username-suggestion', queryParameters: {'name': name});
        return (res.data as Map)['username'] as String;
      });

  @override
  Future<UserSession> register(RegistrationRequest r) => _guard(() async {
        final res = await _dio.post('/auth/register', data: {
          'name': r.name.trim(),
          if (r.username != null && r.username!.isNotEmpty) 'username': r.username,
          'pin': r.pin,
          'mosque_id': r.mosqueId,
          'age_group': r.ageGroup,
          if (r.isMinor) 'guardian_name': r.guardianName?.trim(),
          if (r.guardianPhone != null && r.guardianPhone!.trim().isNotEmpty) 'guardian_phone': r.guardianPhone!.trim(),
          if (r.guardianFace != null) 'guardian_face_embedding': r.guardianFace!.embedding,
          if (r.guardianFace != null) 'guardian_liveness_score': r.guardianFace!.livenessScore,
          ...await _deviceBinding(),
          'face_embedding': r.face.embedding,
          'liveness_score': r.face.livenessScore,
          'biometric_consent': true,
          'model_version': r.face.modelVersion,
        });
        return _completeAuth((res.data as Map).cast<String, dynamic>(), ownFace: r.face);
      }, fallback: 'تعذّر إنشاء الحساب حالياً — تحقق من اتصالك وحاول مرة أخرى.');

  @override
  Future<UserSession> loginWithPin({required String identifier, required String pin}) => _guard(() async {
        final res = await _dio.post('/auth/login', data: {
          'identifier': identifier.trim().toLowerCase(),
          'pin': pin,
          ...await _deviceBinding(),
        });
        return _completeAuth((res.data as Map).cast<String, dynamic>());
      });

  @override
  Future<UserSession> loginWithFace({required FaceCapture face, required String pin}) => _guard(() async {
        final res = await _dio.post('/auth/face-login', data: {
          'face_embedding': face.embedding,
          'liveness_score': face.livenessScore,
          'model_version': face.modelVersion,
          'pin': pin,
          ...await _deviceBinding(),
        });
        return _completeAuth((res.data as Map).cast<String, dynamic>(), ownFace: face);
      });

  @override
  Future<UserSession?> restoreSession() async {
    try {
      final raw = await _storage.read(key: _sessionKey);
      if (raw == null) return null;
      final s = UserSession.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
      _session = s;
      _setToken(s.token, s.userId);
      return s;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<UserSession> refreshSession(UserSession session) => _guard(() async {
        void ensureCurrent() {
          if (_session?.token != session.token) throw const BackendException('انتهت الجلسة.');
        }
        ensureCurrent();
        final res = await _dio.get('/bootstrap/offline-pack');
        final data = (res.data as Map).cast<String, dynamic>();

        ensureCurrent();
        final mosque = data['mosque'];
        if (mosque is! Map || mosque['id'] != session.mosqueId) {
          throw const BackendException('تغيّر المسجد. سجّل الدخول مجددًا لتحديث بياناتك.');
        }
        await MosqueFence.cache(mosque, session.mosqueId);
        if (mosque['utc_offset_minutes'] is int) {
          await _storage.write(key: 'fajr_mosque_offset_minutes', value: '${mosque['utc_offset_minutes']}');
        }
        if (data['server_utc_ms'] is num) await _clock.anchorToServerUtc((data['server_utc_ms'] as num).toInt());
        if (data['ble_ephemeral_seed'] is String) await _crypto.saveBleSeed(data['ble_ephemeral_seed'] as String);

        final roster = (data['mosque_roster'] as List? ?? const [])
            .map((e) => OfflineRosterStudent.fromJson((e as Map).cast<String, dynamic>()))
            .toList();
        ensureCurrent();
        await _outbox.cacheMosqueRoster(roster);
        ensureCurrent();
        if (data['face_guard'] is Map) {
          try {
            await FaceGuardStore.save(FaceGuardPack.fromJson((data['face_guard'] as Map).cast<String, dynamic>()));
          } catch (_) {
            // Without a fresh pack the phone refuses friend check-ins it cannot verify.
          }
        }
        ensureCurrent();
        if (data['fajr_schedule_30d'] is List) {
          await _storage.write(key: _scheduleKey, value: jsonEncode(data['fajr_schedule_30d']));
        }

        if (data['mesh'] is Map) {
          await _meshVault?.saveFromServer((data['mesh'] as Map).cast<String, dynamic>());
        }

        if (data.containsKey('today_checkin')) {
          final t = data['today_checkin'];
          await DeviceCheckinEngine.reconcileTodayWithServer(
            userId: session.userId,
            server: t is Map
                ? SyncedSelfCheckinOutcome(
                    fajrDate: '${t['fajr_date']}',
                    status: '${t['status']}',
                    rejectionReason: t['rejection_reason'] as String?,
                  )
                : null,
            hasUnsyncedRecords: await _outbox.pendingOutboxCount() > 0,
          );
        }

        final streak = ((data['user_trust'] as Map?)?['streak'] as Map?) ?? const {};
        final updated = session.copyWith(
          mosqueName: (data['mosque'] as Map?)?['name'] as String? ?? session.mosqueName,
          currentStreak: (streak['current_streak'] as num?)?.toInt() ?? session.currentStreak,
          totalPoints: (streak['total_points'] as num?)?.toInt() ?? session.totalPoints,
        );
        ensureCurrent();
        await _persist(updated);
        return updated;
      });

  /// Applies a mosque pack a friend's phone relayed over Bluetooth, after the vault has
  /// verified the server's signature and decrypted it: the schedule (a test window, a
  /// changed iqamah) and the roster. The clock is never taken from a relayed pack.
  Future<void> applyRelayedPack(Map<String, dynamic> content) async {
    final session = _session;
    final mosque = content['mosque'];
    if (session == null || mosque is! Map || mosque['id'] != session.mosqueId) return;
    if (mosque.containsKey('latitude')) await MosqueFence.cache(mosque, session.mosqueId);
    if (mosque['utc_offset_minutes'] is int) {
      await _storage.write(key: 'fajr_mosque_offset_minutes', value: '${mosque['utc_offset_minutes']}');
    }
    if (_session?.token != session.token) return;
    if (content['fajr_schedule_30d'] is List) {
      await _storage.write(key: _scheduleKey, value: jsonEncode(content['fajr_schedule_30d']));
    }
    if (content['mosque_roster'] is List) {
      await _outbox.mergeRelayedRoster((content['mosque_roster'] as List)
          .map((e) => OfflineRosterStudent.fromJson((e as Map).cast<String, dynamic>()))
          .toList());
    }
  }

  @override
  Future<List<FajrDayWindow>> cachedSchedule() async {
    try {
      final raw = await _storage.read(key: _scheduleKey);
      if (raw == null) return const [];
      return (jsonDecode(raw) as List)
          .map((e) => FajrDayWindow.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _revoke(String token) async {
    try {
      await _dio.post('/auth/logout', options: Options(headers: {'Authorization': 'Bearer $token'}));
    } catch (_) {
      // Offline logout must still remove access on this phone.
    }
  }

  @override
  Future<void> logout() async {
    final token = _session?.token;
    if (token != null) unawaited(_revoke(token));
    await _clearSession();
  }

  Future<void> _clearSession({int? deletedOwner}) async {
    _session = null;
    _dio.options.headers.remove('Authorization');
    _outbox.clearAuthToken();
    await Future.wait([
      for (final key in [_sessionKey, _scheduleKey, 'fajr_mosque_offset_minutes',
        'fajr_today_checkin_state', 'fajr_last_self_checkin_day',
        for (final section in _sections) 'fajr_last_$section']) _storage.delete(key: key),
      MosqueFence.clear(),
      _crypto.clearAccountData(),
      _outbox.clearLocalData(deletedOwner: deletedOwner),
      FaceGuardStore.clear(),
      if (_meshVault != null) _meshVault.clear(),
    ]);
  }

  @override
  Future<void> deleteAccount() => _guard(() async {
        final owner = _session?.userId;
        await _dio.delete('/account');
        // Keep the device key needed to recover other accounts' pending uploads.
        await _clearSession(deletedOwner: owner);
      });

  // ------------------------------------------------------------------ passkeys

  @override
  Future<String> passkeyRegistrationChallenge() => _guard(() async {
        final res = await _dio.post('/auth/passkeys/options');
        return (res.data as Map)['challenge'] as String;
      });

  @override
  Future<String> registerPasskey({required String challenge, required String publicKeyB64, required String signatureB64, required String label}) => _guard(() async {
        final res = await _dio.post('/auth/passkeys', data: {
          'challenge': challenge,
          'public_key_ed25519': publicKeyB64,
          'signature': signatureB64,
          'device_uid': await _deviceUid(),
          'label': label,
        });
        return (res.data as Map)['credential_id'] as String;
      });

  @override
  Future<String> passkeyLoginChallenge(String credentialId) => _guard(() async {
        final res = await _dio.post('/auth/passkey/options', data: {'credential_id': credentialId});
        return (res.data as Map)['challenge'] as String;
      });

  @override
  Future<UserSession> passkeyLogin({required String credentialId, required String challenge, required String signatureB64}) => _guard(() async {
        final res = await _dio.post('/auth/passkey/login', data: {
          'credential_id': credentialId,
          'challenge': challenge,
          'signature': signatureB64,
          ...await _deviceBinding(),
        });
        return _completeAuth((res.data as Map).cast<String, dynamic>());
      });

  @override
  Future<List<PasskeyInfo>> listPasskeys() => _guard(() async {
        final res = await _dio.get('/auth/passkeys');
        return ((res.data as Map)['passkeys'] as List? ?? const [])
            .map((e) => e as Map)
            .map((e) => PasskeyInfo(
                  id: (e['id'] as num).toInt(),
                  label: e['label'] as String? ?? 'هاتف',
                  lastUsedAt: DateTime.tryParse('${e['last_used_at'] ?? ''}'),
                ))
            .toList();
      });

  @override
  Future<void> deletePasskey(int id) => _guard(() => _dio.delete('/auth/passkeys/$id'));

  // ------------------------------------------------------------------ points

  static const _sections = {'points', 'mosque', 'global', 'mosques'};

  Future<void> _remember(String section, UserSession? owner, Object data) async {
    if (owner == null || _session?.token != owner.token || !_sections.contains(section)) return;
    try {
      await _storage.write(key: 'fajr_last_$section', value: jsonEncode({
        'user': owner.userId,
        'mosque': owner.mosqueId,
        'data': data,
      }));
    } catch (_) {
      // A full cache must not turn a successful request into a network failure.
    }
  }

  Future<T?> _snapshot<T>(String section, T Function(dynamic, int userId) parse) async {
    final owner = _session;
    if (owner == null || !_sections.contains(section)) return null;
    try {
      final raw = await _storage.read(key: 'fajr_last_$section');
      if (raw == null || _session?.token != owner.token) return null;
      final json = jsonDecode(raw) as Map;
      if (json['user'] != owner.userId || json['mosque'] != owner.mosqueId) return null;
      return parse(json['data'], owner.userId);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PointsSummary?> cachedMyPoints() => _snapshot('points', (data, _) =>
      PointsSummary.fromJson({...Map<String, dynamic>.from(data), 'attended_today': false}));

  @override
  Future<PointsSummary> fetchMyPoints() => _guard(() async {
        final owner = _session;
        final res = await _dio.get('/points/me');
        final data = (res.data as Map).cast<String, dynamic>();
        final points = PointsSummary.fromJson(data);
        if (data.containsKey('total_points')) await _remember('points', owner, data);
        return points;
      });

  static List<LeaderEntry> _leaders(dynamic entries, int? myId) => (entries as List)
      .map((e) => LeaderEntry.fromJson((e as Map).cast<String, dynamic>(), myId: myId)).toList();

  @override
  Future<List<LeaderEntry>?> cachedLeaderboard(String scope) => _snapshot(scope, _leaders);

  @override
  Future<List<LeaderEntry>> fetchLeaderboard(String scope) => _guard(() async {
        final owner = _session;
        final res = await _dio.get('/leaderboards/$scope');
        final entries = (res.data as Map)['entries'] as List;
        final list = _leaders(entries, owner?.userId);
        // Keep only the information shown on the leaderboard.
        await _remember(scope, owner, [
          for (final e in list) {
            'rank': e.rank, 'name': e.name, 'city': e.subtitle, 'points': e.points,
            'current_streak': e.streak, if (e.isMe) 'student_id': owner?.userId,
          }
        ]);
        return list;
      });

  @override
  Future<void> requestStreakFreeze(String reason) => _guard(() => _dio.post('/streaks/freeze-request', data: {
        'fajr_date': DateTime.now().toIso8601String().substring(0, 10),
        'reason': reason,
      }));

  @override
  Future<void> enrollFace(FaceCapture face) => _guard(() async {
        await _dio.post('/auth/biometric/enroll', data: {
          'centroid_vector': face.embedding,
          'enrolled_samples': 3,
          'model_version': face.modelVersion,
        });
      });

  // ------------------------------------------------------------------ supervisors

  @override
  Future<SupervisorFeed> fetchSupervisorFeed() => _guard(() async {
        final res = await _dio.get('/supervisor/transparency-feed');
        final data = (res.data as Map).cast<String, dynamic>();
        String nameOf(Object? m) => m is Map ? (m['name'] as String? ?? '') : '';
        return SupervisorFeed(
          awaitingQuorum: (data['awaiting_quorum'] as List? ?? const []).map((e) {
            final m = e as Map;
            return TransparencyItem(
              id: (m['id'] as num).toInt(),
              checkinId: (m['id'] as num).toInt(),
              actorName: '',
              studentName: nameOf(m['student']),
              status: m['status'] as String? ?? 'awaiting_quorum',
              actionType: 'awaiting_quorum',
              createdAt: '${m['fajr_date'] ?? m['created_at'] ?? ''}',
            );
          }).toList(),
          events: (data['events'] as List? ?? const []).map((e) {
            final m = e as Map;
            return TransparencyItem(
              id: (m['id'] as num).toInt(),
              checkinId: (m['checkin_id'] as num?)?.toInt(),
              actorName: nameOf(m['actor']),
              studentName: nameOf(m['student']),
              status: m['disputed_by'] != null ? 'disputed' : 'ok',
              actionType: m['action_type'] as String? ?? '',
              createdAt: '${m['created_at'] ?? ''}',
            );
          }).toList(),
        );
      });

  @override
  Future<void> coSign(int checkinId) => _guard(() => _dio.post('/supervisor/co-sign', data: {'checkin_id': checkinId}));

  @override
  Future<void> dispute(int eventId, String reason) =>
      _guard(() => _dio.post('/supervisor/dispute', data: {'transparency_event_id': eventId, 'reason': reason}));

  @override
  Future<PointsRoster> fetchPointsRoster() => _guard(() async {
        final res = await _dio.get('/supervisor/points/roster');
        final data = (res.data as Map).cast<String, dynamic>();
        return PointsRoster(
          maxPerAction: (data['max_per_action'] as num?)?.toInt() ?? 50,
          categories: (data['categories'] as List? ?? const []).map((c) => ((c as Map)['key'] as String, c['label'] as String)).toList(),
          students: (data['students'] as List? ?? const []).map((s) => RosterStudent.fromJson((s as Map).cast<String, dynamic>())).toList(),
        );
      });

  @override
  Future<List<(int, int)>> adjustPoints({required List<int> studentIds, required int points, required String category, required String reason}) => _guard(() async {
        final res = await _dio.post('/supervisor/points/adjust', data: {
          'student_ids': studentIds,
          'points': points,
          'category': category,
          'reason': reason,
        });
        return ((res.data as Map)['totals'] as List? ?? const [])
            .map((t) => (((t as Map)['student_id'] as num).toInt(), (t['total_points'] as num).toInt()))
            .toList();
      });
}
