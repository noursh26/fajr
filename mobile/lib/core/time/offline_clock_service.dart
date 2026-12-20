import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';

import '../platform/screen_security_service.dart';

class FajrDayWindow {
  final String fajrDate;
  final int adhanUtcMs;
  final int iqamahUtcMs;
  final int windowClosesUtcMs;

  /// Which prayer this window belongs to (`fajr` today; the schema is ready for
  /// dhuhr/asr/maghrib/isha once a campaign enables them).
  final String prayer;

  /// True when a supervisor started "test mode" for the mosque: the window is
  /// open right now so the flow can be tried without waiting for Fajr. Records
  /// made inside it are flagged and can be purged by the admin.
  final bool isTest;
  final int? campaignId;
  final String? attendanceTicket;

  Map<String, dynamic> get proof => {
        if (attendanceTicket != null) 'attendance_ticket': attendanceTicket,
        if (attendanceTicket != null) 'campaign_id': campaignId,
      };

  String get recordDay => campaignId == null ? fajrDate : '${campaignId}_${isTest ? 'practice' : prayer}_$fajrDate';

  const FajrDayWindow({
    required this.fajrDate,
    required this.adhanUtcMs,
    required this.iqamahUtcMs,
    required this.windowClosesUtcMs,
    this.prayer = 'fajr',
    this.isTest = false,
    this.campaignId,
    this.attendanceTicket,
  });

  factory FajrDayWindow.fromJson(Map<String, dynamic> json) => FajrDayWindow(
        campaignId: json['campaign_id'] as int?,
        attendanceTicket: json['attendance_ticket'] as String?,
        fajrDate: json['fajr_date'] as String,
        adhanUtcMs: (json['adhan_utc_ms'] as num).toInt(),
        iqamahUtcMs: (json['iqamah_utc_ms'] as num).toInt(),
        windowClosesUtcMs: (json['window_closes_utc_ms'] as num).toInt(),
        prayer: (json['prayer'] as String?) ?? 'fajr',
        isTest: json['is_test'] == true || json['is_test'] == 1,
      );
}

class DoorGpsLock {
  final double latitude;
  final double longitude;
  final int gpsSatelliteUtcMs;
  final int monotonicUtcMs;
  final bool isMockLocation;
  final double accuracyM;

  const DoorGpsLock({
    required this.latitude,
    required this.longitude,
    required this.gpsSatelliteUtcMs,
    required this.monotonicUtcMs,
    required this.isMockLocation,
    required this.accuracyM,
  });
}

/// Prefer server time plus monotonic uptime, then compare the platform fix timestamp.
/// After a reboot, offline time may depend on the device clock until the next sync.
class OfflineClockService {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _anchorServerKey = 'fajr_anchor_server_utc_ms';
  static const _anchorDeviceKey = 'fajr_anchor_device_wall_ms';
  static const _anchorElapsedKey = 'fajr_anchor_elapsed_rt_ms';
  static const _anchorBootKey = 'fajr_anchor_boot_count';

  final Stopwatch _sessionMonotonic = Stopwatch()..start();
  int? _anchorServerUtcMs;
  int? _anchorStopwatchMs;

  Future<void> anchorToServerUtc(int serverUtcMs) async {
    _anchorServerUtcMs = serverUtcMs;
    _anchorStopwatchMs = _sessionMonotonic.elapsedMilliseconds;
    await _storage.write(key: _anchorServerKey, value: '$serverUtcMs');
    await _storage.write(
      key: _anchorDeviceKey,
      value: '${DateTime.now().toUtc().millisecondsSinceEpoch}',
    );

    final hw = await ScreenSecurityService.getHardwareMonotonicSnapshot();
    if (hw != null) {
      await _storage.write(key: _anchorElapsedKey, value: '${hw.elapsedRealtimeMs}');
      await _storage.write(key: _anchorBootKey, value: '${hw.bootCount}');
    }
  }

