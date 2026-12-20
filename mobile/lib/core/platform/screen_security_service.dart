import 'package:flutter/services.dart';

/// Native Platform Bridge for:
/// 1. `FLAG_SECURE` screen-capture protection on QR and face capture screens (Android).
/// 2. Hardware `SystemClock.elapsedRealtime()` & `BOOT_COUNT` snapshot for tamper-proof offline clocks.
class ScreenSecurityService {
  static const _screenChannel = MethodChannel('app.fajr/screen_security');
  static const _clockChannel = MethodChannel('app.fajr/monotonic_clock');
  static const _bleChannel = MethodChannel('app.fajr/ble_mesh');

  // Face and QR routes can overlap during navigation.
  static int _protectedViews = 0;

  static Future<void> enableScreenshotProtection() async {
    if (++_protectedViews != 1) return;
    try {
      await _screenChannel.invokeMethod('enableSecure');
    } catch (_) {
      // Non-Android / emulator safe no-op
    }
  }

  static Future<void> disableScreenshotProtection() async {
    if (_protectedViews == 0 || --_protectedViews != 0) return;
    try {
      await _screenChannel.invokeMethod('disableSecure');
    } catch (_) {}
  }

  /// Checks Android's `LocationManager` natively without triggering Play Services dialogs.
  /// Returns true on non-Android platforms or if the bridge is unavailable.
  static Future<bool> isLocationServiceEnabled() async {
    try {
      final enabled = await _bleChannel.invokeMethod<bool>('isLocationEnabled');
      return enabled ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Returns hardware `(elapsedRealtimeMs, bootCount)` on Android, or null on unsupported platforms.
  static Future<({int elapsedRealtimeMs, int bootCount})?> getHardwareMonotonicSnapshot() async {
    try {
      final map = await _clockChannel.invokeMapMethod<String, dynamic>('getMonotonicSnapshot');
      if (map == null) return null;
      return (
        elapsedRealtimeMs: (map['elapsed_realtime_ms'] as num).toInt(),
        bootCount: (map['boot_count'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }
}
