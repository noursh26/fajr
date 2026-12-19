import 'dart:async';

import 'package:material_ui/material_ui.dart';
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
  bool _reading = false;
  bool _invalid = false;
  int? _slot;

  @override
  void initState() {
    super.initState();
    ScreenSecurityService.enableScreenshotProtection();
    _refresh();
    _rotate = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void didUpdateWidget(PeerQrRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showMine != oldWidget.showMine) {
      _invalid = false;
      _refresh();
    }
  }

  Future<void> _refresh() async {
    if (!widget.showMine) return;
    final nowSec = (await widget.clock.currentMonotonicUtcMs()) ~/ 1000;
    final slot = nowSec ~/ BleTokenService.bleSlotSeconds;
    if (slot == _slot && _mine != null) return;
    final seed = await widget.crypto.readBleSeed();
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
      _slot = slot;
      _mine = uuid;
      _loaded = true;
    });
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_captured || _reading || widget.showMine || capture.barcodes.isEmpty) return;
    _reading = true;
    try {
      final nowMs = await widget.clock.currentMonotonicUtcMs();
      if (!mounted || widget.showMine) return;
      final slot = nowMs ~/ 1000 ~/ BleTokenService.bleSlotSeconds;
      for (final b in capture.barcodes) {
        final raw = b.rawValue?.trim().toLowerCase() ?? '';
        if (!BleTokenService.matchesPeerHeader(raw, mosqueId: widget.mosqueId, userId: widget.userId, slot: slot)) continue;
        final seed = await widget.crypto.readBleSeed();
        if (seed != null && raw.startsWith('fa1b')) {
          final sent = int.parse(raw.replaceAll('-', '').substring(4, 10), radix: 16);
          var drift = (sent - slot) & 0xFFFFFF;
          if (drift > 0x7FFFFF) drift -= 0x1000000;
          final mine = await widget.crypto.generateRotatingBleUuid(
              seedHex: seed,
              mosqueId: widget.mosqueId,
              userId: widget.userId,
              unixSecondsUtc: (slot + drift) * BleTokenService.bleSlotSeconds);
          if (raw == mine) continue;
        }
        if (!mounted || widget.showMine) return;
        _captured = true;
        widget.onScanned(CapturedBleSighting(
          ephemeralUuid: raw,
          rssi: -50,
          timeSlot: slot,
          observedAtUtcMs: nowMs,
        ));
        return;
      }
      if (!_invalid) setState(() => _invalid = true);
    } finally {
      _reading = false;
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
        duration: Motion.of(context, Motion.fast),
        switchInCurve: Motion.enter,
        transitionBuilder: (c, a) =>
            FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.9, end: 1.0).animate(a), child: c)),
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
                if (_invalid)
                  Align(
                      alignment: const Alignment(0, 0.6),
                      child: Semantics(
                        liveRegion: true,
                        child: Container(
                          padding: const EdgeInsets.all(Gap.xs),
                          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14)),
                          child: Text('امسح رمزًا حديثًا من مسجدك', style: Theme.of(context).textTheme.labelSmall),
                        ),
                      )),
                Center(
                  child: FractionallySizedBox(
                    widthFactor: 0.5,
                    heightFactor: 0.5,
                    child: DecoratedBox(
                        decoration:
                            ShapeDecoration(shape: continuous(Radii.tile, side: BorderSide(color: p.accent, width: 3)))),
                  ),
                ),
              ]),
      ),
    );
  }
}
