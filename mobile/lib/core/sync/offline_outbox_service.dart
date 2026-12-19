import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:cryptography/cryptography.dart' show SecretBoxAuthenticationError;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../crypto/ble_token_service.dart';

class SyncedSelfCheckinOutcome {
  final String fajrDate;
  final int? campaignId;
  final bool isTest;
  final String status;
  final String? rejectionReason;
  final int pointsAwarded;

  const SyncedSelfCheckinOutcome({
    required this.fajrDate,
    this.campaignId,
    this.isTest = false,
    required this.status,
    this.rejectionReason,
    this.pointsAwarded = 0,
  });

  bool get isApproved => status == 'approved';
  bool get isRejected => status == 'rejected' || status == 'disputed';
  bool get isPending => !isApproved && !isRejected;
}

class SyncedAssistedOutcome {
  final int studentId;
  final String status;
  final String? reason;

  const SyncedAssistedOutcome({
    required this.studentId,
    required this.status,
    this.reason,
  });

  bool get isRejected => status == 'rejected';
}

class OutboxSyncReport {
  final int syncedRecords;
  final SyncedSelfCheckinOutcome? selfOutcome;
  final List<SyncedAssistedOutcome> assistedOutcomes;

  const OutboxSyncReport({
    this.syncedRecords = 0,
    this.selfOutcome,
    this.assistedOutcomes = const [],
  });
}

class OfflineRosterStudent {
  final int id;
  final String name;
  final String? shortCode;
  final String ageGroup;
  final bool hasPhone;
  final bool hasBiometric;

  const OfflineRosterStudent({
    required this.id,
    required this.name,
    this.shortCode,
    required this.ageGroup,
    required this.hasPhone,
    required this.hasBiometric,
  });

  factory OfflineRosterStudent.fromJson(Map<String, dynamic> j) => OfflineRosterStudent(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String,
        shortCode: j['short_code'] as String?,
        ageGroup: (j['age_group'] as String?) ?? 'child',
        hasPhone: j['has_phone'] == true || j['has_phone'] == 1,
        hasBiometric: j['has_biometric'] == true || j['has_biometric'] == 1,
      );
}

/// Offline-First SQLite Outbox + Instant Auto-Sync Service:
/// - Persists check-ins, mutual BLE sightings, and elementary friend records while 100% offline.
/// - Listens to `connectivity_plus` and flushes the signed outbox IMMEDIATELY when Wi-Fi/4G returns.
class OfflineOutboxService {
  final Dio _dio;
  final BleTokenService _crypto;

  Database? _db;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  void Function(OutboxSyncReport report)? _onSyncedReport;
  Timer? _retry;
  int _delaySeconds = 15;
  bool _isSyncing = false;
  bool _rerun = false;
  int? _owner;
  int _revision = 0;

  // v1 and v2 keys start with the recorder id, not the assisted student.
  static const _owned = '(idempotency_key GLOB ? OR idempotency_key GLOB ?)';
  List<String> _prefixes(int owner) => ['self_${owner}_*', 'assist_${owner}_*'];

