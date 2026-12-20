import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../time/offline_clock_service.dart';

/// A reason the phone can explain immediately without contacting the server.
enum CheckinFailure implements Exception {
  missingMosque('حدّث بيانات مسجدك مرة واحدة عند الاتصال.'),
  denied('اسمح للتطبيق باستخدام الموقع الدقيق ثم حاول مجددًا.'),
  approximate('الموقع التقريبي مفعّل. من إعدادات التطبيق ← الموقع فعّل «استخدام الموقع الدقيق» ثم حاول مجددًا.'),
  missing('شغّل الموقع واقترب من باب المسجد ثم حاول مجددًا.'),
  inaccurate('إشارة الموقع ضعيفة. اقترب من باب المسجد وحاول مجددًا.'),
  expired('قراءة الموقع قديمة. أعد التحقق من موقعك.'),
  simulated('أوقف الموقع الوهمي ثم أعد التحقق.'),
  outside('أنت خارج نطاق المسجد. اقترب من المسجد وأعد المحاولة.'),
  closed('انتهى وقت التسجيل لهذا الفجر.'),
  invalidFace('لم يكتمل التحقق من الوجه. أعد المحاولة.'),
  presence('سجّل حضورك في هذا المسجد أولًا.'),
  interrupted('توقّف التحقق. أعد المحاولة.');

  final String message;
  const CheckinFailure(this.message);
}

/// Same units, rounding and reception tolerance as Laravel PrayerTimeService.
class MosqueFence {
  final int id;
  final double latitude;
  final double longitude;
  final int radiusM;

  const MosqueFence._(this.id, this.latitude, this.longitude, this.radiusM);

  int get limitM => radiusM + 30;

  /// Worst GPS accuracy still accepted as proof on its own (indoor reception
  /// in a mosque hall is rarely better than ~60 m). Mirrors Laravel
  /// AttendancePolicy::maxGpsAccuracy.
  double get maxAccuracyM => radiusM.clamp(65, 120).toDouble();

  bool isPrecise(double accuracyM) => accuracyM.isFinite && accuracyM > 0 && accuracyM <= maxAccuracyM;

  static bool _valid(double lat, double lng) => lat.abs() <= 90 && lng.abs() <= 180 && (lat != 0 || lng != 0);

  static MosqueFence? parse(Object? data, int mosqueId) {
    if (data
        case {
          'id': int id,
          'latitude': num lat,
          'longitude': num lng,
          'geofence_radius_m': int radius,
        }) {
      if (id == mosqueId && id > 0 && radius > 0 && _valid(lat.toDouble(), lng.toDouble())) {
        return MosqueFence._(id, lat.toDouble(), lng.toDouble(), radius);
      }
    }
    return null;
  }

  double distanceM(double lat, double lng) {
    const rad = math.pi / 180;
    final a = math.pow(math.sin((lat - latitude) * rad / 2), 2) +
        math.cos(latitude * rad) * math.cos(lat * rad) * math.pow(math.sin((lng - longitude) * rad / 2), 2);
    final h = a.clamp(0.0, 1.0);
    return (6371000 * 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h)) * 100).round() / 100;
  }

  void check(DoorGpsLock fix, int now, FajrDayWindow window) {
    if (fix.isMockLocation) throw CheckinFailure.simulated;
    if (!_valid(fix.latitude, fix.longitude)) throw CheckinFailure.missing;
    if ((fix.gpsSatelliteUtcMs - fix.monotonicUtcMs).abs() > 120000 ||
        (now - fix.gpsSatelliteUtcMs).abs() > 120000 ||
        (now - fix.monotonicUtcMs).abs() > 120000 ||
        fix.gpsSatelliteUtcMs < window.adhanUtcMs - 30000 ||
        fix.gpsSatelliteUtcMs > window.windowClosesUtcMs + 30000) {
      throw CheckinFailure.expired;
    }
    if (distanceM(fix.latitude, fix.longitude) > radiusM + math.min(30, fix.accuracyM)) throw CheckinFailure.outside;
    if (!isPrecise(fix.accuracyM)) {
      throw CheckinFailure.inaccurate;
    }
  }

  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const _key = 'fajr_mosque_fence';

  static Future<void> cache(Object? data, int mosqueId) async {
    final fence = parse(data, mosqueId);
    if (fence == null) throw CheckinFailure.missingMosque;
    await _storage.write(key: _key, value: jsonEncode(data));
  }

  static Future<MosqueFence?> load(int mosqueId) async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return null;
    try {
      return parse(jsonDecode(raw), mosqueId);
    } on FormatException {
      return null;
    }
  }

  static Future<void> clear() => _storage.delete(key: _key);
}
