import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stockage des jetons : Keychain (iOS) / Keystore (Android) via flutter_secure_storage.
abstract class TokenStorage {
  Future<({String? access, String? refresh})> read();
  Future<void> write({required String access, required String refresh});
  Future<void> clear();
}

class SecureTokenStorage implements TokenStorage {
  static const _s = FlutterSecureStorage();
  @override
  Future<({String? access, String? refresh})> read() async =>
      (access: await _s.read(key: 'access'), refresh: await _s.read(key: 'refresh'));
  @override
  Future<void> write({required String access, required String refresh}) async {
    await _s.write(key: 'access', value: access);
    await _s.write(key: 'refresh', value: refresh);
  }

  @override
  Future<void> clear() async {
    await _s.delete(key: 'access');
    await _s.delete(key: 'refresh');
  }
}

class MemoryTokenStorage implements TokenStorage {
  String? access;
  String? refresh;
  @override
  Future<({String? access, String? refresh})> read() async => (access: access, refresh: refresh);
  @override
  Future<void> write({required String access, required String refresh}) async {
    this.access = access;
    this.refresh = refresh;
  }

  @override
  Future<void> clear() async => access = refresh = null;
}