  OfflineOutboxService({
    required String apiBaseUrl,
    required BleTokenService crypto,
    Dio? dio,
  })  : _crypto = crypto,
        _dio = dio ??
            Dio(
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

  bool get hasAuthToken {
    final auth = _dio.options.headers['Authorization'];
    return auth is String && auth.trim().isNotEmpty;
  }

  void setAuthToken(String token, {required int userId}) {
    if (_owner != userId || _dio.options.headers['Authorization'] != 'Bearer $token') _revision++;
    _owner = userId;
    _dio.options.headers['Authorization'] = 'Bearer $token';
  }

  void clearAuthToken() {
    _owner = null;
    _revision++;
    _dio.options.headers.remove('Authorization');
    _retry?.cancel();
    _retry = null;
    _connSub?.cancel();
    _connSub = null;
    _onSyncedReport = null;
  }

  static bool isOnline(List<ConnectivityResult> results) => results.any((r) => r != ConnectivityResult.none);

  static bool isPermanentSyncRejection(int? statusCode) => statusCode == 409 || statusCode == 422;

  static String describeRejectionReason(String? reason) {
    switch (reason) {
      case 'local_record_invalid':
        return 'تعذّر التحقق من سلامة التسجيل المحفوظ على الهاتف.';
      case 'recorder_not_present':
        return 'سجّل حضورك في المسجد قبل تسجيل طالب آخر.';
      case 'location_accuracy_insufficient':
      case 'recorder_location_invalid':
        return 'تعذّر تأكيد موقعك داخل المسجد.';
      case 'outside_fajr_window':
      case 'outside_30min_fajr_window':
        return 'تم التسجيل خارج نافذة صلاة الفجر المسموحة.';
      case 'outside_mosque_geofence':
        return 'موقعك لم يكن داخل نطاق المسجد وقت التسجيل.';
      case 'gps_fix_missing':
        return 'لم يتوفر موقعك (GPS) وقت التسجيل — اقترب من باب المسجد وأعد المحاولة.';
      case 'mock_location_detected':
        return 'تم رصد تطبيق موقع وهمي على الجهاز.';
      case 'offline_clock_tampering':
        return 'تم رصد اختلاف غير طبيعي في ساعة الجهاز.';
      case 'failed_face_liveness':
        return 'لم يكتمل التحقق الحي من الوجه.';
      case 'failed_peer_face_liveness':
        return 'لم يكتمل التحقق الحي من وجه الصديق.';
      case 'face_swap_self_substitution':
        return 'الوجه المسجّل يطابق صاحب الهاتف وليس الصديق.';
      case 'face_swap_same_day_reuse':
        return 'تم استخدام نفس الوجه لطالب آخر اليوم.';
      case 'face_required':
        return 'تسجيل حضور الصديق يكون بمسح وجهه فقط.';
      case 'target_face_not_enrolled':
        return 'صديقك لم يسجّل وجهه بعد — يسجّل حضوره بنفسه أو عبر المشرف.';
      case 'peer_face_mismatch':
        return 'الوجه لم يطابق وجه الصديق المسجّل.';
      case 'peer_face_ambiguous':
        return 'الوجه يشبه أكثر من عضو، فلم يُعتمد.';
      default:
        if (reason != null && reason.trim().isNotEmpty && !reason.contains('_')) {
          return reason.trim();
        }
        return 'لم يُعتمد التسجيل من الخادم — راجع مشرف المسجد.';
    }
  }

  static OutboxSyncReport parseSyncResponse(dynamic body, {int syncedRecords = 1}) {
    if (body is! Map) {
      return OutboxSyncReport(syncedRecords: syncedRecords);
    }
    SyncedSelfCheckinOutcome? selfOutcome;
    final rawSelf = body['self_checkin'];
    if (rawSelf is Map) {
      final status = (rawSelf['status'] as String?) ?? 'pending_review';
      final fajrDate = (rawSelf['fajr_date'] as String?) ?? DateTime.now().toUtc().toIso8601String().substring(0, 10);
      final reason = rawSelf['rejection_reason'] as String?;
      final pts = (rawSelf['points_awarded'] as num?)?.toInt() ?? 0;
      selfOutcome = SyncedSelfCheckinOutcome(
        fajrDate: fajrDate,
        campaignId: rawSelf['campaign_id'] as int?,
        isTest: rawSelf['is_test'] == true,
        status: status,
        rejectionReason: reason,
        pointsAwarded: pts,
      );
    }

    final assisted = <SyncedAssistedOutcome>[];
    final rawAssisted = body['assisted_checkins'];
    if (rawAssisted is List) {
      for (final item in rawAssisted) {
        if (item is Map) {
          final studentId = (item['student_id'] as num?)?.toInt();
          if (studentId != null) {
            assisted.add(SyncedAssistedOutcome(
              studentId: studentId,
              status: (item['status'] as String?) ?? 'pending_review',
              reason: (item['reason'] as String?) ?? (item['rejection_reason'] as String?),
            ));
          }
        }
      }
    }

    return OutboxSyncReport(
      syncedRecords: syncedRecords,
      selfOutcome: selfOutcome,
      assistedOutcomes: assisted,
    );
  }

  Future<Database> _getDb() async {
    if (_db != null) return _db!;
    final dbPath = p.join(await getDatabasesPath(), 'fajr_offline.db');
    _db = await openDatabase(
      dbPath,
      version: 2,
      onUpgrade: (db, oldVersion, _) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE outbox ADD COLUMN lease_until INTEGER NOT NULL DEFAULT 0');
          await db.execute(_historySchema);
        }
      },
      onCreate: (db, _) async {
        await db.execute(_historySchema);
        await db.execute('''
          CREATE TABLE outbox (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            idempotency_key TEXT UNIQUE,
            payload_json TEXT NOT NULL,
            created_at_ms INTEGER NOT NULL, lease_until INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE mosque_roster (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL,
            short_code TEXT,
            age_group TEXT NOT NULL,
            has_phone INTEGER NOT NULL,
            has_biometric INTEGER NOT NULL
          )
        ''');
      },
    );
    return _db!;
  }

  /// Starts instant automatic sync whenever the device reconnects to Wi-Fi or cellular data.
  void startInstantConnectivitySync({
    void Function(int syncedCount)? onSynced,
    void Function(OutboxSyncReport report)? onSyncedReport,
  }) {
    _onSyncedReport = (report) {
      if (onSyncedReport != null) {
        onSyncedReport(report);
      } else if (onSynced != null && report.syncedRecords > 0) {
        onSynced(report.syncedRecords);
      }
    };
    if (_connSub != null) return;
    _connSub = Connectivity().onConnectivityChanged.listen((results) async {
      if (isOnline(results)) {
        _delaySeconds = 15;
        await flushOutboxDetailed();
      }
    }, onError: (_) {});
    unawaited(_flushIfOnline());
  }

  Future<void> _flushIfOnline() async {
    try {
      if (isOnline(await Connectivity().checkConnectivity())) await flushOutboxDetailed();
    } catch (_) {
      // The persisted record is retried by the next connectivity event or background task.
    }
  }

  Future<void> cacheMosqueRoster(List<OfflineRosterStudent> students) async {
    final db = await _getDb();
    await db.transaction((txn) async {
      await txn.delete('mosque_roster');
      for (final s in students) {
        await txn.insert('mosque_roster', {
          'id': s.id,
          'name': s.name,
          'short_code': s.shortCode,
          'age_group': s.ageGroup,
          'has_phone': s.hasPhone ? 1 : 0,
          'has_biometric': s.hasBiometric ? 1 : 0,
        });
      }
    });
  }

  /// Replaces the roster with one a friend's phone relayed. A relayed roster carries no
  /// member codes, so codes this phone already holds (supervisors only) are kept.
  Future<void> mergeRelayedRoster(List<OfflineRosterStudent> students) async {
    final db = await _getDb();
    await db.transaction((txn) async {
      final codes = <int, String?>{
        for (final r in await txn.query('mosque_roster', columns: ['id', 'short_code']))
          (r['id'] as num).toInt(): r['short_code'] as String?,
      };
      await txn.delete('mosque_roster');
      for (final s in students) {
        await txn.insert('mosque_roster', {
          'id': s.id,
          'name': s.name,
          'short_code': s.shortCode ?? codes[s.id],
          'age_group': s.ageGroup,
          'has_phone': s.hasPhone ? 1 : 0,
          'has_biometric': s.hasBiometric ? 1 : 0,
        });
      }
    });
  }

  Future<List<OfflineRosterStudent>> searchOfflineRoster(String query) async {
    final db = await _getDb();
    final trimmed = query.trim();
    final rows = trimmed.isEmpty
        ? await db.query('mosque_roster', orderBy: 'has_phone ASC, name ASC', limit: 60)
        : await db.query(
            'mosque_roster',
            where: 'name LIKE ? OR short_code LIKE ?',
            whereArgs: ['%$trimmed%', '%$trimmed%'],
            orderBy: 'name ASC',
            limit: 40,
          );
    return rows.map(OfflineRosterStudent.fromJson).toList();
  }

  Future<void> enqueueOutboxPayload({
    required String idempotencyKey,
    required Map<String, dynamic> payload,
  }) async {
    final owner = _owner;
    final revision = _revision;
    if (owner == null || !['self_${owner}_', 'assist_${owner}_'].any(idempotencyKey.startsWith)) {
      throw StateError('The offline record does not belong to this session');
    }
    final db = await _getDb();
    final sealed = await _crypto.sealRecord(idempotencyKey, jsonEncode(payload));
    if (revision != _revision) throw StateError('Session changed');
    await db.insert(
        'outbox',
        {
          'idempotency_key': idempotencyKey,
          'payload_json': sealed,
          'created_at_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore);
    // No connectivity check or server round trip on the saving path.
    unawaited(_flushIfOnline());
  }

  Future<bool> hasPendingSelf(int userId, String day) async {
    final db = await _getDb();
    return (await db.query('outbox',
            columns: ['id'], where: 'idempotency_key = ?', whereArgs: ['self_${userId}_$day'], limit: 1))
        .isNotEmpty;
  }

  /// A queued GPS record is uploaded before any later assisted records.
  /// A peer-only record must first receive an independent confirmation.
  Future<bool> hasQueuedLocationProof(int userId, String day) async {
    if (_owner != userId) return false;
    final key = 'self_${userId}_$day';
    final rows =
        await (await _getDb()).query('outbox', columns: ['payload_json'], where: 'idempotency_key = ?', whereArgs: [key]);
    if (rows.isEmpty) return false;
    final (raw, _) = await _crypto.openRecord(key, rows.single['payload_json'] as String);
    return jsonDecode(raw)['self_checkin']?['primary_method'] == 'gps_only';
  }

  Future<String?> lastSelfRejection(int userId, String day) async {
    if (_owner != userId) return null;
    final db = await _getDb();
    final rows =
        await db.query('sync_history', columns: ['result'], where: 'idempotency_key = ?', whereArgs: ['self_${userId}_$day']);
    if (rows.isEmpty) return null;
    final result = jsonDecode(rows.first['result'] as String);
    if (result is Map && result['status'] == 'rejected') return result['reason'] as String? ?? 'server_rejected';
    return null;
  }

  Future<int> pendingOutboxCount() async {
    final owner = _owner;
    if (owner == null) return 0;
    final db = await _getDb();
    final res = await db.rawQuery('SELECT COUNT(*) FROM outbox WHERE $_owned', _prefixes(owner));
    return Sqflite.firstIntValue(res) ?? 0;
  }

  Future<void> clearLocalData({int? deletedOwner}) async {
    final db = await _getDb();
    await db.transaction((txn) async {
      await txn.delete('mosque_roster');
      if (deletedOwner != null) await txn.delete('sync_history', where: _owned, whereArgs: _prefixes(deletedOwner));
      if (deletedOwner != null) await txn.delete('outbox', where: _owned, whereArgs: _prefixes(deletedOwner));
    });
  }

  static const _historySchema =
      'CREATE TABLE sync_history (idempotency_key TEXT PRIMARY KEY, result TEXT NOT NULL, updated INTEGER NOT NULL)';
  Future<void> _complete(Database db, Map<String, Object?> row, String result) async {
    await db.transaction((txn) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await txn.delete('sync_history', where: 'updated < ?', whereArgs: [now - const Duration(days: 45).inMilliseconds]);
      await txn.insert('sync_history', {'idempotency_key': row['idempotency_key'], 'result': result, 'updated': now},
          conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.delete('outbox', where: 'id = ?', whereArgs: [row['id']]);
    });
  }

  static bool acknowledges(Map<String, dynamic> payload, dynamic body) {
    const decisions = {'approved', 'provisional_approved', 'pending_review', 'awaiting_quorum', 'disputed', 'rejected'};
    if (body is! Map) return false;
    if (payload['self_checkin'] != null) {
      final result = body['self_checkin'];
      final key = payload['self_checkin']['idempotency_key'];
      if (result is! Map ||
          !decisions.contains(result['status']) ||
          (payload['campaign_id'] != null && payload['campaign_id'] != result['campaign_id']) ||
          key is! String ||
          result['fajr_date'] != key.split('_').last) return false;
    }
    final assisted = payload['assisted_checkins'];
    if (assisted is List) {
      final results = body['assisted_checkins'];
      if (results is! List ||
          !assisted.every((student) =>
              results.any((r) => r is Map && r['student_id'] == student['student_id'] && decisions.contains(r['status']))))
        return false;
    }
    return true;
  }

  /// Flushes every queued offline record and returns the parsed server decisions
  /// (approved / pending quorum / rejected + reason) for each check-in.
  Future<OutboxSyncReport> flushOutboxDetailed() async {
    final owner = _owner;
    final revision = _revision;
    if (!hasAuthToken || owner == null) return const OutboxSyncReport();
    if (_isSyncing) {
      _rerun = true;
      return const OutboxSyncReport();
    }
    _isSyncing = true;
    int synced = 0;
    SyncedSelfCheckinOutcome? latestSelf;
    final allAssisted = <SyncedAssistedOutcome>[];

    try {
      final db = await _getDb();
      final rows = await db.query('outbox', where: _owned, whereArgs: _prefixes(owner), orderBy: 'id ASC');

      for (final row in rows) {
        if (revision != _revision) break;
        final now = DateTime.now().millisecondsSinceEpoch;
        final lease = now + 90000;
        final claimed = await db.update('outbox', {'lease_until': lease},
            where: 'id = ? AND (lease_until <= ? OR lease_until > ?)', whereArgs: [row['id'], now, lease]);
        if (claimed != 1) break;
        try {
          final key = row['idempotency_key'] as String;
          Map<String, dynamic> map;
          try {
            final (payload, signature) = await _crypto.openRecord(key, row['payload_json'] as String);
            map = (jsonDecode(payload) as Map).cast<String, dynamic>();
            map['sig_alg'] = 'ed25519';
            map['payload_signature_ed25519'] = signature;
            map['signed_payload'] = payload;
          } catch (error) {
            if (error is! FormatException && error is! SecretBoxAuthenticationError) break;
            const reason = 'local_record_invalid';
            await _complete(db, row, jsonEncode({'status': 'rejected', 'reason': reason}));
            if (key.startsWith('self_')) {
              latestSelf =
                  SyncedSelfCheckinOutcome(fajrDate: key.split('_').last, status: 'rejected', rejectionReason: reason);
            } else {
              final target = int.tryParse(key.split('_').elementAtOrNull(2) ?? '');
              if (target != null)
                allAssisted.add(SyncedAssistedOutcome(studentId: target, status: 'rejected', reason: reason));
            }
            continue;
          }
          if (revision != _revision) break;
          try {
            final response = await _dio.post(
              '/sync/outbox',
              data: map,
              options: Options(followRedirects: false),
            );

            if (response.statusCode != null && response.statusCode! >= 200 && response.statusCode! < 300) {
              if (!acknowledges(map, response.data)) break;
              final parsed = parseSyncResponse(response.data);
              await _complete(
                  db,
                  row,
                  jsonEncode({
                    'status': parsed.selfOutcome?.status,
                    'reason': parsed.selfOutcome?.rejectionReason,
                    'assisted': [
                      for (final a in parsed.assistedOutcomes) {'status': a.status, 'reason': a.reason}
                    ]
                  }));
              synced++;

              if (parsed.selfOutcome != null) latestSelf = parsed.selfOutcome;
              allAssisted.addAll(parsed.assistedOutcomes);
            }
          } on DioException catch (e) {
            final code = e.response?.statusCode;
            if (isPermanentSyncRejection(code) && e.response?.data is Map) {
              await _complete(db, row, jsonEncode({'status': 'rejected', 'code': code, 'reason': e.response?.data['code']}));
              if (map['self_checkin'] is Map) {
                final body = e.response?.data;
                final msg = body is Map ? body['message'] as String? : null;
                latestSelf = SyncedSelfCheckinOutcome(
                  fajrDate: key.split('_').last,
                  campaignId: map['campaign_id'] as int?,
                  isTest: key.contains('_practice_'),
                  status: 'rejected',
                  rejectionReason: msg,
                );
              } else if (map['assisted_checkins'] is List) {
                for (final a in map['assisted_checkins']) {
                  allAssisted.add(SyncedAssistedOutcome(studentId: a['student_id'], status: 'rejected'));
                }
              }
              continue;
            }
            // Transient error (offline, timeout, 401, 5xx) — stop and retry later.
            break;
          }
        } finally {
          await db.update('outbox', {'lease_until': 0}, where: 'id = ? AND lease_until = ?', whereArgs: [row['id'], lease]);
        }
      }
    } catch (_) {
      // Offline or SQLite error — records remain safely queued.
    } finally {
      _isSyncing = false;
      if (_rerun) {
        _rerun = false;
        unawaited(flushOutboxDetailed());
      }
    }

    if (revision != _revision) return const OutboxSyncReport();
    if (_connSub != null) {
      _retry?.cancel();
      if (await pendingOutboxCount() > 0 && revision == _revision) {
        _retry = Timer(Duration(seconds: _delaySeconds), () {
          if (_connSub != null && revision == _revision) unawaited(_flushIfOnline());
        });
        if (_delaySeconds < 240) _delaySeconds *= 2;
      } else {
        _delaySeconds = 15;
      }
    }
    final report = OutboxSyncReport(
      syncedRecords: synced,
      selfOutcome: latestSelf,
      assistedOutcomes: allAssisted,
    );
    if ((report.syncedRecords > 0 || report.selfOutcome != null || allAssisted.isNotEmpty) && _onSyncedReport != null) {
      _onSyncedReport!(report);
    }
    return report;
  }

  /// Flushes every queued offline record to Laravel's `POST /api/v1/sync/outbox` with Ed25519 signature.
  Future<int> flushOutboxNow() async => (await flushOutboxDetailed()).syncedRecords;

  void dispose() {
    _retry?.cancel();
    _retry = null;
    _connSub?.cancel();
    _connSub = null;
    _onSyncedReport = null;
  }
}