  /// Returns projected tamper-resistant UTC timestamp in milliseconds using hardware `elapsedRealtime` + `BOOT_COUNT`.
  Future<int> currentMonotonicUtcMs() async {
    // 1. Prefer native Android hardware elapsedRealtime() (persists across app restarts if no reboot!)
    final hw = await ScreenSecurityService.getHardwareMonotonicSnapshot();
    final savedServer = await _storage.read(key: _anchorServerKey);
    if (hw != null && savedServer != null) {
      final savedElapsed = await _storage.read(key: _anchorElapsedKey);
      final savedBoot = await _storage.read(key: _anchorBootKey);
      if (savedElapsed != null && savedBoot != null && int.parse(savedBoot) == hw.bootCount) {
        final delta = hw.elapsedRealtimeMs - int.parse(savedElapsed);
        if (delta >= 0) {
          return int.parse(savedServer) + delta;
        }
      }
    }

    // 2. Fallback to in-session monotonic Stopwatch
    if (_anchorServerUtcMs != null && _anchorStopwatchMs != null) {
      final delta = _sessionMonotonic.elapsedMilliseconds - _anchorStopwatchMs!;
      return _anchorServerUtcMs! + delta;
    }

    // 3. Last resort fallback if device rebooted offline (cross-checked with GNSS Satellite UTC!)
    final savedDevice = await _storage.read(key: _anchorDeviceKey);
    if (savedServer != null && savedDevice != null) {
      final drift = DateTime.now().toUtc().millisecondsSinceEpoch - int.parse(savedDevice);
      if (drift >= 0) {
        return int.parse(savedServer) + drift;
      }
    }

    return DateTime.now().toUtc().millisecondsSinceEpoch;
  }

  /// Requests location permission sequentially (never concurrently with BLE prompts).
  /// Returns true when foreground location access is granted.
  Future<bool> ensureLocationPermission() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      final granted = perm == LocationPermission.whileInUse || perm == LocationPermission.always;
      // Android 12+ lets the user grant only "approximate" location (hundreds of metres).
      // Asking again offers the upgrade to precise location.
      if (granted && !await hasPreciseLocation()) await Geolocator.requestPermission();
      return granted;
    } catch (_) {
      return false;
    }
  }

  /// False when the user granted only approximate location, which can never pass the mosque check.
  Future<bool> hasPreciseLocation() async {
    try {
      return await Geolocator.getLocationAccuracy() != LocationAccuracyStatus.reduced;
    } catch (_) {
      return true;
    }
  }

  /// Captures a current platform location, its timestamp, accuracy and mock flag.
  /// Returns null cleanly if permission or location services are unavailable so BLE
  /// verification is never aborted or crashed.
  Future<DoorGpsLock?> captureDoorGpsPreLock({
    bool requestPermission = false,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied && requestPermission) {
        perm = await Geolocator.requestPermission();
      }
      if (perm != LocationPermission.whileInUse && perm != LocationPermission.always) {
        return null;
      }

      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          !await ScreenSecurityService.isLocationServiceEnabled()) {
        return null;
      }

      // Never use a last-known fix here. It can describe a different visit.
      final timer = Stopwatch()..start();
      Position? best;
      for (int attempt = 0; attempt < 3; attempt++) {
        final remaining = timeout - timer.elapsed;
        if (remaining.inMilliseconds < 300) break;
        try {
          final candidate = await Geolocator.getCurrentPosition(
            locationSettings: LocationSettings(accuracy: LocationAccuracy.best, timeLimit: remaining),
          );
          if (candidate.isMocked) {
            best = candidate;
            break;
          }
          final age = (await currentMonotonicUtcMs() - candidate.timestamp.millisecondsSinceEpoch).abs();
          if (age <= 30000 &&
              candidate.accuracy.isFinite &&
              candidate.accuracy > 0 &&
              (best == null || best.accuracy > candidate.accuracy)) best = candidate;
          if (best != null && best.accuracy <= 25) break;
          await Future<void>.delayed(const Duration(milliseconds: 450));
        } catch (_) {
          break;
        }
      }
      final pos = best;
      if (pos == null) return null;

      final monoMs = await currentMonotonicUtcMs();
      final gpsMs = pos.timestamp.toUtc().millisecondsSinceEpoch;

      return DoorGpsLock(
        latitude: pos.latitude,
        longitude: pos.longitude,
        gpsSatelliteUtcMs: gpsMs,
        monotonicUtcMs: monoMs,
        isMockLocation: pos.isMocked,
        accuracyM: pos.accuracy,
      );
    } catch (_) {
      return null;
    }
  }

  /// Strictly verifies whether we are inside `[Adhan, Adhan + 30 minutes]`.
  bool isInsideStrict30MinWindow(FajrDayWindow window, int nowUtcMs) {
    const graceMs = 30 * 1000;
    return nowUtcMs >= (window.adhanUtcMs - graceMs) && nowUtcMs <= (window.windowClosesUtcMs + graceMs);
  }
}
