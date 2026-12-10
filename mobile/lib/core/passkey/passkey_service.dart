import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import '../api/fajr_backend.dart';
import '../api/models.dart';

/// Thin abstraction over the phone's key storage + biometric prompt, so the
/// passkey flows can be unit-tested with an in-memory vault.
abstract class PasskeyVault {
  /// Whether this phone can protect a key with biometrics or a screen lock.
  Future<bool> isSupported();

  /// Asks the OS to verify the owner (fingerprint / face / screen lock). Returns false if cancelled.
  Future<bool> authenticate(String reason);

  /// Creates (or replaces) the passkey key pair and returns the base64 public key.
  Future<String> createKey();

  /// Signs [message] with the stored passkey key. Call only after [authenticate].
  Future<String> sign(String message);

  Future<StoredPasskey?> stored();
  Future<void> save(StoredPasskey passkey);
  Future<void> clear();
}

class StoredPasskey {
  final String credentialId;
  final String displayName;
  final String username;

  const StoredPasskey({required this.credentialId, required this.displayName, required this.username});

  Map<String, dynamic> toJson() => {'credential_id': credentialId, 'display_name': displayName, 'username': username};

  factory StoredPasskey.fromJson(Map<String, dynamic> j) => StoredPasskey(
        credentialId: j['credential_id'] as String,
        displayName: j['display_name'] as String? ?? '',
        username: j['username'] as String? ?? '',
      );
}

/// Production vault: Ed25519 seed in the Android Keystore-backed / iOS Keychain secure storage,
/// gated by `local_auth` (fingerprint, Face ID, or device PIN as fallback).
class DevicePasskeyVault implements PasskeyVault {
  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const _seedKey = 'fajr_passkey_seed_b64';
  static const _metaKey = 'fajr_passkey_meta';

  final LocalAuthentication _auth;
  final Ed25519 _ed = Ed25519();

  DevicePasskeyVault({LocalAuthentication? auth}) : _auth = auth ?? LocalAuthentication();

  @override
  Future<bool> isSupported() async {
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(stickyAuth: true, biometricOnly: false),
      );
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String> createKey() async {
    final kp = await _ed.newKeyPair();
    final seed = await kp.extractPrivateKeyBytes();
    await _storage.write(key: _seedKey, value: base64Encode(seed));
    final pub = await kp.extractPublicKey();
    return base64Encode(pub.bytes);
  }

  @override
  Future<String> sign(String message) async {
    final seedB64 = await _storage.read(key: _seedKey);
    if (seedB64 == null) throw const BackendException('لا يوجد مفتاح مرور على هذا الهاتف.');
    final kp = await _ed.newKeyPairFromSeed(Uint8List.fromList(base64Decode(seedB64)));
    final sig = await _ed.sign(utf8.encode(message), keyPair: kp);
    return base64Encode(sig.bytes);
  }

  @override
  Future<StoredPasskey?> stored() async {
    try {
      final raw = await _storage.read(key: _metaKey);
      if (raw == null) return null;
      return StoredPasskey.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(StoredPasskey passkey) => _storage.write(key: _metaKey, value: jsonEncode(passkey.toJson()));

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: _seedKey);
      await _storage.delete(key: _metaKey);
    } catch (_) {
      // Ignore secure-storage errors on logout/account deletion.
    }
  }
}

/// Orchestrates the two passkey flows against the backend.
class PasskeyCoordinator {
  final FajrBackend backend;
  final PasskeyVault vault;

  PasskeyCoordinator({required this.backend, required this.vault});

  /// Create a passkey for the signed-in [session] on this phone.
  Future<StoredPasskey> create(UserSession session) async {
    if (!await vault.isSupported()) {
      throw const BackendException('هذا الهاتف لا يدعم القفل بالبصمة أو رمز الشاشة.');
    }
    if (!await vault.authenticate('أكّد هويتك لإنشاء مفتاح مرور لرجال الفجر')) {
      throw const BackendException('تم إلغاء التحقق.', code: 'CANCELLED');
    }
    final challenge = await backend.passkeyRegistrationChallenge();
    final publicKey = await vault.createKey();
    final signature = await vault.sign(PasskeyMessages.register(session.userId, challenge));
    final credentialId = await backend.registerPasskey(
      challenge: challenge,
      publicKeyB64: publicKey,
      signatureB64: signature,
      label: 'هذا الهاتف',
    );
    final stored = StoredPasskey(credentialId: credentialId, displayName: session.firstName, username: session.username);
    await vault.save(stored);
    return stored;
  }

  /// One-tap sign-in with the passkey stored on this phone.
  Future<UserSession> signIn() async {
    final stored = await vault.stored();
    if (stored == null) throw const BackendException('لا يوجد مفتاح مرور على هذا الهاتف.', code: 'NO_PASSKEY');
    if (!await vault.authenticate('سجّل الدخول إلى رجال الفجر')) {
      throw const BackendException('تم إلغاء التحقق.', code: 'CANCELLED');
    }
    final challenge = await backend.passkeyLoginChallenge(stored.credentialId);
    final signature = await vault.sign(PasskeyMessages.login(stored.credentialId, challenge));
    try {
      return await backend.passkeyLogin(credentialId: stored.credentialId, challenge: challenge, signatureB64: signature);
    } on BackendException catch (e) {
      if (e.code == 'PASSKEY_FAILED') {
        await vault.clear(); // revoked on the server: forget it so the button disappears
      }
      rethrow;
    }
  }
}
