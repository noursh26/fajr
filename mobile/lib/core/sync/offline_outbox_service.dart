import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../crypto/ble_token_service.dart';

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

  factory OfflineRosterStudent.fromJson(Map<String, dynamic> j) =>
      OfflineRosterStudent(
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
  bool _isSyncing = false;

  OfflineOutboxService({
    required String apiBaseUrl,
    required BleTokenService crypto,
  })  : _crypto = crypto,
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

  void setAuthToken(String token) {
    _dio.options.headers['Authorization'] = 'Bearer $token';
  }

  Future<Database> _getDb() async {
    if (_db != null) return _db!;
    final dbPath = p.join(await getDatabasesPath(), 'fajr_offline.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE outbox (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            idempotency_key TEXT UNIQUE,
            payload_json TEXT NOT NULL,
            created_at_ms INTEGER NOT NULL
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
  void startInstantConnectivitySync({void Function(int syncedCount)? onSynced}) {
    _connSub?.cancel();
    _connSub = Connectivity().onConnectivityChanged.listen((results) async {
      final online = !results.contains(ConnectivityResult.none);
      if (online) {
        final count = await flushOutboxNow();
        if (count > 0 && onSynced != null) {
          onSynced(count);
        }
      }
    });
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
    final db = await _getDb();
    await db.insert(
      'outbox',
      {
        'idempotency_key': idempotencyKey,
        'payload_json': jsonEncode(payload),
        'created_at_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    // Attempt immediate flush if internet happens to be available right now!
    final conn = await Connectivity().checkConnectivity();
    if (!conn.contains(ConnectivityResult.none)) {
      unawaited(flushOutboxNow());
    }
  }

  Future<int> pendingOutboxCount() async {
    final db = await _getDb();
    final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM outbox');
    return Sqflite.firstIntValue(res) ?? 0;
  }

  /// Flushes every queued offline record to Laravel's `POST /api/v1/sync/outbox` with Ed25519 signature.
  Future<int> flushOutboxNow() async {
    if (_isSyncing) return 0;
    _isSyncing = true;
    int synced = 0;

    try {
      final db = await _getDb();
      final rows = await db.query('outbox', orderBy: 'id ASC');

      for (final row in rows) {
        final rawPayload = row['payload_json'] as String;
        final map = jsonDecode(rawPayload) as Map<String, dynamic>;
        final sigB64 = await _crypto.signPayloadBase64(rawPayload);

        map['sig_alg'] = 'ed25519';
        map['payload_signature_ed25519'] = sigB64;

        final response = await _dio.post(
          '/sync/outbox',
          data: map,
          options: Options(headers: {'X-Signed-Payload': rawPayload}),
        );

        if (response.statusCode != null &&
            response.statusCode! >= 200 &&
            response.statusCode! < 300) {
          await db.delete('outbox', where: 'id = ?', whereArgs: [row['id']]);
          synced++;
        }
      }
    } catch (_) {
      // Offline or transient network error — records remain safely in SQLite outbox.
    } finally {
      _isSyncing = false;
    }

    return synced;
  }

  void dispose() {
    _connSub?.cancel();
  }
}
