import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../crypto/ble_token_service.dart';
import '../sync/offline_outbox_service.dart';
import '../time/offline_clock_service.dart';

class UserSession {
  final String token;
  final int userId;
  final String name;
  final String role;
  final int mosqueId;
  final String mosqueName;
  final double trustScore;
  final bool isAbsoluteTrusted;
  final int currentStreak;
  final int totalPoints;

  const UserSession({
    required this.token,
    required this.userId,
    required this.name,
    required this.role,
    required this.mosqueId,
    required this.mosqueName,
    required this.trustScore,
    required this.isAbsoluteTrusted,
    required this.currentStreak,
    required this.totalPoints,
  });

  bool get isSupervisor => role == 'coordinator' || role == 'super_admin';
}

/// Manages PIN/username login, hardware Ed25519 device binding,
/// daily lightweight `offline-pack` hydration (30-day Fajr schedule + mosque roster + BLE seed),
/// and mandatory in-app permanent account & biometric deletion.
class AuthSessionService {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _tokenKey = 'fajr_sanctum_token';
  static const _deviceUidKey = 'fajr_device_uid';
  static const _mosqueNameKey = 'fajr_mosque_name';

  final Dio _dio;
  final BleTokenService _crypto;
  final OfflineClockService _clock;
  final OfflineOutboxService _outbox;

  AuthSessionService({
    required String apiBaseUrl,
    required BleTokenService crypto,
    required OfflineClockService clock,
    required OfflineOutboxService outbox,
  })  : _crypto = crypto,
        _clock = clock,
        _outbox = outbox,
        _dio = Dio(
          BaseOptions(
            baseUrl: apiBaseUrl,
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 15),
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
          ),
        );

  Future<String> _getOrCreateDeviceUid() async {
    final existing = await _storage.read(key: _deviceUidKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final uid = 'dev_${DateTime.now().microsecondsSinceEpoch}';
    await _storage.write(key: _deviceUidKey, value: uid);
    return uid;
  }

  Future<UserSession> loginWithPin({
    required String identifier,
    required String pin,
    required String platform,
  }) async {
    final deviceUid = await _getOrCreateDeviceUid();
    final pubKeyEd25519 = await _crypto.getPublicKeyEd25519Base64();

    final res = await _dio.post('/auth/login', data: {
      'identifier': identifier.trim(),
      'pin': pin.trim(),
      'device_uid': deviceUid,
      'platform': platform,
      'sig_alg': 'ed25519',
      'public_key_ed25519': pubKeyEd25519,
    });

    final data = res.data as Map<String, dynamic>;
    final token = data['token'] as String;
    final user = data['user'] as Map<String, dynamic>;

    await _storage.write(key: _tokenKey, value: token);
    _dio.options.headers['Authorization'] = 'Bearer $token';
    _outbox.setAuthToken(token);

    if (data['ble_ephemeral_seed'] is String) {
      await _crypto.saveBleSeed(data['ble_ephemeral_seed'] as String);
    }
    if (data['server_utc_ms'] is num) {
      await _clock.anchorToServerUtc((data['server_utc_ms'] as num).toInt());
    }

    // Hydrate 30-day offline pack immediately upon login
    final hydrated = await refreshOfflinePack(token);

    return UserSession(
      token: token,
      userId: (user['id'] as num).toInt(),
      name: user['name'] as String,
      role: user['role'] as String,
      mosqueId: (user['mosque_id'] as num?)?.toInt() ?? 1,
      mosqueName: hydrated.mosqueName,
      trustScore: (user['trust_score'] as num).toDouble(),
      isAbsoluteTrusted: user['is_absolute_trusted'] == true,
      currentStreak: hydrated.currentStreak,
      totalPoints: hydrated.totalPoints,
    );
  }

  /// Downloads the ~30 KB daily offline pack (30-day Fajr windows, mosque roster, server UTC, BLE seed).
  Future<({String mosqueName, int currentStreak, int totalPoints, List<FajrDayWindow> schedule})>
      refreshOfflinePack(String token) async {
    _dio.options.headers['Authorization'] = 'Bearer $token';
    _outbox.setAuthToken(token);

    final res = await _dio.get('/bootstrap/offline-pack');
    final data = res.data as Map<String, dynamic>;

    if (data['server_utc_ms'] is num) {
      await _clock.anchorToServerUtc((data['server_utc_ms'] as num).toInt());
    }
    if (data['ble_ephemeral_seed'] is String) {
      await _crypto.saveBleSeed(data['ble_ephemeral_seed'] as String);
    }

    final rosterRaw = (data['mosque_roster'] as List<dynamic>? ?? []);
    await _outbox.cacheMosqueRoster(
      rosterRaw
          .map((e) => OfflineRosterStudent.fromJson(e as Map<String, dynamic>))
          .toList(),
    );

    final scheduleRaw = (data['fajr_schedule_30d'] as List<dynamic>? ?? []);
    final schedule = scheduleRaw
        .map((e) => FajrDayWindow.fromJson(e as Map<String, dynamic>))
        .toList();

    final mosqueName =
        ((data['mosque'] as Map<String, dynamic>?)?['name'] as String?) ??
            'المسجد';
    await _storage.write(key: _mosqueNameKey, value: mosqueName);

    final streakMap =
        ((data['user_trust'] as Map<String, dynamic>?)?['streak']
                as Map<String, dynamic>?) ??
            const {};

    return (
      mosqueName: mosqueName,
      currentStreak: (streakMap['current_streak'] as num?)?.toInt() ?? 0,
      totalPoints: (streakMap['total_points'] as num?)?.toInt() ?? 0,
      schedule: schedule,
    );
  }

  Future<Map<String, dynamic>> fetchSupervisorTransparencyFeed(String token) async {
    _dio.options.headers['Authorization'] = 'Bearer $token';
    final res = await _dio.get('/supervisor/transparency-feed');
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> coSignCheckin(String token, int checkinId) async {
    _dio.options.headers['Authorization'] = 'Bearer $token';
    final res = await _dio.post('/supervisor/co-sign', data: {
      'checkin_id': checkinId,
    });
    return res.data as Map<String, dynamic>;
  }

  Future<void> disputeTransparencyEvent(
    String token,
    int eventId,
    String reason,
  ) async {
    _dio.options.headers['Authorization'] = 'Bearer $token';
    await _dio.post('/supervisor/dispute', data: {
      'transparency_event_id': eventId,
      'reason': reason,
    });
  }

  Future<List<Map<String, dynamic>>> fetchLeaderboard(
    String token,
    String scope,
  ) async {
    _dio.options.headers['Authorization'] = 'Bearer $token';
    final res = await _dio.get('/leaderboards/$scope');
    final entries = (res.data as Map<String, dynamic>)['entries'] as List<dynamic>;
    return entries.cast<Map<String, dynamic>>();
  }

  /// Mandatory Apple/Google Store in-app permanent account & biometric deletion.
  Future<void> deleteAccountPermanently(String token) async {
    _dio.options.headers['Authorization'] = 'Bearer $token';
    await _dio.delete('/account');
    await _storage.deleteAll();
  }

  Future<void> logout() async {
    await _storage.delete(key: _tokenKey);
  }
}
