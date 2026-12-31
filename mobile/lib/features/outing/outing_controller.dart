import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/outing_session.dart';
import '../../core/api/repository.dart';
import '../../core/notifications/reminders.dart';
import '../../core/offline/offline_cache.dart';
import '../life/life_providers.dart';

/// Sortie en cours. [cachedAt] : affichée depuis le téléphone, sans réseau, telle que reçue à cette heure.
typedef OutingView = ({OutingSession? session, DateTime? cachedAt});

const _key = 'outing:current';
const _stepKey = 'outing:step';

/// Seule l'étape avance sans réseau : c'est la personne qui la dit. Tout nouveau calcul demande le serveur.
class OutingController extends AsyncNotifier<OutingView> {
  Repository get _repo => ref.read(repositoryProvider);
  OfflineCache get _cache => ref.read(offlineCacheProvider);

  /// Dernière réponse à une action, et combien il y en a eu : une lecture partie avant ne la remplace jamais.
  OutingView? _latest;
  int _writes = 0;

  @override
  Future<OutingView> build() async {
    ref.watch(repositoryProvider);
    return _read();
  }

  Future<OutingView> _read() async {
    final before = _writes;
    try {
      final v = await _load(before);
      return before == _writes ? v : _latest!;
    } catch (_) {
      if (before != _writes) return _latest!;
      rethrow;
    }
  }

  Future<OutingView> _load(int before) async {
    final cache = _cache;
    final mark = cache.session;
    try {
      var j = await _repo.currentOutingJson();
      // Étape avancée hors ligne : envoyée au retour du réseau, sauf si le déroulé a changé depuis.
      final kept = (await cache.get(_stepKey))?.json as Map?;
      if (j != null && kept != null && kept['id'] == j['id'] && kept['version'] == j['version'] && kept['step'] != j['step']) {
        j = await _repo.setOutingStepJson(j['id'] as String, kept['step'] as int, j['version'] as int);
      }
      if (before == _writes) await cache.put(_stepKey, const <String, dynamic>{}, session: mark);
      if (before == _writes) await cache.put(_key, {'session': j}, session: mark);
      return (session: j == null ? null : OutingSession.fromJson(j), cachedAt: null);
    } on ApiException catch (e) {
      if (!isOfflineError(e)) rethrow;
      final c = await cache.get(_key);
      final j = ((c?.json as Map?)?['session'] as Map?)?.cast<String, dynamic>();
      if (c == null || j == null) rethrow;
      final kept = (await cache.get(_stepKey))?.json as Map?;
      final step = kept?['id'] == j['id'] && kept?['version'] == j['version'] ? kept!['step'] as int : j['step'] as int;
      return (session: OutingSession.fromJson({...j, 'step': step}), cachedAt: c.at);
    }
  }

  Future<void> reload() async => state = await AsyncValue.guard(_read);

  Future<void> _keep(Json j) async {
    final view = (session: OutingSession.fromJson(j), cachedAt: null);
    _latest = view;
    _writes++;
    await _cache.put(_key, {'session': j['state'] == 'ACTIVE' ? j : null}, session: _cache.session);
    await _cache.put(_stepKey, const <String, dynamic>{}, session: _cache.session);
    state = AsyncData(view);
  }

  /// Rappels de l'appareil : reprogrammés en entier, les anciens disparaissent.
  Future<void> _reminders() => syncReminders(_repo, ref.read(reminderSchedulerProvider));

  Future<void> start(String planId) async {
    await _keep(await _repo.startOutingJson(planId));
    ref.invalidate(homeProvider);
  }

  Future<void> goTo(int step) async {
    final v = state.value!;
    final s = v.session!;
    try {
      await _keep(await _repo.setOutingStepJson(s.id, step, s.version));
      if (s.remindersOn) await _reminders();
    } on ApiException catch (e) {
      if (!isOfflineError(e)) rethrow;
      await _cache.put(_stepKey, {'id': s.id, 'version': s.version, 'step': step}, session: _cache.session);
      await reload();
    }
  }

  Future<void> apply(String proposalId, int version) async {
    final s = state.value!.session!;
    await _keep(await _repo.applyOutingJson(s.id, proposalId, version));
    if (s.remindersOn) await _reminders();
  }

  Future<void> restore(int number) async {
    final s = state.value!.session!;
    await _keep(await _repo.restoreOutingJson(s.id, number, s.version));
    if (s.remindersOn) await _reminders();
  }

  /// Rend false si le téléphone refuse les notifications : rien n'est alors promis.
  Future<bool> setReminders(bool on) async {
    if (on && !await ref.read(reminderSchedulerProvider).ensurePermission()) return false;
    await _keep(await _repo.setOutingRemindersJson(state.value!.session!.id, on));
    await _reminders();
    return true;
  }

  Future<void> end() async {
    await _keep(await _repo.endOutingJson(state.value!.session!.id));
    await _reminders();
    ref.invalidate(homeProvider);
  }
}

final outingProvider = AsyncNotifierProvider.autoDispose<OutingController, OutingView>(OutingController.new);
