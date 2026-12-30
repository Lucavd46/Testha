import '../settings/app_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../api/life_models.dart';

/// Rappels locaux Freedom Life : programmés sur l'appareil, aucune notification envoyée par le serveur.
///
/// - Écran verrouillé discret par défaut : titre générique (« Rappel UNLIMITED à 14:00 »), détail visible
///   seulement une fois l'appareil déverrouillé (visibilité « privée ») ; affichage complet sur choix.
/// - Heures calmes : rappels non urgents sur un canal silencieux ; soins et aides humaines jamais silencieux.
/// - Programmation « inexacte » (pas de permission d'alarme exacte) : quelques minutes de décalage possibles.
abstract class ReminderScheduler {
  Future<bool> ensurePermission();
  Future<int> schedule(List<ReminderInfo> reminders, {required String timeZone, required bool lockScreenDetails});
  Future<void> cancelAll();
}

class LocalReminderScheduler implements ReminderScheduler {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> _init() async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    await _plugin.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
    _ready = true;
  }

  @override
  Future<bool> ensurePermission() async {
    await _init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    return await android?.requestNotificationsPermission() ?? true;
  }

  @override
  Future<void> cancelAll() async {
    await _init();
    await _plugin.cancelAll();
  }

  @override
  Future<int> schedule(List<ReminderInfo> reminders, {required String timeZone, required bool lockScreenDetails}) async {
    await _init();
    // Seulement les rappels programmés : ne pas effacer une notification Together déjà affichée.
    await _plugin.cancelAllPendingNotifications();
    tz.Location loc;
    try {
      loc = tz.getLocation(timeZone);
    } catch (_) {
      loc = tz.getLocation('Europe/Paris');
    }
    var n = 0;
    // Android limite le nombre d'alarmes par application : 50 rappels à venir au plus.
    for (final r in reminders.take(50)) {
      if (!r.at.isAfter(DateTime.now())) continue;
      final details = AndroidNotificationDetails(
        r.quiet ? 'reminders_quiet' : 'reminders',
        r.quiet ? 'Rappels (heures calmes)' : 'Rappels du planning',
        channelDescription: 'Rappels Freedom Life programmés sur cet appareil',
        importance: r.quiet ? Importance.low : Importance.high,
        priority: r.quiet ? Priority.low : Priority.high,
        playSound: !r.quiet,
        enableVibration: !r.quiet,
        visibility: lockScreenDetails ? NotificationVisibility.public : NotificationVisibility.private,
        category: AndroidNotificationCategory.reminder,
      );
      await _plugin.zonedSchedule(
        id: r.id.hashCode & 0x7fffffff,
        title: lockScreenDetails ? r.title : r.publicText,
        body: lockScreenDetails ? null : r.title,
        scheduledDate: tz.TZDateTime.from(r.at, loc),
        notificationDetails: NotificationDetails(android: details),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      n++;
    }
    return n;
  }
}

/// Pour les tests : enregistre ce qui aurait été programmé.
class RecordingReminderScheduler implements ReminderScheduler {
  final scheduled = <ReminderInfo>[];
  bool? lastLockScreenDetails;
  @override
  Future<bool> ensurePermission() async => true;
  @override
  Future<void> cancelAll() async => scheduled.clear();
  @override
  Future<int> schedule(List<ReminderInfo> reminders, {required String timeZone, required bool lockScreenDetails}) async {
    scheduled
      ..clear()
      ..addAll(reminders.take(50));
    lastLockScreenDetails = lockScreenDetails;
    return scheduled.length;
  }
}

final reminderSchedulerProvider = Provider<ReminderScheduler>((ref) => kIsWeb || ref.watch(isolatedTrialProvider) ? RecordingReminderScheduler() : LocalReminderScheduler());
