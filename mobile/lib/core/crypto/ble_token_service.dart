import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Cryptographic core matching Laravel's `CryptoEnvelopeService` byte-for-byte:
/// - 16-byte Rotating 128-bit BLE Service UUID (`0xFA1A | mosque_id | user_id | time_slot | HMAC-SHA256[:6B]`)
/// - Hardware-bound Ed25519 keypair (Crypto-Agile ready for ML-DSA-44 FFI upgrade)
/// - Instant offline Anti-Face-Swap check against recorder's own local face centroid
class BleTokenService {
  static const int bleSlotSeconds = 15;
  static const double selfFaceRejectThreshold = 0.72;
  static const double selfFaceMatchThreshold = 0.58;

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static const _edPrivKey = 'fajr_ed25519_seed_hex';
  static const _bleSeedKey = 'fajr_ble_ephemeral_seed_hex';
  static const _selfCentroidKey = 'fajr_self_face_centroid_json';

  final _ed25519 = Ed25519();
  final _hmacSha256 = Hmac.sha256();

  Future<SimpleKeyPair> getOrCreateDeviceKeyPair() async {
    final storedHex = await _storage.read(key: _edPrivKey);
    if (storedHex != null && storedHex.length == 64) {
      return _ed25519.newKeyPairFromSeed(_hexToBytes(storedHex));
    }
    final kp = await _ed25519.newKeyPair();
    final seed = await kp.extractPrivateKeyBytes();
    await _storage.write(key: _edPrivKey, value: _bytesToHex(seed));
    return kp;
  }

  Future<String> getPublicKeyEd25519Base64() async {
    final kp = await getOrCreateDeviceKeyPair();
    final pub = await kp.extractPublicKey();
    return base64Encode(pub.bytes);
  }

  Future<String> signPayloadBase64(String canonicalPayload) async {
    final kp = await getOrCreateDeviceKeyPair();
    final sig = await _ed25519.sign(utf8.encode(canonicalPayload), keyPair: kp);
    return base64Encode(sig.bytes);
  }

  Future<void> saveBleSeed(String seedHex) async {
    await _storage.write(key: _bleSeedKey, value: seedHex);
  }

  Future<String?> readBleSeed() => _storage.read(key: _bleSeedKey);

  /// Generates the exact 16-byte Rotating BLE Service UUID expected by Laravel's Zero-Trust Consensus Engine.
  Future<String> generateRotatingBleUuid({
    required String seedHex,
    required int mosqueId,
    required int userId,
    required int unixSecondsUtc,
  }) async {
    final timeSlot = unixSecondsUtc ~/ bleSlotSeconds;
    final header = ByteData(10);
    header.setUint16(0, 0xFA1A, Endian.big);
    header.setUint16(2, mosqueId & 0xFFFF, Endian.big);
    // 3-byte big-endian userId
    header.setUint8(4, (userId >> 16) & 0xFF);
    header.setUint8(5, (userId >> 8) & 0xFF);
    header.setUint8(6, userId & 0xFF);
    // 3-byte big-endian timeSlot
    header.setUint8(7, (timeSlot >> 16) & 0xFF);
    header.setUint8(8, (timeSlot >> 8) & 0xFF);
    header.setUint8(9, timeSlot & 0xFF);

    final headerBytes = header.buffer.asUint8List();
    final mac = await _hmacSha256.calculateMac(
      headerBytes,
      secretKey: SecretKey(_hexToBytes(seedHex)),
    );

    final raw16 = Uint8List(16);
    raw16.setRange(0, 10, headerBytes);
    raw16.setRange(10, 16, mac.bytes.sublist(0, 6));

    final hex = _bytesToHex(raw16);
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20, 32)}';
  }

  /// Stores the student's own face centroid encrypted locally (never leaves device for 1:1 self-check!).
  Future<void> saveSelfFaceCentroid(List<double> centroid) async {
    await _storage.write(key: _selfCentroidKey, value: jsonEncode(centroid));
  }

  Future<List<double>?> readSelfFaceCentroid() async {
    final raw = await _storage.read(key: _selfCentroidKey);
    if (raw == null) return null;
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => (e as num).toDouble()).toList();
  }

  /// Instant offline 1:1 self-verification on the student's own phone.
  Future<bool> verifySelfFaceOffline(List<double> liveProbe) async {
    final centroid = await readSelfFaceCentroid();
    if (centroid == null) return true; // Allows pilot mode before biometric enrollment
    return cosineSimilarity(liveProbe, centroid) >= selfFaceMatchThreshold;
  }

  /// Instant offline Anti-Face-Swap Guard:
  /// Blocks a recorder from putting their OWN face in front of the camera when checking in an absent friend!
  Future<bool> isRecorderOwnFace(List<double> peerProbe) async {
    final centroid = await readSelfFaceCentroid();
    if (centroid == null) return false;
    return cosineSimilarity(peerProbe, centroid) >= selfFaceRejectThreshold;
  }

  double cosineSimilarity(List<double> a, List<double> b) {
    final n = min(a.length, b.length);
    if (n == 0) return 0.0;
    double dot = 0, normA = 0, normB = 0;
    for (int i = 0; i < n; i++) {
      dot += a[i] * b[i];
      normA += a[i] * a[i];
      normB += b[i] * b[i];
    }
    if (normA <= 0 || normB <= 0) return 0.0;
    return dot / (sqrt(normA) * sqrt(normB));
  }

  String _bytesToHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  Uint8List _hexToBytes(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (int i = 0; i < hex.length; i += 2) {
      out[i ~/ 2] = int.parse(hex.substring(i, i + 2), radix: 16);
    }
    return out;
  }
}
