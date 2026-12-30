import '../settings/app_settings.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart' show protected;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Cache hors ligne (Freedom Life, Freedom Pass) : dernières données reçues du serveur.
///
/// Le planning et la carte contiennent des données personnelles : ils sont rangés dans le stockage
/// chiffré du système (Keystore Android / Keychain iOS), jamais en clair, et effacés à la déconnexion.
abstract class OfflineCache {
  int _session = 0;

  /// Repère à prendre avant une requête et à donner à [put] : une réponse arrivée après la déconnexion n'est pas rangée.
  int get session => _session;

  Future<void> put(String key, Object json, {int? session}) async {
    if (session == null || session == _session) await write(key, json);
  }

  Future<void> clear() {
    _session++;
    return wipe();
  }

  /// Lus justement quand le réseau manque, et modifiés rarement : ils ne vieillissent pas.
  static const kept = {'phrases', 'breakdown', 'contacts', 'pieces-lock'};

  /// Retire ce qui n'a pas été mis à jour depuis [age], sauf [kept] : chaque jour consulté ajoute une entrée.
  Future<void> prune(Duration age);

  @protected
  Future<void> write(String key, Object json);
  Future<({Object json, DateTime at})?> get(String key);
  @protected
  Future<void> wipe();
}

class SecureOfflineCache extends OfflineCache {
  static const _s = FlutterSecureStorage();
  static const _prefix = 'offline:';

  @override
  Future<void> write(String key, Object json) =>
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
  Future<void> wipe() async {
    final all = await _s.readAll();
    for (final k in all.keys.where((k) => k.startsWith(_prefix))) {
      await _s.delete(key: k);
    }
  }

  @override
  Future<void> prune(Duration age) async {
    final limit = DateTime.now().toUtc().subtract(age);
    for (final e in (await _s.readAll()).entries.where((e) => e.key.startsWith(_prefix) && !OfflineCache.kept.contains(e.key.substring(_prefix.length)))) {
      // La date est en tête : inutile de décoder tout le planning pour la lire.
      final at = DateTime.tryParse(RegExp(r'^\{"at":"([^"]+)"').firstMatch(e.value)?[1] ?? '');
      if (at == null || at.isBefore(limit)) await _s.delete(key: e.key);
    }
  }
}

class MemoryOfflineCache extends OfflineCache {
  final data = <String, ({Object json, DateTime at})>{};
  @override
  Future<void> write(String key, Object json) async => data[key] = (json: jsonDecode(jsonEncode(json)) as Object, at: DateTime.now());
  @override
  Future<({Object json, DateTime at})?> get(String key) async => data[key];
  @override
  Future<void> wipe() async => data.clear();
  @override
  Future<void> prune(Duration age) async => data.removeWhere((k, e) => !OfflineCache.kept.contains(k) && e.at.isBefore(DateTime.now().subtract(age)));
}

final offlineCacheProvider = Provider<OfflineCache>((ref) => ref.watch(isolatedTrialProvider) ? MemoryOfflineCache() : SecureOfflineCache());
