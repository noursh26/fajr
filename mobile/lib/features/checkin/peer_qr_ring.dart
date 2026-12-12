import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/ble/mosque_mesh_service.dart';
import '../../core/crypto/ble_token_service.dart';
import '../../core/platform/screen_security_service.dart';
import '../../core/time/offline_clock_service.dart';
import '../../design/tokens.dart';

/// The rotating peer QR inside the Today circle. Scanning: the camera fills the circle and a
/// valid friend's code is taken at once. Showing mine: a white disc with my 15-second code,
/// with a thin arc that runs down until it changes. Screenshots are blocked meanwhile.
class PeerQrRing extends StatefulWidget {
  final BleTokenService crypto;
  final OfflineClockService clock;
  final int mosqueId;
  final int userId;
  final bool showMine;
  final void Function(CapturedBleSighting sighting) onScanned;

  const PeerQrRing({
    super.key,
    required this.crypto,
    required this.clock,
    required this.mosqueId,
    required this.userId,
    required this.showMine,
    required this.onScanned,
  });

  @override
  State<PeerQrRing> createState() => _PeerQrRingState();
}

class _PeerQrRingState extends State<PeerQrRing> {
  Timer? _rotate;
  String? _mine;
  bool _loaded = false;
  bool _captured = false;

  @override
  void initState() {
    super.initState();
    ScreenSecurityService.enableScreenshotProtection();
    _refresh();
    _rotate = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  Future<void> _refresh() async {
    final seed = await widget.crypto.readBleSeed();
    final nowSec = (await widget.clock.currentMonotonicUtcMs()) ~/ 1000;
    String? uuid;
    if (seed != null) {
      uuid = await widget.crypto.generateRotatingBleUuid(
        seedHex: seed,
        mosqueId: widget.mosqueId,
        userId: widget.userId,
        unixSecondsUtc: nowSec,
      );
    }
    if (!mounted) return;
    setState(() {
      _mine = uuid;
      _loaded = true;
    });
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_captured) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue?.trim().toLowerCase() ?? '';
      if (raw.startsWith('fa1a') && raw.length == 36 && raw != _mine?.toLowerCase()) {
        _captured = true;
        final nowMs = await widget.clock.currentMonotonicUtcMs();
        if (!mounted) return;
        widget.onScanned(CapturedBleSighting(
          ephemeralUuid: raw,
          rssi: -50, // seen with the camera: within arm's reach
          timeSlot: (nowMs ~/ 1000) ~/ BleTokenService.bleSlotSeconds,
          observedAtUtcMs: nowMs,
        ));
        return;
      }
    }
  }

  @override
  void dispose() {
    ScreenSecurityService.disableScreenshotProtection();
    _rotate?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return ClipOval(
      child: AnimatedSwitcher(
        duration: Motion.of(context, const Duration(milliseconds: 380)),
        switchInCurve: Motion.enter,
        transitionBuilder: (c, a) => FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.9, end: 1.0).animate(a), child: c)),
        child: widget.showMine
            ? ColoredBox(
                key: const ValueKey('mine'),
                color: Colors.white,
                child: Center(
                  child: _mine != null
                      ? FractionallySizedBox(
                          widthFactor: 0.64,
                          heightFactor: 0.64,
                          child: QrImageView(data: _mine!, backgroundColor: Colors.white, padding: EdgeInsets.zero),
                        )
                      : _loaded
                          ? const Padding(
                              padding: EdgeInsets.all(Gap.xl),
                              child: Text(
                                'يلزم اتصال واحد بالإنترنت لتفعيل رمزك',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Color(0xFF15242F), fontWeight: FontWeight.w700),
                              ),
                            )
                          : const CircularProgressIndicator.adaptive(),
                ),
              )
            : Stack(key: const ValueKey('scan'), fit: StackFit.expand, children: [
                MobileScanner(onDetect: _onDetect),
                Center(
                  child: FractionallySizedBox(
                    widthFactor: 0.5,
                    heightFactor: 0.5,
                    child: DecoratedBox(decoration: ShapeDecoration(shape: continuous(Radii.tile, side: BorderSide(color: p.accent, width: 3)))),
                  ),
                ),
              ]),
      ),
    );
  }
}
