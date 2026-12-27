import 'dart:async';

import 'package:backenly/backenly.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// [TokenStorage] backed by Keychain / EncryptedSharedPreferences via `flutter_secure_storage`.
class SecureTokenStorage implements TokenStorage {
  static const String defaultStorageKey = 'backenly_user_token';

  final FlutterSecureStorage _storage;
  final String storageKey;

  SecureTokenStorage({
    FlutterSecureStorage? storage,
    this.storageKey = defaultStorageKey,
  }) : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  @override
  Future<String?> get() => _storage.read(key: storageKey);

  @override
  Future<void> set(String? token) async {
    if (token == null || token.isEmpty) {
      await _storage.delete(key: storageKey);
    } else {
      await _storage.write(key: storageKey, value: token);
    }
  }
}
