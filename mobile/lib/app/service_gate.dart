import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:geolocator/geolocator.dart';
import 'checkin_engine.dart';

/// Keep the session and sync worker mounted under the system readiness prompt.
class ServiceGate extends StatefulWidget {
  final DeviceCheckinEngine engine;
  final Widget child;
  const ServiceGate({super.key, required this.engine, required this.child});
  @override
  State<ServiceGate> createState() => _ServiceGateState();
}

class _ServiceGateState extends State<ServiceGate> with WidgetsBindingObserver {
  StreamSubscription<ServiceStatus>? location;
  StreamSubscription<BluetoothAdapterState>? adapter;
  bool requested = false, bleAllowed = false;
  bool checking = false, pending = false, gps = false, bluetooth = false, permission = false, precise = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _check(request: true);
    });
    location = Geolocator.getServiceStatusStream().listen((_) => _check(), onError: (_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check({bool request = false}) async {
    if (checking) {
      pending = true;
      requested = requested || request;
      return;
    }
    checking = true;
    try {
      gps = await Geolocator.isLocationServiceEnabled();
      if (request) await widget.engine.clock.ensureLocationPermission();
      final p = await Geolocator.checkPermission();
      permission = p == LocationPermission.always || p == LocationPermission.whileInUse;
      precise = !permission || await widget.engine.clock.hasPreciseLocation();
      final supported = await FlutterBluePlus.isSupported;
      if (supported && request) {
        bluetooth = await widget.engine.mesh.ensureBluetoothEnabled();
        bleAllowed = bluetooth;
      } else {
        bluetooth = !supported || (bleAllowed && FlutterBluePlus.adapterStateNow == BluetoothAdapterState.on);
      }
      if (supported && mounted) {
        adapter ??= FlutterBluePlus.adapterState.distinct().listen((s) {
          if (s == BluetoothAdapterState.on || s == BluetoothAdapterState.off) _check();
        }, onError: (_) {});
      }
    } catch (_) {
      bluetooth = false;
    } finally {
      checking = false;
      if (mounted) {
        setState(() {});
        if (pending) {
          pending = false;
          final again = requested;
          requested = false;
          unawaited(_check(request: again));
        }
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    location?.cancel();
    adapter?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final blocked = !gps || !bluetooth || !permission || !precise;
    return Stack(fit: StackFit.expand, children: [
      ExcludeSemantics(excluding: blocked, child: IgnorePointer(ignoring: blocked, child: widget.child)),
      if (blocked)
        Material(
            child: SafeArea(
                child: Center(
                    child: SingleChildScrollView(
                        padding: const EdgeInsets.all(28),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(!gps || !permission || !precise ? Icons.location_on_outlined : Icons.bluetooth_rounded,
                              size: 48, color: Theme.of(context).colorScheme.primary),
                          const SizedBox(height: 18),
                          Text(
                              !gps
                                  ? 'شغّل الموقع'
                                  : !permission
                                      ? 'اسمح بالوصول للموقع'
                                      : !precise
                                          ? 'فعّل الموقع الدقيق'
                                          : 'شغّل البلوتوث',
                              style: Theme.of(context).textTheme.headlineSmall),
                          const SizedBox(height: 12),
                          Text(
                              gps && permission && !precise
                                  ? 'التطبيق يرى موقعًا تقريبيًا فقط. افتح الإعدادات ← الأذونات ← الموقع وفعّل «استخدام الموقع الدقيق».'
                                  : 'نحتاج الموقع والبلوتوث للتحقّق من وجودك في المسجد. تبقى تسجيلاتك محفوظة أثناء ضبط الإعدادات.',
                              textAlign: TextAlign.center),
                          const SizedBox(height: 20),
                          FilledButton(
                              onPressed: () async {
                                if (!gps) {
                                  await Geolocator.openLocationSettings();
                                } else if (!permission || !precise) {
                                  await Geolocator.openAppSettings();
                                }
                                if (mounted) await _check(request: true);
                              },
                              child: Text(gps && permission && precise ? 'تفعيل البلوتوث' : 'فتح الإعدادات')),
                          TextButton(onPressed: () => _check(request: true), child: const Text('إعادة التحقّق')),
                          if (!bluetooth && gps && permission && precise)
                            TextButton(onPressed: Geolocator.openAppSettings, child: const Text('أذونات الأجهزة القريبة')),
                        ]))))),
    ]);
  }
}
