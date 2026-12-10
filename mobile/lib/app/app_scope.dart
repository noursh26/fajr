import 'package:flutter/material.dart';

import '../core/api/fajr_backend.dart';
import '../core/api/models.dart';
import '../core/ble/mosque_mesh_service.dart';
import '../core/passkey/passkey_service.dart';
import '../features/face/face_scan_screen.dart';
import 'checkin_engine.dart';

typedef FaceScanner = Future<FaceCapture?> Function(
  BuildContext context, {
  required FaceScanMode mode,
  required String title,
  FaceCaptureValidator? validator,
});

typedef PeerQrOpener = Future<CapturedBleSighting?> Function(BuildContext context, UserSession session);

/// Signed-in state shared by the whole app.
class SessionController extends ChangeNotifier {
  UserSession? _session;
  UserSession? get session => _session;

  void set(UserSession? s) {
    _session = s;
    notifyListeners();
  }
}

/// Services available to every screen. Tests swap in fakes.
class AppServices {
  final FajrBackend backend;
  final CheckinEngine checkin;
  final PasskeyCoordinator passkeys;
  final FaceScanner scanFace;
  final PeerQrOpener openPeerQr;
  final SessionController session;

  AppServices({
    required this.backend,
    required this.checkin,
    required this.passkeys,
    required this.scanFace,
    required this.openPeerQr,
    SessionController? session,
  }) : session = session ?? SessionController();
}

class AppScope extends InheritedWidget {
  final AppServices services;

  const AppScope({super.key, required this.services, required super.child});

  static AppServices of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope missing above this widget');
    return scope!.services;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => services != oldWidget.services;
}

extension AppContext on BuildContext {
  AppServices get services => AppScope.of(this);
}
