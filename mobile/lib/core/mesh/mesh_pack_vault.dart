import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the vault keeps its three values. Secure storage on a phone, a map in tests.
abstract class MeshVaultStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureMeshVaultStorage implements MeshVaultStorage {
  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));

  const SecureMeshVaultStorage();

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {}
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {}
  }
}

class MemoryMeshVaultStorage implements MeshVaultStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// A sealed mosque pack, exactly as the server issued it.
class SealedMeshPack {
  final int mosqueId;
  final int issuedAtMs;

  /// The envelope's JSON text: the bytes a phone relays, unchanged.
  final String raw;

  const SealedMeshPack({required this.mosqueId, required this.issuedAtMs, required this.raw});

  Uint8List get bytes => Uint8List.fromList(utf8.encode(raw));

  static SealedMeshPack? parse(String raw) {
    try {
      final j = (jsonDecode(raw) as Map).cast<String, dynamic>();
      if (j['v'] != MeshPackVault.version) return null;
      return SealedMeshPack(
        mosqueId: (j['mosque_id'] as num).toInt(),
        issuedAtMs: (j['issued_at_ms'] as num).toInt(),
        raw: raw,
      );
    } catch (_) {
      return null;
    }
  }
}

/// The phone's copy of its mosque's sealed pack, and the checks for a pack a friend's
/// phone relays over Bluetooth (see `backend/app/Services/MeshPackService.php`).
///
/// A relayed pack is taken only if the server's Ed25519 signature holds, it is for this
/// mosque, it opens with this mosque's key, and it is newer than the one held. A phone
/// that relays it can neither read it (it is AES-256-GCM under the mosque's key, which
/// only members hold) nor change it (any edit breaks the signature).
class MeshPackVault {
  static const version = 1;
  static const _context = 'fajr-mesh-pack';
  static const _keyKey = 'fajr_mesh_key';
  static const _pubKey = 'fajr_mesh_server_pub';
  static const _sealedKey = 'fajr_mesh_sealed';

  /// Beacon UUIDs start with these two bytes; presence UUIDs start with `fa1a`.
  static const beaconPrefix = 'fa1b';

  final MeshVaultStorage _storage;

  MeshPackVault({MeshVaultStorage? storage}) : _storage = storage ?? const SecureMeshVaultStorage();

  /// Stores what the server sent with the offline pack: the mosque's key, the server's
  /// public key, and the current sealed pack.
  Future<void> saveFromServer(Map<String, dynamic> mesh) async {
    final key = mesh['key'];
    final pub = mesh['server_public_key'];
    final sealed = mesh['sealed'];
    if (key is! String || pub is! String || sealed is! Map) return;
    await _storage.write(_keyKey, key);
    await _storage.write(_pubKey, pub);
    final raw = jsonEncode(sealed);
    if (SealedMeshPack.parse(raw) != null) await _storage.write(_sealedKey, raw);
  }

  Future<void> clear() async {
    await _storage.delete(_keyKey);
    await _storage.delete(_pubKey);
    await _storage.delete(_sealedKey);
  }

  Future<SealedMeshPack?> current() async {
    final raw = await _storage.read(_sealedKey);
    return raw == null ? null : SealedMeshPack.parse(raw);
  }

