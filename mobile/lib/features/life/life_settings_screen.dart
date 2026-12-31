import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/notifications/reminders.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'life_providers.dart';
import 'life_widgets.dart';

final lifeSettingsProvider = FutureProvider.autoDispose<LifeSettings>((ref) async {
  final now = DateTime.now();
  return Agenda.fromJson(await ref.watch(repositoryProvider).agendaJson(now, now.add(const Duration(minutes: 1)))).settings;
});

/// Contraintes horaires personnelles et rappels locaux.
class LifeSettingsScreen extends ConsumerStatefulWidget {
  const LifeSettingsScreen({super.key});
  @override
  ConsumerState<LifeSettingsScreen> createState() => _LifeSettingsScreenState();
}

class _LifeSettingsScreenState extends ConsumerState<LifeSettingsScreen> {
  LifeSettings? _s;
  bool _busy = false;
  String? _status;
  /// Augmente à chaque enregistrement : la saisie gardée redevient l'état de départ.
  int _saves = 0;

  LifeSettings _copy({String? dayStart, String? dayEnd, int? minBreak, int? maxAct, bool clearMax = false, List<int>? reminders, String? quietStart, String? quietEnd, bool clearQuiet = false, bool? lock}) {
    final s = _s!;
    return LifeSettings(
      dayStart: dayStart ?? s.dayStart,
      dayEnd: dayEnd ?? s.dayEnd,
      minBreakMinutes: minBreak ?? s.minBreakMinutes,
      maxActivitiesPerDay: clearMax ? null : (maxAct ?? s.maxActivitiesPerDay),
      defaultReminderMinutes: reminders ?? s.defaultReminderMinutes,
      quietStart: clearQuiet ? null : (quietStart ?? s.quietStart),
      quietEnd: clearQuiet ? null : (quietEnd ?? s.quietEnd),
      lockScreenDetails: lock ?? s.lockScreenDetails,
    );
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).updateProfile({'sensitive': {'life': _s!.toJson()}});
      final n = await syncReminders(ref.read(repositoryProvider), ref.read(reminderSchedulerProvider));
      if (mounted) {
        setState(() => _saves++);
        setState(() => _status = n >= 0 ? 'Enregistré. ${plural(n, 'rappel programmé', 'rappels programmés')} pour les 7 prochains jours.' : 'Enregistré. Rappels non reprogrammés (hors ligne).');
      }
    } catch (e) {
      if (mounted) setState(() => _status = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(lifeSettingsProvider);
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Horaires et rappels')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Space.m),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_status != null) Semantics(liveRegion: true, child: Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Text(_status!))),
            FilledButton(onPressed: _busy || _s == null && !data.hasValue ? null : _save, child: const Text('Enregistrer')),
          ]),
        ),
      ),
      body: AsyncView<LifeSettings>(
        value: data,
        onRetry: () => ref.invalidate(lifeSettingsProvider),
        builder: (loaded) {
          _s ??= loaded;
          final s = _s!;
          return UnsavedGuard(key: ValueKey(_saves), value: () => '${_s!.toJson()}', child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            const SectionHeader('Mes heures'),
            Text('Le Copilot et les propositions de résolution restent dans ces heures. Vos soins et aides ne sont pas concernés.', style: TextStyle(color: p.muted)),
            const SizedBox(height: Space.s),
            Row(children: [
              Expanded(child: TimeButton(label: 'Pas avant', value: s.dayStart, onChanged: (v) => setState(() => _s = _copy(dayStart: v)))),
              const SizedBox(width: Space.s),
              Expanded(child: TimeButton(label: 'Pas après', value: s.dayEnd, onChanged: (v) => setState(() => _s = _copy(dayEnd: v)))),
            ]),
            const SizedBox(height: Space.m),
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: [0, 15, 30, 45, 60, 90, 120].contains(s.minBreakMinutes) ? s.minBreakMinutes : 0,
              decoration: const InputDecoration(labelText: 'Pause minimale', helperText: 'Entre deux activités'),
              items: [for (final m in [0, 15, 30, 45, 60, 90, 120]) DropdownMenuItem(value: m, child: Text(m == 0 ? 'Aucune' : minutesLabel(m)))],
              onChanged: (v) => setState(() => _s = _copy(minBreak: v ?? 0)),
            ),
            const SizedBox(height: Space.m),
            DropdownButtonFormField<int?>(
              isExpanded: true,
              initialValue: s.maxActivitiesPerDay,
              decoration: const InputDecoration(labelText: 'Activités par jour', helperText: 'Au maximum'),
              items: [const DropdownMenuItem<int?>(value: null, child: Text('Pas de limite')), for (final n in [1, 2, 3, 4, 5, 6]) DropdownMenuItem<int?>(value: n, child: Text('$n'))],
              onChanged: (v) => setState(() => _s = v == null ? _copy(clearMax: true) : _copy(maxAct: v)),
            ),
            const SectionHeader('Rappels'),
            ReminderPicker(value: s.defaultReminderMinutes, onChanged: (v) => setState(() => _s = _copy(reminders: v))),
            Text('Appliqués aux nouveaux éléments. Chaque élément peut avoir ses propres rappels.', style: TextStyle(color: p.muted)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.quietStart != null,
              onChanged: (on) => setState(() => _s = on ? _copy(quietStart: '22:00', quietEnd: '07:30') : _copy(clearQuiet: true)),
              title: const Text('Heures calmes'),
              subtitle: const Text('Rappels silencieux pendant ces heures, sauf soins et aides humaines.'),
            ),
            if (s.quietStart != null)
              Row(children: [
                Expanded(child: TimeButton(label: 'De', value: s.quietStart!, onChanged: (v) => setState(() => _s = _copy(quietStart: v)))),
                const SizedBox(width: Space.s),
                Expanded(child: TimeButton(label: 'À', value: s.quietEnd ?? '07:30', onChanged: (v) => setState(() => _s = _copy(quietEnd: v)))),
              ]),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.lockScreenDetails,
              onChanged: (v) => setState(() => _s = _copy(lock: v)),
              title: const Text('Afficher le détail sur l’écran verrouillé'),
              subtitle: const Text('Désactivé : seul « Rappel UNLIMITED à 14:00 » apparaît tant que le téléphone est verrouillé.'),
            ),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(
              icon: const Icon(Icons.notifications_active_rounded),
              label: const Text('Autoriser les notifications'),
              onPressed: () async {
                final ok = await ref.read(reminderSchedulerProvider).ensurePermission();
                if (context.mounted) showMessage(context, ok ? 'Notifications autorisées' : 'Notifications refusées : modifiez-le dans les réglages Android.');
              },
            ),
            const SizedBox(height: Space.m),
          ]));
        },
      ),
    );
  }
}
