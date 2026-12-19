import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'face_guard.dart';

/// Keeps the day's face-check pack on the phone, encrypted with AES-256-GCM under a
/// random key held in the Android Keystore (secure storage). Deleted on sign-out.
class FaceGuardStore {
  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const _keyName = 'fajr_face_guard_key';
  static final _aes = AesGcm.with256bits();

  static Future<File> _file() async => File(p.join(await getDatabasesPath(), 'face_guard.bin'));

  static Future<SecretKey> _key() async {
    var b64 = await _storage.read(key: _keyName);
    if (b64 == null) {
      final r = Random.secure();
      b64 = base64Encode(List<int>.generate(32, (_) => r.nextInt(256)));
      await _storage.write(key: _keyName, value: b64);
    }
    return SecretKey(base64Decode(b64));
  }

  static Future<void> save(FaceGuardPack pack) async {
    if (pack.templates.length > 1) return clear();
    final box = await _aes.encrypt(utf8.encode(jsonEncode(pack.toJson())), secretKey: await _key());
    await (await _file()).writeAsBytes(box.concatenation(), flush: true);
  }

  static Future<FaceGuardPack?> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      final box = SecretBox.fromConcatenation(
        Uint8List.fromList(await f.readAsBytes()),
        nonceLength: _aes.nonceLength,
        macLength: _aes.macAlgorithm.macLength,
      );
      final clear = await _aes.decrypt(box, secretKey: await _key());
      final pack = FaceGuardPack.fromJson((jsonDecode(utf8.decode(clear)) as Map).cast<String, dynamic>());
      if (pack.templates.length > 1) {
        await FaceGuardStore.clear();
        return null;
      }
      return pack;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear() async {
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
      await _storage.delete(key: _keyName);
    } catch (_) {}
  }
}
