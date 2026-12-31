import '../settings/app_settings.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

/// Fichiers privés gardés sur le téléphone (dossier de voyage, billets) : trop lourds pour [OfflineCache].
///
/// Chaque fichier est chiffré (AES-256-GCM) avec une clé tirée au hasard, rangée dans le stockage chiffré du système.
/// À la déconnexion ou au changement de compte, la clé et les fichiers sont effacés.
abstract class PrivateFiles {
  int _session = 0;

  /// Repère à prendre avant une requête et à donner à [put] : une réponse arrivée après la déconnexion n'est pas gardée.
  int get session => _session;

  Future<void> put(String name, List<int> bytes, {int? session}) async {
    if (session == null || session == _session) await write(name, bytes);
  }

  Future<({Uint8List bytes, DateTime at})?> get(String name);

  /// Copie présente et lisible en principe, sans la déchiffrer.
  Future<bool> has(String name);

  /// Efface [name], ou tout ce qui commence par [name].
  Future<void> remove(String name);

  Future<void> clear() {
    _session++;
    return wipe();
  }

  @protected
  Future<void> write(String name, List<int> bytes);
  @protected
  Future<void> wipe();
}

class EncryptedPrivateFiles extends PrivateFiles {
  final FlutterSecureStorage _keys;
  final Future<Directory> Function() _root;
  EncryptedPrivateFiles({FlutterSecureStorage keys = const FlutterSecureStorage(), Future<Directory> Function() root = getApplicationSupportDirectory}) : _keys = keys, _root = root;
  static const _keyName = 'private-files-key';

  Future<Directory> _dir() async => Directory('${(await _root()).path}/private');
  /// Le nom d'origine ne se lit pas dans le nom du fichier : lettres, chiffres et tirets seulement.
  Future<File> _file(String name) async => File('${(await _dir()).path}/${_safe(name)}');
  static String _safe(String name) => name.replaceAll(RegExp('[^A-Za-z0-9-]'), '_');

  Future<List<int>?> _key({bool create = false}) async {
    final saved = await _keys.read(key: _keyName);
    if (saved != null) return base64Decode(saved);
    if (!create) return null;
    final key = await (await AesGcm.with256bits().newSecretKey()).extractBytes();
    await _keys.write(key: _keyName, value: base64Encode(key));
    return key;
  }

  @override
  Future<void> write(String name, List<int> bytes) async {
    final mine = session;
    final key = (await _key(create: true))!;
    // À part : chiffrer 2 Mo figerait l'écran.
    final sealed = await Isolate.run(() async => (await AesGcm.with256bits().encrypt(bytes, secretKey: SecretKey(key))).concatenation());
    final f = await _file(name);
    // Déconnexion pendant le chiffrement : rien n'est écrit.
    if (mine != session) return;
    f.parent.createSync(recursive: true);
    // Écrire à côté puis renommer : une coupure ne laisse pas un fichier à moitié écrit.
    File('${f.path}.tmp')
      ..writeAsBytesSync(sealed, flush: true)
      ..renameSync(f.path);
  }

  @override
  Future<({Uint8List bytes, DateTime at})?> get(String name) async {
    try {
      final f = await _file(name);
      final key = await _key();
      if (key == null || !f.existsSync()) return null;
      final sealed = await f.readAsBytes();
      final clear = await Isolate.run(() => AesGcm.with256bits().decrypt(SecretBox.fromConcatenation(sealed, nonceLength: 12, macLength: 16), secretKey: SecretKey(key)));
      return (bytes: Uint8List.fromList(clear), at: f.lastModifiedSync());
    } catch (_) {
      // Fichier abîmé ou clé perdue : comme s'il n'y avait pas de copie.
      return null;
    }
  }

  @override
  Future<bool> has(String name) async {
    try {
      return await _key() != null && (await _file(name)).existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> remove(String name) async {
    final d = await _dir();
    if (!d.existsSync()) return;
    for (final f in d.listSync().whereType<File>()) {
      if (f.uri.pathSegments.last.startsWith(_safe(name))) f.deleteSync();
    }
  }

  @override
  Future<void> wipe() async {
    // La clé d'abord : sans elle, un fichier oublié est illisible.
    await _keys.delete(key: _keyName);
    final d = await _dir();
    if (d.existsSync()) d.deleteSync(recursive: true);
  }
}

class MemoryPrivateFiles extends PrivateFiles {
  final data = <String, ({Uint8List bytes, DateTime at})>{};
  @override
  Future<void> write(String name, List<int> bytes) async => data[name] = (bytes: Uint8List.fromList(bytes), at: DateTime.now());
  @override
  Future<({Uint8List bytes, DateTime at})?> get(String name) async => data[name];
  @override
  Future<bool> has(String name) async => data.containsKey(name);
  @override
  Future<void> remove(String name) async => data.removeWhere((k, _) => k.startsWith(name));
  @override
  Future<void> wipe() async => data.clear();
}

/// Sur le web, rien n'est gardé après la fermeture de l'onglet.
final privateFilesProvider = Provider<PrivateFiles>((ref) => kIsWeb || ref.watch(isolatedTrialProvider) ? MemoryPrivateFiles() : EncryptedPrivateFiles());
