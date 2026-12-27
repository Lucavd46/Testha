import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/repository.dart';
import '../../core/notifications/push.dart';
import '../../core/notifications/together_alerts.dart';
import '../../core/settings/app_settings.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'activity.dart';
import 'widgets.dart';

/// Choix des notifications Together : quoi, quand, et avec quel niveau de détail.
class TogetherNotificationsScreen extends ConsumerStatefulWidget {
  const TogetherNotificationsScreen({super.key});
  @override
  ConsumerState<TogetherNotificationsScreen> createState() => _TogetherNotificationsState();
}

class _TogetherNotificationsState extends ConsumerState<TogetherNotificationsScreen> with BusyAction {
  TogetherPrefs? _saved;
  late final Live<TogetherPrefs> _live = Live(() async => _saved ?? (await ref.read(repositoryProvider).togetherActivity()).prefs);

  @override
  void initState() {
    super.initState();
    _live.reload();
  }

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  Future<void> _save(TogetherPrefs current, Map<String, Object?> change) async {
    final next = TogetherPrefs.fromJson({...current.toJson(), ...change});
    if (await run((r) async => _saved = await r.saveTogetherPrefs(next)) && mounted) {
      await _live.reload(quiet: true);
      if (mounted) await ref.read(togetherActivityProvider.notifier).refresh(force: true);
    }
  }

  Future<void> _device(bool on) async {
    if (on && !await ref.read(togetherAlertsProvider).ensurePermission()) {
      if (mounted) showMessage(context, 'Autorisez les notifications d’UNLIMITED dans les réglages du téléphone.');
      return;
    }
    if (!mounted) return;
    final settings = ref.read(settingsProvider);
    await ref.read(settingsProvider.notifier).update(settings.copyWith(togetherAlerts: on));
    if (!on && mounted && ref.read(pushProvider).active) await run((_) => ref.read(pushProvider.notifier).disable());
  }

  Future<void> _closedApp(bool on) async {
    if (!on) {
      await run((_) => ref.read(pushProvider.notifier).disable());
      return;
    }
    final accepted = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Passer par Google ?'),
      content: const Text(
        'Pour prévenir votre téléphone quand UNLIMITED est fermée, il faut passer par Google.\n\n'
        'Google reçoit un identifiant de cet appareil, l’heure d’envoi et la phrase « Du nouveau dans Together ». '
        'Jamais un pseudo, un titre, un message ni vos besoins.\n\n'
        'Vous pouvez arrêter à tout moment ici. Tout le reste fonctionne sans cet accord.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Non merci')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Accepter')),
      ],
    ));
    if (accepted != true || !mounted) return;
    await _device(true);
    if (!mounted || !ref.read(settingsProvider).togetherAlerts) return;
    await run((_) => ref.read(pushProvider.notifier).enable());
  }

  Future<void> _hour(TogetherPrefs p, String key, String current) async {
    final parts = current.split(':').map(int.parse).toList();
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: parts[0], minute: parts[1]), helpText: key == 'quietStart' ? 'Début des heures calmes' : 'Fin des heures calmes');
    if (t != null && mounted) await _save(p, {key: '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'});
  }

  @override
  Widget build(BuildContext context) {
    final device = ref.watch(settingsProvider.select((s) => s.togetherAlerts));
    final push = ref.watch(pushProvider);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Notifications Together')),
      body: LiveView<TogetherPrefs>(live: _live, loadingLabel: 'Chargement des réglages', builder: (context, p) {
        ValueChanged<bool>? set(String key) => busy ? null : (v) => _save(p, {key: v});
        final quiet = p.quietStart != null;
        return ListView(padding: const EdgeInsets.all(Space.m), children: [
          GlassCard(padding: EdgeInsets.zero, child: Column(children: [
            SettingSwitch(
              title: 'Alertes sur ce téléphone', value: device, onChanged: busy ? null : _device,
              subtitle: 'Fonctionnent quand UNLIMITED est ouverte ou vient de passer en arrière-plan. Si Android ferme l’application, les nouveautés vous attendent dans Together.',
            ),
            if (push.available) SettingSwitch(
              title: 'Même quand UNLIMITED est fermée', value: push.active, onChanged: busy ? null : _closedApp,
              subtitle: 'Passe par Google, sans pseudo, titre ni message.',
            ),
          ])),
          const SectionHeader('Me signaler'),
          GlassCard(padding: EdgeInsets.zero, child: Column(children: [
            SettingSwitch(title: 'Messages privés', value: p.messages, onChanged: set('messages')),
            SettingSwitch(title: 'Discussions de groupe', value: p.groupMessages, onChanged: set('groupMessages')),
            SettingSwitch(title: 'Invitations', value: p.invitations, onChanged: set('invitations')),
            SettingSwitch(title: 'Sorties et trajets', value: p.outings, onChanged: set('outings')),
            SettingSwitch(title: 'Sondages', value: p.polls, onChanged: set('polls')),
          ])),
          const SectionHeader('Discrétion'),
          GlassCard(padding: EdgeInsets.zero, child: Column(children: [
            SettingSwitch(title: 'Afficher les pseudos et les titres', subtitle: 'Désactivé : l’alerte dit seulement qu’il y a du nouveau. Le texte des messages n’apparaît jamais.${push.active ? ' Sans effet quand UNLIMITED est fermée.' : ''}', value: p.showDetails, onChanged: set('showDetails')),
            SettingSwitch(title: 'Heures calmes', subtitle: 'Aucune alerte pendant cette période', value: quiet,
              onChanged: busy ? null : (v) => _save(p, {'quietStart': v ? '22:00' : null, 'quietEnd': v ? '08:00' : null})),
            if (quiet) Padding(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              OutlinedButton(onPressed: busy ? null : () => _hour(p, 'quietStart', p.quietStart!), child: Text('De ${p.quietStart}')),
              const SizedBox(height: Space.s),
              OutlinedButton(onPressed: busy ? null : () => _hour(p, 'quietEnd', p.quietEnd!), child: Text('À ${p.quietEnd}')),
            ])),
          ])),
          const SizedBox(height: Space.m),
          Text('Vous pouvez aussi couper un seul groupe, dans l’onglet Membres de ce groupe.', style: TextStyle(color: context.palette.muted)),
        ]);
      }),
    );
  }
}
