import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Cache hors ligne (Freedom Life, Freedom Pass) : dernières données reçues du serveur.
///
/// Le planning et la carte contiennent des données personnelles : ils sont rangés dans le stockage
/// chiffré du système (Keystore Android / Keychain iOS), jamais en clair, et effacés à la déconnexion.
abstract class OfflineCache {
  Future<void> put(String key, Object json);
  Future<({Object json, DateTime at})?> get(String key);
  Future<void> clear();
}

class SecureOfflineCache implements OfflineCache {
  static const _s = FlutterSecureStorage();
  static const _prefix = 'offline:';

  @override
  Future<void> put(String key, Object json) =>
      _s.write(key: '$_prefix$key', value: jsonEncode({'at': DateTime.now().toUtc().toIso8601String(), 'json': json}));

  @override
  Future<({Object json, DateTime at})?> get(String key) async {
    try {
      final raw = await _s.read(key: '$_prefix$key');
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return (json: m['json'] as Object, at: DateTime.parse(m['at'] as String).toLocal());
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clear() async {
    final all = await _s.readAll();
    for (final k in all.keys.where((k) => k.startsWith(_prefix))) {
      await _s.delete(key: k);
    }
  }
}

class MemoryOfflineCache implements OfflineCache {
  final data = <String, ({Object json, DateTime at})>{};
  @override
  Future<void> put(String key, Object json) async => data[key] = (json: jsonDecode(jsonEncode(json)) as Object, at: DateTime.now());
  @override
  Future<({Object json, DateTime at})?> get(String key) async => data[key];
  @override
  Future<void> clear() async => data.clear();
}

final offlineCacheProvider = Provider<OfflineCache>((ref) => SecureOfflineCache());
