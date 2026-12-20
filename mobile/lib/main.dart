import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:workmanager/workmanager.dart';

import 'app/app.dart';
import 'app/app_scope.dart';
import 'app/checkin_engine.dart';
import 'core/api/http_fajr_backend.dart';
import 'core/ble/mosque_mesh_service.dart';
import 'core/mesh/mesh_pack_vault.dart';
import 'core/crypto/ble_token_service.dart';
import 'core/passkey/passkey_service.dart';
import 'core/sync/offline_outbox_service.dart';
import 'core/time/offline_clock_service.dart';
import 'features/checkin/peer_qr_ring.dart';
import 'features/face/face_scan_screen.dart';

const _apiUrl = String.fromEnvironment('FAJR_API_URL', defaultValue: kDebugMode ? 'http://10.0.2.2:8000/api/v1' : 'https://fajr.nourxtech.com/api/v1');
const _bgSyncTaskName = 'fajr_background_outbox_sync';

@pragma('vm:entry-point')
void fajrBackgroundDispatcher() {
  WidgetsFlutterBinding.ensureInitialized();
  Workmanager().executeTask((task, inputData) async {
    try {
      const storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
      final rawSession = await storage.read(key: 'fajr_session_json');
      if (rawSession == null || rawSession.isEmpty) return true;
      final parsed = (jsonDecode(rawSession) as Map).cast<String, dynamic>();
      final token = parsed['token'] as String?;
      final userId = (parsed['user_id'] as num?)?.toInt();
      if (token == null || token.isEmpty || userId == null) return true;

      final outbox = OfflineOutboxService(apiBaseUrl: _apiUrl, crypto: BleTokenService());
      outbox.setAuthToken(token, userId: userId);
      final report = await outbox.flushOutboxDetailed();
      if (report.selfOutcome != null) {
        await DeviceCheckinEngine.persistSyncedSelfOutcome(userId: userId, outcome: report.selfOutcome!);
      }
      return await outbox.pendingOutboxCount() == 0;
    } catch (_) {
      return false;
    }
  });
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  Workmanager().initialize(fajrBackgroundDispatcher);
  Workmanager().registerPeriodicTask(
    'fajrPeriodicSync',
    _bgSyncTaskName,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
  );

  final crypto = BleTokenService();
  final clock = OfflineClockService();
  final mesh = MosqueMeshService(crypto);
  final outbox = OfflineOutboxService(apiBaseUrl: _apiUrl, crypto: crypto);
  final meshVault = MeshPackVault();
  final backend = HttpFajrBackend(apiBaseUrl: _apiUrl, crypto: crypto, clock: clock, outbox: outbox, meshVault: meshVault);
  mesh.relay = MeshPackRelay(vault: meshVault, apply: backend.applyRelayedPack);

  final services = AppServices(
    backend: backend,
    checkin: DeviceCheckinEngine(crypto: crypto, clock: clock, mesh: mesh, outbox: outbox),
    passkeys: PasskeyCoordinator(backend: backend, vault: DevicePasskeyVault()),
    scanFace: (context, {required mode, required title, validator}) =>
        scanFace(context, mode: mode, title: title, validator: validator),
    peerQrRing: (context, {required session, required showMine, required onScanned}) => PeerQrRing(
      crypto: crypto,
      clock: clock,
      mosqueId: session.mosqueId,
      userId: session.userId,
      showMine: showMine,
      onScanned: onScanned,
    ),
  );

  runApp(FajrApp(services: services));
}
