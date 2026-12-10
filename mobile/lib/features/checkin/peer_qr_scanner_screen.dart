import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/ble/mosque_mesh_service.dart';
import '../../core/crypto/ble_token_service.dart';
import '../../core/platform/screen_security_service.dart';
import '../../core/time/offline_clock_service.dart';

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

class _PeerQrScannerScreenState extends State<PeerQrScannerScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  Timer? _rotateTimer;
  String? _myQrUuid;
  int _secondsLeft = BleTokenService.bleSlotSeconds;
  bool _captured = false;

  @override
  void initState() {
    super.initState();
    ScreenSecurityService.enableScreenshotProtection();
    _tabs = TabController(length: 2, vsync: this);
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
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0C1B2A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0C1B2A),
        foregroundColor: Colors.white,
        title: const Text('التوثيق عبر رمز QR (أوفلاين)'),
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: const Color(0xFFC68627),
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          tabs: const [
            Tab(text: 'امسح رمز صديق / مشرف'),
            Tab(text: 'اعرض رمزي للآخرين'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              MobileScanner(onDetect: _onQrDetected),
              Container(
                width: 240,
                height: 240,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: const Color(0xFFC68627),
                    width: 3,
                  ),
                ),
              ),
            ],
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_myQrUuid != null)
                      QrImageView(
                        data: _myQrUuid!,
                        size: 220,
                        backgroundColor: Colors.white,
                      )
                    else
                      const Text('جاري تهيئة رمز المسجد...'),
                    const SizedBox(height: 16),
                    Text(
                      'يتجدد تلقائياً خلال $_secondsLeft ثانية لحماية المسجد',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF147A5C),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
