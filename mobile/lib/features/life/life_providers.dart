import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/notifications/reminders.dart';
import '../../core/offline/offline_cache.dart';

/// Période affichée : jour, semaine ou mois.
typedef Range = ({DateTime from, DateTime to});

String _key(Range r) => 'agenda:${r.from.toIso8601String()}|${r.to.toIso8601String()}';
const _packKey = 'agenda:pack';

bool _isOffline(Object e) => e is ApiException && e.code == 'offline';

/// Agenda Freedom Life avec consultation hors ligne :
/// la réponse est mise en cache (chiffré) ; sans réseau, on sert la même période ou, à défaut,
/// le « paquet » des 31 prochains jours téléchargé à la dernière connexion.
final agendaProvider = FutureProvider.autoDispose.family<Agenda, Range>((ref, r) async {
  final repo = ref.watch(repositoryProvider);
  final cache = ref.watch(offlineCacheProvider);
  try {
    final j = await repo.agendaJson(r.from, r.to);
    await cache.put(_key(r), j);
    return Agenda.fromJson(j);
  } catch (e) {
    if (!_isOffline(e)) rethrow;
    final exact = await cache.get(_key(r));
    if (exact != null) return Agenda.fromJson((exact.json as Map).cast<String, dynamic>(), cachedAt: exact.at);
    final pack = await cache.get(_packKey);
    if (pack != null) {
      final j = (pack.json as Map).cast<String, dynamic>();
      final items = (j['items'] as List).where((i) {
        final s = DateTime.parse((i as Map)['startAt'] as String);
        final en = DateTime.parse(i['endAt'] as String);
        return s.isBefore(r.to) && en.isAfter(r.from);
      }).toList();
      // Les conflits du paquet ne sont pas recalculés hors ligne : ils seront rafraîchis à la reconnexion.
      return Agenda.fromJson({...j, 'items': items, 'conflicts': const [], 'issues': const []}, cachedAt: pack.at);
    }
    rethrow;
  }
});

/// Télécharge les 31 prochains jours pour la consultation hors ligne, puis reprogramme les rappels.
Future<void> refreshOfflinePackAndReminders(Ref ref) async {
  // Dépendances lues avant tout `await` : le fournisseur (autoDispose) peut être libéré pendant l'attente,
  // et un `ref` libéré lève une erreur (défaut trouvé par l'E2E : aucun rappel n'était programmé).
  final repo = ref.read(repositoryProvider);
  final cache = ref.read(offlineCacheProvider);
  final scheduler = ref.read(reminderSchedulerProvider);
  final now = DateTime.now();
  final from = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 1));
  try {
    await cache.put(_packKey, await repo.agendaJson(from, from.add(const Duration(days: 32))));
    await cache.put('day:today', await repo.dayJson());
  } catch (_) {/* hors ligne : on garde l'ancien paquet */}
  await syncReminders(repo, scheduler);
}

/// Reprogramme les rappels des 7 prochains jours (ancienne programmation remplacée).
Future<int> syncReminders(Repository repo, ReminderScheduler scheduler) async {
  try {
    final now = DateTime.now();
    final r = await repo.reminders(now, now.add(const Duration(days: 7)));
    return await scheduler.schedule(r.items, timeZone: r.timeZone, lockScreenDetails: r.lockScreenDetails);
  } catch (_) {
    return -1; // hors ligne : la programmation précédente reste en place sur l'appareil
  }
}

final offlineSyncProvider = FutureProvider.autoDispose<void>((ref) => refreshOfflinePackAndReminders(ref));

/// Résumé de la journée, avec repli hors ligne sur le dernier résumé reçu.
final daySummaryProvider = FutureProvider.autoDispose.family<DaySummary, String?>((ref, date) async {
  final repo = ref.watch(repositoryProvider);
  final cache = ref.watch(offlineCacheProvider);
  final key = 'day:${date ?? 'today'}';
  try {
    final j = await repo.dayJson(date: date);
    await cache.put(key, j);
    return DaySummary.fromJson(j);
  } catch (e) {
    if (!_isOffline(e)) rethrow;
    final c = await cache.get(key);
    if (c == null) rethrow;
    return DaySummary.fromJson((c.json as Map).cast<String, dynamic>(), cachedAt: c.at);
  }
});

final routinesProvider = FutureProvider.autoDispose<List<LifeRoutine>>((ref) => ref.watch(repositoryProvider).routines());
final helpersProvider = FutureProvider.autoDispose<List<HelperPerson>>((ref) => ref.watch(repositoryProvider).helpers());
final lifeSharesProvider = FutureProvider.autoDispose<List<ShareInfo>>((ref) => ref.watch(repositoryProvider).lifeShares());

/// Freedom Pass, avec repli hors ligne : la carte reste consultable sans réseau.
final passProvider = FutureProvider.autoDispose<PassData>((ref) async {
  final repo = ref.watch(repositoryProvider);
  final cache = ref.watch(offlineCacheProvider);
  try {
    final p = await repo.pass();
    await cache.put('pass', {'content': p.content.toJson(), 'updatedAt': p.updatedAt?.toUtc().toIso8601String(), 'warnings': const []});
    return p;
  } catch (e) {
    if (!_isOffline(e)) rethrow;
    final c = await cache.get('pass');
    if (c == null) rethrow;
    return PassData.fromJson((c.json as Map).cast<String, dynamic>());
  }
});
final passSharesProvider = FutureProvider.autoDispose<List<ShareInfo>>((ref) => ref.watch(repositoryProvider).passShares());
