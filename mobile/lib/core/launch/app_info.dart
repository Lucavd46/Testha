import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _channel = MethodChannel('app.unlimited/launch');

/// Version de l'application et d'Android, ou null si le téléphone ne les donne pas (iOS, web).
/// Jamais envoyées d'elles-mêmes : montrées dans un retour de bêta, à cocher.
final appInfoProvider = FutureProvider.autoDispose<({String app, String android})?>((ref) async {
  try {
    final r = await _channel.invokeMapMethod<String, String>('appInfo');
    final app = r?['app'], android = r?['android'];
    return app == null || android == null ? null : (app: app, android: android);
  } catch (_) {
    return null;
  }
});

/// Efface les copies laissées dans le cache par la feuille de partage d'Android (export de données, planning).
Future<void> clearSharedCopies() async {
  try {
    await _channel.invokeMethod<void>('clearShared');
  } catch (_) {/* iOS et web : aucune copie de ce type */}
}
