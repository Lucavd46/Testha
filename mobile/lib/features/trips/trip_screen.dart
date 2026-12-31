import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../core/api/trips.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart';
import '../planner/outing_check_screen.dart' show AnswerRow, DurationField, MinutesSheet, clock, clockText, minutesText;
import '../rooms/lodging_screens.dart' show roomStatus;
import '../together/widgets.dart' show ActionTile;
import 'trip_change.dart';
import 'trip_dossier.dart';

const itemKinds = <String, (IconData, String, String)>{
  'leg': (Icons.train_rounded, 'Trajet', 'Train, car, avion, voiture'),
  'stay': (Icons.hotel_rounded, 'Hébergement', 'Une ou plusieurs nuits'),
  'activity': (Icons.celebration_rounded, 'Activité', 'Visite, repas, sortie'),
  'assist': (Icons.support_agent_rounded, 'Aide', 'Assistance en gare, aide à l’hôtel'),
};
const _homeField = DurationField('homeMinutes', Icons.home_rounded, 'De la dernière arrivée à chez moi', 'De la gare ou de l’aéroport jusqu’à votre porte.', 1440);

/// Un voyage : ses jours, ce qui ne s'enchaîne pas, et chaque étape modifiable.
class TripScreen extends ConsumerStatefulWidget {
  final String id;
  const TripScreen({super.key, required this.id});
  @override
  ConsumerState<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends ConsumerState<TripScreen> {
  bool _busy = false;

  Future<void> _change(Trip t, Json change) async {
    if (_busy) return;
    await applyChange(context, ref, t, change, (b) => setState(() => _busy = b));
  }

  Future<void> _add(Trip t, {String? date}) async {
    final kind = await showActionSheet<String>(context, title: 'Ajouter une étape', actions: [
      for (final e in itemKinds.entries) (e.value.$1, e.value.$2, e.value.$3, e.key),
      (Icons.event_note_rounded, 'Un de mes plans', 'Le plan d’origine ne change pas', 'plan'),
    ]);
    if (kind == null || !mounted) return;
    if (kind != 'plan') return context.push('/trips/${t.id}/item?kind=$kind${date == null ? '' : '&date=$date'}').then((_) {});
    try {
      final plans = (await ref.read(repositoryProvider).plans()).where((p) => p.status != 'CANCELLED').toList();
      if (!mounted) return;
      if (plans.isEmpty) return showMessage(context, 'Vous n’avez pas encore de plan.');
      final id = await showActionSheet<String>(context, title: 'Quel plan ajouter ?', actions: [for (final Plan p in plans) (Icons.event_note_rounded, p.title, null, p.id)]);
      if (id != null && mounted) await _change(t, {'op': 'addPlan', 'planId': id});
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  Future<void> _item(Trip t, TripItem i) async {
    final c = await showActionSheet<String>(context, title: i.title, actions: [
      (Icons.edit_rounded, 'Modifier', null, 'edit'),
      if (i.kind != 'stay' && !i.fixed && t.startsOn != t.endsOn) (Icons.event_repeat_rounded, 'Changer de jour', null, 'move'),
      if (i.kind == 'stay') (Icons.bed_rounded, 'Vérifier la chambre', t.room(i.id) == null ? 'Mesures, équipements, questions à poser' : 'Fiche commencée', 'room'),
      if (i.kind == 'stay' || i.kind == 'leg') (Icons.support_agent_rounded, 'Suivre une demande', 'Assistance, place ou chambre adaptée', 'request'),
      if (i.kind == 'stay') (Icons.mail_rounded, 'Demander une arrivée tardive', 'Un texte à relire. Rien n’est envoyé.', 'late'),
      i.fixed ? (Icons.lock_open_rounded, 'Libérer cette étape', 'Elle pourra changer de jour', 'fix') : (Icons.lock_rounded, 'Rendre cette étape fixe', 'Elle ne changera plus de jour', 'fix'),
      (Icons.delete_rounded, 'Retirer du voyage', i.booked ? 'La réservation elle-même n’est pas annulée' : null, 'remove'),
    ]);
    if (c == null || !mounted) return;
    switch (c) {
      case 'edit':
        await context.push('/trips/${t.id}/item?item=${i.id}');
      case 'room':
        final r = t.room(i.id);
        await context.push(r != null ? '/rooms/${r.brief.id}' : Uri(path: '/rooms', queryParameters: {'name': i.title, 'tripId': t.id, 'itemId': i.id}).toString());
      case 'request':
        await context.push(Uri(path: '/requests', queryParameters: {'tripId': t.id, 'itemId': i.id, 'title': i.title, 'date': i.date, 'kind': i.kind == 'stay' ? 'lodging' : 'train', if (i.kind == 'stay') 'backDate': i.endDate}).toString());
      case 'late':
        await context.push('/trips/${t.id}/late/${i.id}');
      case 'fix':
        await _change(t, {'op': 'edit', 'id': i.id, 'item': {...i.body, 'fixed': !i.fixed}});
      case 'move':
        final d = await pickDay(context, t.startsOn, t.endsOn, title: 'Quel jour ?', except: {i.date});
        if (d != null && mounted) await _change(t, {'op': 'move', 'id': i.id, 'date': d});
      case 'remove':
        if (await confirmAction(context, title: 'Retirer « ${i.title} » ?', body: i.booked ? 'La réservation elle-même n’est pas annulée. Ses billets restent dans le dossier.' : null, action: 'Retirer') && mounted) {
          await _change(t, {'op': 'remove', 'id': i.id});
        }
    }
  }

  Future<void> _copyDay(Trip t, String from) async {
    final to = await pickDay(context, t.startsOn, t.endsOn, title: 'Copier vers quel jour ?', except: {from});
    if (to != null && mounted) await _change(t, {'op': 'duplicateDay', 'from': from, 'to': to});
  }

  Future<void> _homeMinutes(Trip t) async {
    final r = await showAppSheet<({int? minutes})>(context, title: _homeField.label, builder: (_) => MinutesSheet(_homeField, t.homeMinutes));
    if (r != null && mounted) await _change(t, {'op': 'settings', 'homeMinutes': r.minutes});
  }

  /// Ce qu'un problème demande de faire, quand un seul geste suffit.
  Widget? _fix(Trip t, TripIssue i) {
    Widget go(String label, VoidCallback f, {String? spoken}) => TextButton(key: Key('fix-${i.code}${i.code == 'no_stay' ? '-${i.date}' : ''}'), onPressed: _busy ? null : f, child: Text(label, semanticsLabel: spoken));
    void add(String kind, [String more = '']) => context.push('/trips/${t.id}/item?kind=$kind$more');
    return switch (i.code) {
      'keys_late' => go('Préparer une demande d’arrivée tardive', () => context.push('/trips/${t.id}/late/${i.itemIds.last}')),
      'home_unknown' => go('Indiquer cette durée', () => _homeMinutes(t)),
      'no_outbound' => go('Ajouter le trajet aller', () => add('leg', '&date=${i.date}')),
      'no_return' => go('Ajouter le trajet retour', () => add('leg', '&date=${i.date}&direction=back')),
      'no_stay' => go('Ajouter un hébergement', () => add('stay', '&date=${i.date}'), spoken: 'Ajouter un hébergement, nuit du ${dayText(i.date)}'),
      _ when i.itemIds.isNotEmpty && i.code != 'ticket_differs' => go('Modifier « ${t.item(i.itemIds.last)?.title ?? 'cette étape'} »', () => context.push('/trips/${t.id}/item?item=${i.itemIds.last}')),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(tripProvider(widget.id));
    // Hors ligne, l'ancien contenu ne permet plus rien : l'écran mène à la copie du téléphone.
    final t = v.hasError ? null : v.value;
    return Scaffold(
      appBar: AppBar(title: BarTitle(t?.title ?? 'Voyage'), actions: [
        if (t != null) IconButton(key: const Key('trip-settings'), tooltip: 'Réglages du voyage', icon: const Icon(Icons.tune_rounded), onPressed: () => context.push('/trips/${t.id}/settings')),
      ]),
      bottomNavigationBar: t == null ? null : BottomActionBar(children: [PrimaryAction(key: const Key('trip-add'), label: 'Ajouter une étape', icon: Icons.add_rounded, busy: _busy, onPressed: () => _add(t))]),
      body: v.hasError && !v.isLoading
          ? ListView(children: [
              ErrorPanel.from(v.error!, onRetry: () => ref.invalidate(tripProvider(widget.id))),
              if (isOfflineError(ApiException.from(v.error!)))
                Padding(padding: const EdgeInsets.symmetric(horizontal: Space.m), child: OutlinedButton.icon(key: const Key('open-dossier'), onPressed: () => context.push('/trips/${widget.id}/dossier'), icon: const Icon(Icons.folder_rounded), label: const Text('Ouvrir le dossier gardé sur ce téléphone'))),
            ])
          : AsyncView<Trip>(value: v, onRetry: () => ref.invalidate(tripProvider(widget.id)), builder: _body),
    );
  }

  Widget _body(Trip t) {
    final p = context.palette;
    final kept = ref.watch(dossierProvider(t.id)).value?.kept;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      MergeSemantics(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(spanDays(t.startsOn, t.endsOn), style: Theme.of(context).textTheme.titleMedium),
          if (t.leaveHome != null) Text('Partir de chez vous à ${clock(t.leaveHome!)}.'),
          if (t.home != null) Text('De retour chez vous vers ${clock(t.home!)}, ${dayText(dayKey(t.home!))}.'),
        ]),
      ),
      const SizedBox(height: Space.m),
      if (t.issues.isEmpty && t.items.isNotEmpty)
        MergeSemantics(child: Row(children: [Icon(Icons.check_circle_rounded, color: p.verified), const SizedBox(width: Space.s), const Expanded(child: Text('Les étapes s’enchaînent, d’après vos durées.', key: Key('trip-ok'), style: TextStyle(fontWeight: FontWeight.w700)))]))
      else if (t.issues.isNotEmpty)
        GlassCard(
          key: const Key('trip-issues'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (n, i) in t.issues.where((i) => !i.missing).indexed) ...[if (n > 0) const SizedBox(height: Space.m), IssueLine(i), Align(alignment: Alignment.centerLeft, child: _fix(t, i))],
            if (t.issues.any((i) => i.missing)) ...[
              if (t.issues.any((i) => !i.missing)) const Divider(height: Space.l),
              Text('À compléter', style: TextStyle(fontWeight: FontWeight.w700, color: p.muted)),
              for (final i in t.issues.where((i) => i.missing)) Padding(padding: const EdgeInsets.only(top: Space.s), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(i.text), ?_fix(t, i)])),
            ],
          ]),
        ),
      for (final d in t.days) ..._day(t, d),
      const SectionHeader('Pendant le voyage'),
      ActionTile(
        key: const Key('dossier'), icon: Icons.folder_rounded, title: 'Dossier de voyage',
        subtitle: '${t.documents.isEmpty ? 'Références, adresses et billets' : plural(t.documents.length, 'pièce')}. ${kept == null ? 'Pas encore gardé sur ce téléphone.' : 'Gardé sur ce téléphone.'}',
        onTap: () => context.push('/trips/${t.id}/dossier'),
      ),
      ActionTile(key: const Key('trip-share'), icon: Icons.ios_share_rounded, title: 'Partager un résumé', subtitle: 'Sans référence, ni billet, ni note', onTap: () => context.push('/trips/${t.id}/share')),
    ]);
  }

  List<Widget> _day(Trip t, TripDay d) {
    final p = context.palette;
    final copyable = t.startsOn != t.endsOn && t.items.any((i) => i.date == d.date && (i.kind == 'activity' || i.kind == 'assist'));
    return [
      SectionHeader(dayTitle(d.date)),
      if (d.steps.isEmpty) Text('Rien de prévu.', style: TextStyle(color: p.muted)),
      for (final s in d.steps) _step(t, s),
      Wrap(spacing: Space.s, children: [
        TextButton.icon(key: Key('add-${d.date}'), onPressed: _busy ? null : () => _add(t, date: d.date), icon: const Icon(Icons.add_rounded), label: Text('Ajouter', semanticsLabel: 'Ajouter une étape, ${dayText(d.date)}')),
        if (copyable) TextButton.icon(key: Key('copy-${d.date}'), onPressed: _busy ? null : () => _copyDay(t, d.date), icon: const Icon(Icons.copy_rounded), label: Text('Copier ce jour', semanticsLabel: 'Copier ${dayText(d.date)}')),
      ]),
    ];
  }

  Widget _step(Trip t, TripStep s) {
    final p = context.palette;
    final i = t.item(s.itemId);
    final (icon, time) = switch (s.kind) {
      'leave_home' => (Icons.logout_rounded, s.startAt == null ? 'Heure inconnue' : clock(s.startAt!)),
      'home' => (Icons.home_rounded, s.startAt == null ? 'Heure inconnue' : 'Vers ${clock(s.startAt!)}'),
      'check_in' => (Icons.key_rounded, s.startAt == null ? 'Heure inconnue' : 'Vers ${clock(s.startAt!)}'),
      'check_out' => (Icons.no_luggage_rounded, 'Avant ${clock(s.endAt!)}'),
      'to_stay' => (Icons.hotel_rounded, s.endAt == null ? 'Heure inconnue' : 'Vers ${clock(s.endAt!)}'),
      _ => (itemKinds[i?.kind]?.$1 ?? Icons.event_rounded, '${clock(s.startAt!)} à ${clock(s.endAt!)}'),
    };
    final o = i?.original;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (s.hasTravel && s.kind != 'leave_home')
        Padding(
          padding: const EdgeInsets.only(left: 40, bottom: 2),
          child: Text(s.travelMinutes == null ? 'Trajet : durée inconnue' : s.travelMinutes == 0 ? 'Sur place, sans trajet' : 'Trajet : ${minutesText(s.travelMinutes!)}${s.published ? ', horaires publiés' : ''}', style: TextStyle(color: s.travelMinutes == null ? p.declared : p.muted)),
        ),
      ListRow(
        key: s.kind == 'item' ? Key('item-${s.itemId}') : null,
        onTap: i == null || _busy ? null : () => _item(t, i),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: p.primary),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(time, style: TextStyle(color: p.muted)),
              Text(s.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (s.kind == 'item' && i!.kind == 'leg') Text('${i.json['from']} à ${i.json['to']}'),
              if ((s.kind == 'item' || s.kind == 'check_in') && i != null) ...[
                if (i.booked) Text('Réservé${i.refMasked == null ? '' : ', référence gardée dans le dossier'}'),
                if (i.toBook) Text('À réserver par vous', style: TextStyle(color: p.declared)),
                if (o != null) Text('Billet : ${o['date'] == i.date ? '' : '${dayText(o['date'] as String)}, '}${clockText(o['start'] as String)} à ${clockText(o['end'] as String)}'),
                if (i.fixed) const Text('Étape fixe'),
                if (i.kind == 'stay' && t.room(i.id)?.brief.chosen != null) Text('Chambre ${t.room(i.id)!.brief.chosen} : ${roomStatus(t.room(i.id)!.brief.review, t.room(i.id)!.brief.problems, t.room(i.id)!.brief.toAsk)}'),
              ],
            ]),
          ),
          if (i != null) Icon(Icons.more_horiz_rounded, color: p.muted),
        ]),
      ),
    ]);
  }
}

