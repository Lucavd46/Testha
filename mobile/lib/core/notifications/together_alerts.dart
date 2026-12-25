import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Notifications Together affichées par l'appareil lui-même.
///
/// L'application interroge l'API UNLIMITED tant qu'elle est active, puis affiche ici un texte générique,
/// sauf si la personne a choisi d'afficher les détails. Application fermée : voir push.dart.
abstract class TogetherAlerts {
  Future<bool> ensurePermission();
  Future<void> show(String key, {required String title, required String body, required bool details});
}

const _channelId = 'together';
const _channelName = 'Freedom Together';
const _channelDescription = 'Messages, invitations et sorties de vos groupes privés';

class LocalTogetherAlerts implements TogetherAlerts {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> _init() async {
    if (_ready) return;
    await _plugin.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
    _ready = true;
  }

  @override
  Future<bool> ensurePermission() async {
    await _init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    // Canal créé d'avance : les notifications push l'utilisent, même si aucune alerte locale n'a encore été affichée.
    await android?.createNotificationChannel(const AndroidNotificationChannel(_channelId, _channelName, description: _channelDescription));
    return await android?.requestNotificationsPermission() ?? true;
  }

  @override
  Future<void> show(String key, {required String title, required String body, required bool details}) async {
    await _init();
    await _plugin.show(
      // Une même conversation remplace sa notification précédente au lieu d'en empiler.
      id: 'together:$key'.hashCode & 0x7fffffff,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId, _channelName,
          channelDescription: _channelDescription,
          importance: Importance.defaultImportance,
          visibility: details ? NotificationVisibility.public : NotificationVisibility.private,
          category: AndroidNotificationCategory.social,
        ),
      ),
    );
  }
}

/// Pour les tests et le web : enregistre ce qui aurait été affiché.
class RecordingTogetherAlerts implements TogetherAlerts {
  final shown = <({String key, String title, String body})>[];
  bool granted = true;
  @override
  Future<bool> ensurePermission() async => granted;
  @override
  Future<void> show(String key, {required String title, required String body, required bool details}) async => shown.add((key: key, title: title, body: body));
}

final togetherAlertsProvider = Provider<TogetherAlerts>((ref) => kIsWeb ? RecordingTogetherAlerts() : LocalTogetherAlerts());