  Future<List<int>?> _key() async {
    final b64 = await _storage.read(_keyKey);
    if (b64 == null) return null;
    try {
      final key = base64Decode(b64);
      return key.length == 32 ? key : null;
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------------ beacon

  /// The UUID this phone shows nearby while it serves its pack:
  /// `fa1b | tag(4) | issued_at seconds(6) | mac(4)`. The tag and the mac are keyed by
  /// the mosque's key and the current BLE slot, so only members of this mosque can tell
  /// what it is, and it changes every slot like the presence UUID.
  Future<String?> beaconUuid({required int slot}) async {
    final pack = await current();
    final key = await _key();
    if (pack == null || key == null) return null;
    final issuedSec = pack.issuedAtMs ~/ 1000;
    final bytes = Uint8List(16)
      ..[0] = 0xfa
      ..[1] = 0x1b;
    bytes.setRange(2, 6, await _mac(key, 'beacon|$slot'));
    for (var i = 0; i < 6; i++) {
      bytes[6 + i] = (issuedSec >> (8 * (5 - i))) & 0xff;
    }
    bytes.setRange(12, 16, await _mac(key, 'beacon|$slot|$issuedSec'));
    return _uuid(bytes);
  }

  /// The pack version a nearby beacon announces, or null if it is not a beacon of this
  /// mosque (another mosque, a stale slot, or made up).
  Future<int?> beaconIssuedSec(String uuid, {required int slot}) async {
    final hex = uuid.replaceAll('-', '').toLowerCase();
    if (hex.length != 32 || !hex.startsWith(beaconPrefix)) return null;
    final key = await _key();
    if (key == null) return null;
    final bytes = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    var issuedSec = 0;
    for (var i = 0; i < 6; i++) {
      issuedSec = (issuedSec << 8) | bytes[6 + i];
    }
    // A phone keeps serving for a while after its sweep, so its beacon can be a few slots old.
    for (var s = slot + 1; s >= slot - 4; s--) {
      if (!_same(bytes.sublist(2, 6), await _mac(key, 'beacon|$s'))) continue;
      if (_same(bytes.sublist(12, 16), await _mac(key, 'beacon|$s|$issuedSec'))) return issuedSec;
    }
    return null;
  }

  /// Whether a beacon announces a pack newer than the one this phone holds.
  Future<bool> isNewer(int issuedSec) async {
    final pack = await current();
    return pack == null || issuedSec > pack.issuedAtMs ~/ 1000;
  }

  // ------------------------------------------------------------------ open

  /// Verifies and opens a relayed pack. Returns its content, or null for anything forged,
  /// edited, sealed for another mosque, or not newer than the pack this phone holds.
  Future<Map<String, dynamic>?> openRelayed(Uint8List bytes) async {
    final String raw;
    try {
      raw = utf8.decode(bytes);
    } catch (_) {
      return null;
    }
    final incoming = SealedMeshPack.parse(raw);
    final held = await current();
    if (incoming == null || held == null) return null;
    if (incoming.mosqueId != held.mosqueId || incoming.issuedAtMs <= held.issuedAtMs) return null;
    return open(raw);
  }

  /// Verifies the signature and decrypts [raw]; null if either fails.
  Future<Map<String, dynamic>?> open(String raw) async {
    try {
      final key = await _key();
      final pubB64 = await _storage.read(_pubKey);
      if (key == null || pubB64 == null) return null;
      final j = (jsonDecode(raw) as Map).cast<String, dynamic>();
      final mosqueId = (j['mosque_id'] as num).toInt();
      final issuedAt = (j['issued_at_ms'] as num).toInt();
      final nonce = base64Decode(j['nonce'] as String);
      final ct = base64Decode(j['ct'] as String);
      final sig = base64Decode(j['sig'] as String);
      if (nonce.length != 12 || ct.length < 16 || sig.length != 64) return null;

      final ad = utf8.encode('$_context|v$version|$mosqueId|$issuedAt');
      final signed = <int>[...ad, ...utf8.encode('|'), ...nonce, ...ct];
      final ok = await Ed25519().verify(
        signed,
        signature: Signature(sig, publicKey: SimplePublicKey(base64Decode(pubB64), type: KeyPairType.ed25519)),
      );
      if (!ok) return null;

      final zipped = await AesGcm.with256bits().decrypt(
        SecretBox(ct.sublist(0, ct.length - 16), nonce: nonce, mac: Mac(ct.sublist(ct.length - 16))),
        secretKey: SecretKey(key),
        aad: ad,
      );
      return (jsonDecode(utf8.decode(gzip.decode(zipped))) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// Keeps a relayed pack that [openRelayed] accepted, so this phone relays it on too.
  Future<void> keepRelayed(Uint8List bytes) async {
    await _storage.write(_sealedKey, utf8.decode(bytes));
  }

  // ------------------------------------------------------------------ helpers

  static Future<List<int>> _mac(List<int> key, String message) async {
    final mac = await Hmac.sha256().calculateMac(utf8.encode('$_context|$message'), secretKey: SecretKey(key));
    return mac.bytes.sublist(0, 4);
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static String _uuid(Uint8List b) {
    final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
