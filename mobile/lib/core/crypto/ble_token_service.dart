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

  // Use a domain-separated key so pending biometric vectors and GPS coordinates
  // are not stored as plaintext in SQLite or its journal.
  Future<SecretKey> _queueKey() async {
    final seed = await (await getOrCreateDeviceKeyPair()).extractPrivateKeyBytes();
    return Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: SecretKey(seed),
      info: utf8.encode('fajr/outbox/v2'),
    );
  }

  static final _aes = AesGcm.with256bits();

  Future<String> sealRecord(String key, String payload) async {
    final signed = jsonEncode([payload, await signPayloadBase64(payload)]);
    final box = await _aes.encrypt(utf8.encode(signed), secretKey: await _queueKey(), aad: utf8.encode(key));
    return 'v2.${base64Encode(box.concatenation())}';
  }

  Future<(String, String)> openRecord(String key, String value) async {
    // Older versions queued plain JSON. Keep those records uploadable.
    if (!value.startsWith('v2.')) return (value, await signPayloadBase64(value));
    final box = SecretBox.fromConcatenation(base64Decode(value.substring(3)),
        nonceLength: _aes.nonceLength, macLength: _aes.macAlgorithm.macLength);
    final bytes = await _aes.decrypt(box, secretKey: await _queueKey(), aad: utf8.encode(key));
    final pair = jsonDecode(utf8.decode(bytes)) as List;
    return (pair.first as String, pair.last as String);
  }

  Future<void> clearAccountData() async {
    await _storage.delete(key: _selfCentroidKey);
    await _storage.delete(key: _bleSeedKey);
    await _storage.delete(key: 'fajr_self_face_model');
  }

  Future<void> saveBleSeed(String seedHex) async {
    await _storage.write(key: _bleSeedKey, value: seedHex);
  }

  Future<String?> readBleSeed() => _storage.read(key: _bleSeedKey);

  /// Reject unrelated, malformed and stale observations locally. Only the server
  /// has the other device's key to authenticate the MAC and establish quorum.
  static bool matchesPeerHeader(String uuid, {required int mosqueId, required int userId, required int slot}) {
    if (!RegExp(r'^fa1a[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$').hasMatch(uuid)) {
      return false;
    }
    final hex = uuid.replaceAll('-', '');
    final mosque = int.parse(hex.substring(4, 8), radix: 16);
    final peer = int.parse(hex.substring(8, 14), radix: 16);
    final sent = int.parse(hex.substring(14, 20), radix: 16);
    final delta = (sent - (slot & 0xFFFFFF)).abs();
    return mosque == (mosqueId & 0xFFFF) && peer > 0 && peer != (userId & 0xFFFFFF) &&
        (delta <= 2 || delta >= 0x1000000 - 2);
  }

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

  // Keep the owner and model with the vector in one encrypted write. Older
  // unowned vectors must be verified via the signed-in user's guard template.
  Future<void> saveSelfFaceCentroid(int userId, List<double> centroid, String model) =>
      _storage.write(key: _selfCentroidKey, value: jsonEncode({'owner': userId, 'model': model, 'vector': centroid}));

  Future<(List<double>?, String?)> readSelfFaceCentroid(int? userId) async {
    final raw = await _storage.read(key: _selfCentroidKey);
    if (userId == null || raw == null) return (null, null);
    final entry = jsonDecode(raw);
    if (entry is! Map || entry['owner'] != userId) return (null, null);
    return ((entry['vector'] as List).map((e) => (e as num).toDouble()).toList(), entry['model'] as String);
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
