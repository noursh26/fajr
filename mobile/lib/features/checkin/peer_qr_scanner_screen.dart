import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/ble/mosque_mesh_service.dart';
import '../../core/crypto/ble_token_service.dart';
import '../../core/platform/screen_security_service.dart';
import '../../core/time/offline_clock_service.dart';
import '../../design/components.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';

/// Bidirectional Offline Peer QR Fallback Screen:
/// - Tab 1: Scan a nearby peer/supervisor's 15-second Rotating QR (`0xFA1A...`).
/// - Tab 2: Show THIS device's 15-second Rotating QR so nearby peers without BLE advertising can scan it!
class PeerQrScannerScreen extends StatefulWidget {
  final BleTokenService crypto;
  final OfflineClockService clock;
  final int mosqueId;
  final int userId;

  const PeerQrScannerScreen({
    super.key,
    required this.crypto,
    required this.clock,
    required this.mosqueId,
    required this.userId,
  });

  @override
  State<PeerQrScannerScreen> createState() => _PeerQrScannerScreenState();
}

class _PeerQrScannerScreenState extends State<PeerQrScannerScreen> {
  int _tab = 0;
  Timer? _rotateTimer;
  String? _myQrUuid;
  bool _loaded = false;
  int _secondsLeft = BleTokenService.bleSlotSeconds;
  bool _captured = false;

  @override
  void initState() {
    super.initState();
    ScreenSecurityService.enableScreenshotProtection();
    _refreshMyQr();
    _rotateTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _refreshMyQr();
    });
  }

  Future<void> _refreshMyQr() async {
    final seed = await widget.crypto.readBleSeed();
    final nowMs = await widget.clock.currentMonotonicUtcMs();
    final nowSec = nowMs ~/ 1000;
    final left = BleTokenService.bleSlotSeconds -
        (nowSec % BleTokenService.bleSlotSeconds);

    String? uuid;
    if (seed != null) {
      uuid = await widget.crypto.generateRotatingBleUuid(
        seedHex: seed,
        mosqueId: widget.mosqueId,
        userId: widget.userId,
        unixSecondsUtc: nowSec,
      );
    }

    if (mounted) {
      setState(() {
        _myQrUuid = uuid;
        _loaded = true;
        _secondsLeft = left;
      });
    }
  }

  Future<void> _onQrDetected(BarcodeCapture capture) async {
    if (_captured) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim().toLowerCase() ?? '';
      if (raw.startsWith('fa1a') && raw.length == 36) {
        _captured = true;
        final nowMs = await widget.clock.currentMonotonicUtcMs();
        final slot = (nowMs ~/ 1000) ~/ BleTokenService.bleSlotSeconds;
        if (!mounted) return;
        Navigator.of(context).pop(
          CapturedBleSighting(
            ephemeralUuid: raw,
            rssi: -50, // Direct visual proximity inside mosque hall!
            timeSlot: slot,
            observedAtUtcMs: nowMs,
          ),
        );
        return;
      }
    }
  }

  @override
  void dispose() {
    ScreenSecurityService.disableScreenshotProtection();
    _rotateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        leadingWidth: 44 + Gap.screen,
        leading: Padding(
          padding: const EdgeInsetsDirectional.only(start: Gap.screen),
          child: Center(child: FajrIconButton(icon: Icons.close_rounded, semanticLabel: 'إغلاق', onPressed: () => Navigator.of(context).maybePop())),
        ),
        title: const Text('رمز QR'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.screen),
          child: Column(children: [
            FajrSegmented<int>(
              segments: const [(0, 'امسح رمز صديق'), (1, 'اعرض رمزي')],
              value: _tab,
              onChanged: (v) => setState(() => _tab = v),
            ),
            const SizedBox(height: Gap.lg),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, const Duration(milliseconds: 300)),
                switchInCurve: Motion.enter,
                child: _tab == 0 ? _scanner(p, t) : _myCode(p, t),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _scanner(FajrPalette p, TextTheme t) {
    return Column(key: const ValueKey('scan'), children: [
      Text('وجّه الكاميرا إلى رمز QR على هاتف صديق أو المشرف بجانبك.', style: t.bodyMedium, textAlign: TextAlign.center),
      const SizedBox(height: Gap.lg),
      AspectRatio(
        aspectRatio: 1,
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: continuous(Radii.card)),
          child: Stack(fit: StackFit.expand, children: [
            MobileScanner(onDetect: _onQrDetected),
            Padding(
              padding: const EdgeInsets.all(40),
              child: DecoratedBox(decoration: ShapeDecoration(shape: continuous(Radii.tile, side: BorderSide(color: p.accent, width: 3)))),
            ),
          ]),
        ),
      ),
    ]);
  }

  Widget _myCode(FajrPalette p, TextTheme t) {
    return Column(key: const ValueKey('mine'), children: [
      Text('دع من حولك يمسح هذا الرمز ليثبتوا حضورهم.', style: t.bodyMedium, textAlign: TextAlign.center),
      const SizedBox(height: Gap.lg),
      Container(
        padding: const EdgeInsets.all(Gap.lg),
        decoration: ShapeDecoration(color: Colors.white, shape: continuous(Radii.card)),
        child: _myQrUuid != null
            ? QrImageView(data: _myQrUuid!, size: 220, backgroundColor: Colors.white)
            : SizedBox(
                width: 220,
                height: 220,
                child: Center(
                  child: _loaded
                      ? Padding(
                          padding: const EdgeInsets.all(Gap.md),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.cloud_off_rounded, size: 36, color: p.secondaryLabel),
                              const SizedBox(height: Gap.sm),
                              Text(
                                'يلزم اتصال واحد بالإنترنت بعد تسجيل الدخول لتفعيل رمز QR.',
                                style: t.bodySmall?.copyWith(color: const Color(0xFF15242F)),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        )
                      : const CircularProgressIndicator.adaptive(),
                ),
              ),
      ),
      if (_myQrUuid != null) ...[
        const SizedBox(height: Gap.lg),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          ProgressRing(value: _secondsLeft / BleTokenService.bleSlotSeconds, size: 28, stroke: 4),
          const SizedBox(width: Gap.xs),
          Text('يتجدد خلال $_secondsLeft ثانية', style: t.titleSmall),
        ]),
      ],
    ]);
  }
}