/// Dates, durées et planning du voyage.
class TripSettingsScreen extends ConsumerStatefulWidget {
  final String id;
  const TripSettingsScreen({super.key, required this.id});
  @override
  ConsumerState<TripSettingsScreen> createState() => _TripSettingsScreenState();
}

class _TripSettingsScreenState extends ConsumerState<TripSettingsScreen> {
  bool _busy = false;

  Future<void> _set(Trip t, Json change) async {
    if (_busy) return;
    await applyChange(context, ref, t, {'op': 'settings', ...change}, (b) => setState(() => _busy = b));
  }

  Future<void> _rename(Trip t) async {
    final n = await showAppSheet<String>(context, title: 'Nom du voyage', form: true, builder: (_) => _TitleForm(t.title));
    if (n != null && n != t.title && mounted) await _set(t, {'title': n});
  }

  Future<void> _date(Trip t, {required bool end}) async {
    final now = dayOf(end ? t.endsOn : t.startsOn);
    final first = end ? dayOf(t.startsOn) : dayOf(nextDay(t.endsOn, -20)), last = end ? dayOf(nextDay(t.startsOn, 20)) : dayOf(t.endsOn);
    final d = await showDatePicker(context: context, initialDate: now, firstDate: first, lastDate: last, helpText: end ? 'Dernier jour' : 'Premier jour');
    if (d != null && mounted) await _set(t, {end ? 'endsOn' : 'startsOn': dayKey(d)});
  }

