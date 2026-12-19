import 'package:material_ui/material_ui.dart';

import '../core/api/fajr_backend.dart';
import '../core/api/models.dart';
import '../core/ble/mosque_mesh_service.dart';
import '../core/passkey/passkey_service.dart';
import '../features/face/face_ring_camera.dart';
import '../features/face/face_scan_screen.dart';
import '../features/home/dawn_dial.dart';
import 'checkin_engine.dart';

typedef FaceScanner = Future<FaceCapture?> Function(
  BuildContext context, {
  required FaceScanMode mode,
  required String title,
  FaceCaptureValidator? validator,
});

/// A face scan that lives inside the Today circle (camera clipped to the circle). The circle's
/// ring is drawn by the Today screen; the scan reports its progress through [onStatus].
class FaceRingRequest {
  final FaceScanMode mode;
  final FaceCaptureValidator? validator;
  final void Function(FaceCapture capture) onCaptured;
  final void Function(FaceRingStatus status) onStatus;

  const FaceRingRequest({required this.mode, required this.onCaptured, required this.onStatus, this.validator});
}

typedef FaceRingBuilder = Widget Function(BuildContext context, FaceRingRequest request);

/// The peer QR inside the Today circle: scanning a friend's rotating code, or showing mine.
typedef PeerQrRingBuilder = Widget Function(
  BuildContext context, {
  required UserSession session,
  required bool showMine,
  required void Function(CapturedBleSighting sighting) onScanned,
});

Widget _cameraFaceRing(BuildContext context, FaceRingRequest request) => FaceRingCamera(request: request);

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
  final FaceRingBuilder faceRing;
  final PeerQrRingBuilder peerQrRing;
  final SessionController session;

  AppServices({
    required this.backend,
    required this.checkin,
    required this.passkeys,
    required this.scanFace,
    required this.peerQrRing,
    FaceRingBuilder? faceRing,
    SessionController? session,
  })  : faceRing = faceRing ?? _cameraFaceRing,
        session = session ?? SessionController();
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