  Future<void> _delete(Trip t) async {
    if (!await confirmAction(context, title: 'Supprimer ce voyage ?', body: 'Ses étapes, ses billets et leur copie sur ce téléphone seront effacés. Vos réservations ne sont pas annulées.', action: 'Supprimer') || !mounted) return;
    try {
      await ref.read(repositoryProvider).deleteTrip(t.id);
      await forgetDossier(ref, t.id);
      if (!mounted) return;
      ref.invalidate(tripsProvider);
      if (t.inCalendar) ref.invalidate(agendaProvider);
      showDone(context, 'Voyage supprimé');
      context.go('/trips');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const BarTitle('Réglages du voyage')),
        body: AsyncView<Trip>(
          value: ref.watch(tripProvider(widget.id)),
          onRetry: () => ref.invalidate(tripProvider(widget.id)),
          builder: (t) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            GlassCard(
              padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                AnswerRow(key: const Key('set-title'), icon: Icons.label_rounded, label: 'Nom', value: t.title, onTap: _busy ? null : () => _rename(t)),
                AnswerRow(icon: Icons.flight_takeoff_rounded, label: 'Premier jour', value: dayTitle(t.startsOn), onTap: _busy ? null : () => _date(t, end: false)),
                AnswerRow(icon: Icons.event_rounded, label: 'Dernier jour', value: dayTitle(t.endsOn), onTap: _busy ? null : () => _date(t, end: true)),
                AnswerRow(
                  key: const Key('set-home'), icon: _homeField.icon, label: _homeField.label, value: t.homeMinutes == null ? 'Inconnu' : minutesText(t.homeMinutes!),
                  onTap: _busy ? null : () async {
                    final r = await showAppSheet<({int? minutes})>(context, title: _homeField.label, builder: (_) => MinutesSheet(_homeField, t.homeMinutes));
                    if (r != null && mounted) await _set(t, {'homeMinutes': r.minutes});
                  },
                ),
              ]),
            ),
            const SizedBox(height: Space.s),
            GlassCard(child: StepperField(label: 'Marge souhaitée entre deux étapes', value: t.marginMinutes, min: 0, max: 120, step: 5, format: minutesText, onChanged: (v) => _set(t, {'marginMinutes': v}))),
            SwitchListTile(
              key: const Key('set-calendar'), contentPadding: EdgeInsets.zero, value: t.inCalendar, onChanged: _busy ? null : (v) => _set(t, {'inCalendar': v}),
              title: const Text('Montrer les étapes dans mon planning'), subtitle: const Text('Vos autres rendez-vous, soins et routines ne sont pas déplacés.'),
            ),
            const SizedBox(height: Space.m),
            TextButton.icon(key: const Key('trip-delete'), style: TextButton.styleFrom(foregroundColor: context.palette.danger), onPressed: _busy ? null : () => _delete(t), icon: const Icon(Icons.delete_rounded), label: const Text('Supprimer ce voyage')),
          ]),
        ),
      );
}

class _TitleForm extends StatefulWidget {
  final String value;
  const _TitleForm(this.value);
  @override
  State<_TitleForm> createState() => _TitleFormState();
}

class _TitleFormState extends State<_TitleForm> {
  late final _c = TextEditingController(text: widget.value);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: _c, maxLength: 120, autofocus: true, decoration: const InputDecoration(labelText: 'Nom'), onChanged: (_) => setState(() {})),
        const SizedBox(height: Space.s),
        PrimaryAction(label: 'Garder ce nom', onPressed: _c.text.trim().isEmpty ? null : () => Navigator.pop(context, _c.text.trim())),
      ]);
}
