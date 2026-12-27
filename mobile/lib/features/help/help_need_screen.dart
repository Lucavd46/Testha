import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart';
import '../life/life_widgets.dart' show helperRoleLabels, minutesLabel;
import '../together/activity.dart';
import '../together/widgets.dart';
import 'help_screen.dart';
import 'received_help_screen.dart' show AskSummary;

const _askState = {
  'PENDING': 'Réponse attendue', 'EXPIRED': 'Pas de réponse dans le délai', 'ACCEPTED': 'A accepté', 'DECLINED': 'Ne peut pas', 'PROPOSED': 'Propose un autre horaire', 'QUIT': 'Ne peut plus venir', 'TAKEN': 'Plus nécessaire : déjà couvert',
};

/// Un besoin : ses dates, les réponses, et une seule action à la fois. Aucune demande ne part sans aperçu.
class HelpNeedScreen extends ConsumerStatefulWidget {
  final String id;
  const HelpNeedScreen({super.key, required this.id});
  @override
  ConsumerState<HelpNeedScreen> createState() => _HelpNeedState();
}

class _HelpNeedState extends ConsumerState<HelpNeedScreen> with BusyAction {
  late final Live<HelpNeed> _live = Live(() => ref.read(repositoryProvider).helpNeed(widget.id));
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    await _live.reload(quiet: quiet);
    // Les réponses viennent d'être lues : la pastille d'activité suit.
    if (mounted) await ref.read(togetherActivityProvider.notifier).refresh();
  }

  Future<bool> _do(Future<void> Function(Repository r) f, {String? done}) async {
    setState(() => _error = null);
    final ok = await run(f, onError: (e) => setState(() => _error = e.message));
    if (!mounted) return false;
    ref.invalidate(agendaProvider);
    await _load(quiet: true);
    if (ok && done != null && mounted) showDone(context, done);
    return ok;
  }

  Future<DateTime?> _pick(HelpSlot s) async {
    final now = DateTime.now();
    final origin = DateTime.parse(s.date);
    final first = DateUtils.dateOnly(origin.subtract(const Duration(days: 14)).isBefore(now) ? now : origin.subtract(const Duration(days: 14)));
    final initial = DateUtils.dateOnly(s.startAt).isBefore(first) ? first : DateUtils.dateOnly(s.startAt);
    final d = await showDatePicker(context: context, initialDate: initial, firstDate: first, lastDate: origin.add(const Duration(days: 14)), helpText: 'Nouveau jour');
    if (d == null || !mounted) return null;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(s.startAt), initialEntryMode: TimePickerEntryMode.input, helpText: 'Heure de début');
    return t == null ? null : DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  Future<void> _move(HelpNeed n, HelpSlot s) async {
    final at = await _pick(s);
    if (at == null || !mounted) return;
    final when = '${dayLabel(at)} à ${hm(at)}';
    final body = <String, dynamic>{'kind': 'MOVE', 'startAt': at.toUtc().toIso8601String()};
    final others = n.freq == null ? '' : ' Les autres dates ne changent pas.';
    if (s.covered && s.askId == null) {
      final agreed = await showActionSheet<bool>(context, title: 'Déplacer au $when', actions: [
        (Icons.check_rounded, 'C’est convenu avec ${s.who}', 'Le créneau reste couvert', true),
        (Icons.help_outline_rounded, 'Pas encore', 'Le créneau sera à couvrir', false),
      ]);
      if (agreed == null) return;
      body['agreed'] = agreed;
    } else if (!await confirmAction(context, title: 'Déplacer au $when ?', danger: false, action: 'Déplacer',
        body: s.covered ? '${s.who} devra confirmer ce nouvel horaire. En attendant, ce créneau est à couvrir.$others' : 'Les personnes déjà sollicitées pour ce créneau devront répondre à nouveau.$others')) {
      return;
    }
    await _do((r) => r.changeHelpDay(n.id, s.date, body), done: 'Seule cette date a changé');
  }

  Future<void> _slot(HelpNeed n, HelpSlot s) async {
    final skipped = s.state == 'SKIPPED';
    final a = await showActionSheet<String>(context, title: cap(slotWhen(s)), actions: [
      if (!skipped && !s.covered) (Icons.person_add_rounded, 'Demander à quelqu’un', 'Une seule personne, après aperçu', 'ask'),
      if (!skipped && !s.covered) (Icons.handshake_rounded, 'Noter une aide convenue', 'Personne n’est contacté', 'cover'),
      if (!skipped) (Icons.schedule_rounded, 'Changer l’horaire', n.freq == null ? null : 'Cette date seulement', 'move'),
      if (s.covered && s.askId == null) (Icons.person_off_rounded, '${s.who} ne peut pas venir', 'Le créneau sera à couvrir', 'uncover'),
      if (!skipped) n.freq != null ? (Icons.event_busy_rounded, 'Pas d’aide ce jour-là', 'Les autres dates ne changent pas', 'skip') : (Icons.event_busy_rounded, 'Annuler cette aide', null, 'skip'),
      if (skipped || s.moved || s.gap == 'QUIT') (Icons.undo_rounded, skipped ? 'Rétablir cette date' : 'Revenir à l’horaire habituel', null, 'restore'),
    ]);
    if (a == null || !mounted) return;
    switch (a) {
      case 'ask':
        await _ask(n, n.freq == null ? null : s);
      case 'cover':
        await _cover(n, s);
      case 'move':
        await _move(n, s);
      case 'uncover':
        await _do((r) => r.changeHelpDay(n.id, s.date, {'kind': 'UNCOVER'}));
      case 'skip':
        await _skip(n, s);
      case 'restore':
        await _do((r) => r.changeHelpDay(n.id, s.date, null));
    }
  }

  Future<void> _skip(HelpNeed n, HelpSlot s) async {
    if (s.askId != null && !await confirmAction(context, title: n.freq == null ? 'Annuler cette aide ?' : 'Annuler cette date ?', action: n.freq == null ? 'Annuler l’aide' : 'Annuler la date', cancel: 'Garder', body: '${s.who} le verra dans l’application. Prévenez aussi cette personne vous-même si c’est proche.')) return;
    await _do((r) => r.changeHelpDay(n.id, s.date, {'kind': 'SKIP'}), done: n.freq == null ? 'Aide annulée' : 'Annulé pour ce jour seulement');
  }

  Widget _planGone(HelpNeed n) {
    final next = n.slots.where((s) => !s.past && s.state != 'SKIPPED').firstOrNull;
    if (next == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: GlassCard(tint: context.palette.declared.withValues(alpha: 0.10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Cette sortie est annulée', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: Space.xs),
        Text(n.freq == null ? 'L’aide reste prévue tant que vous ne l’annulez pas.' : 'La série continue. Pour annuler une date, choisissez-la ci-dessous.'),
        if (n.freq == null) ...[
          const SizedBox(height: Space.s),
          FilledButton(key: const Key('help-cancel'), onPressed: busy ? null : () => _skip(n, next), child: const Text('Annuler cette aide', textAlign: TextAlign.center)),
        ],
      ])),
    );
  }

  Future<void> _cover(HelpNeed n, HelpSlot s) async {
    List<HelperPerson>? people;
    if (!await run((r) async => people = await r.helpers()) || !mounted) return;
    if (people!.isEmpty) {
      final add = await confirmAction(context, title: 'Aucune personne enregistrée', danger: false, body: 'Ajoutez d’abord cette personne dans « Aides et accompagnateurs ».', action: 'Ajouter');
      if (add && mounted) await context.push('/life/helpers');
      return;
    }
    final id = await showActionSheet<String>(context, title: 'Qui vient ${dayLabel(s.startAt)} ?', actions: [for (final h in people!) (Icons.person_rounded, h.name, helperRoleLabels[h.role], h.id)]);
    if (id != null && mounted) await _do((r) => r.changeHelpDay(n.id, s.date, {'kind': 'COVER', 'helperId': id}));
  }

  /// Choisir une personne, un délai, relire exactement ce qu'elle lira, puis envoyer.
  Future<void> _ask(HelpNeed n, HelpSlot? slot) async {
    TogetherDashboard? home;
    ApiException? closed;
    await run((r) async => home = await r.together(), onError: (e) => closed = e);
    if (!mounted) return;
    if (home == null) return setState(() => _error = closed?.message);
    final friends = [for (final c in home!.connections) if (c.state == 'FRIEND') c];
    if (friends.isEmpty) {
      final go = await confirmAction(context, title: 'Aucun contact pour le moment', danger: false, action: 'Ouvrir Together', body: 'Pour demander dans l’application, la personne doit être un de vos contacts Together. Vous pouvez aussi noter une aide convenue par téléphone.');
      if (go && mounted) await context.push('/together');
      return;
    }
    final link = await showActionSheet<String>(context, title: 'À qui demander ?', actions: [
      for (final c in friends) (Icons.person_rounded, c.profile.alias, _known(n, slot, c.id), c.id),
    ]);
    if (link == null || !mounted) return;
    final start = (slot ?? n.slots.where((s) => s.state != 'SKIPPED' && s.from.isAfter(DateTime.now())).firstOrNull)?.from;
    final now = DateTime.now();
    final replyBy = await showActionSheet<Object>(context, title: 'Réponse souhaitée avant', actions: [
      for (final (hours, label) in const [(3, 'Dans 3 heures'), (24, 'Dans 24 heures'), (48, 'Dans 2 jours'), (120, 'Dans 5 jours')])
        if (start == null || now.add(Duration(hours: hours)).isBefore(start)) (Icons.timer_outlined, label, togetherDate(now.add(Duration(hours: hours))), now.add(Duration(hours: hours))),
      (Icons.event_rounded, 'Avant le début de l’aide', start == null ? null : togetherDate(start), start ?? 0),
    ]);
    if (replyBy == null || !mounted) return;
    final body = <String, dynamic>{'needId': n.id, 'connectionId': link, 'date': ?slot?.date, if (replyBy is DateTime) 'replyBy': replyBy.toUtc().toIso8601String()};
    ({String to, ReceivedHelp ask})? preview;
    if (!await run((r) async => preview = await r.previewHelpAsk(body), onError: (e) => setState(() => _error = e.message)) || !mounted) return;
    final send = await showAppSheet<bool>(context, title: 'Ce que ${preview!.to} lira', builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AskSummary(preview!.ask),
      const SizedBox(height: Space.m),
      const Text('Votre note, votre sortie, vos besoins et votre planning ne sont pas envoyés.'),
      const SizedBox(height: Space.m),
      PrimaryAction(key: const Key('help-send'), icon: Icons.send_rounded, label: 'Envoyer à ${preview!.to}', onPressed: () => Navigator.pop(ctx, true)),
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Ne pas envoyer')),
    ]));
    if (send == true && mounted) await _do((r) => r.sendHelpAsk(body), done: 'Demande envoyée à ${preview!.to}');
  }

  String? _known(HelpNeed n, HelpSlot? slot, String connection) {
    final a = n.asks.where((a) => a.connectionId == connection && (slot == null || a.date == slot.date)).firstOrNull;
    return a == null ? null : _askState[a.state];
  }

  Future<void> _decide(HelpNeed n, HelpAskInfo a, {bool plan = false}) async {
    final at = a.proposal!;
    if (!await _do((r) => r.decideHelp(a.id, true), done: '${a.name} viendra') || !plan || !mounted) return;
    // Le nouveau départ n'est qu'un aperçu : la personne l'applique, ou non, sur l'écran du plan.
    await context.push('/plans/${at.planId}/edit?depart=${hm(at.suggested!)}');
  }

  Widget _proposal(HelpNeed n, HelpAskInfo a) {
    final at = a.proposal!;
    final late = at.lateMinutes > 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(tint: context.palette.declared.withValues(alpha: 0.10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${a.name} propose un autre horaire', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: Space.xs),
        Text(a.date == null ? 'Pour toute la série : de ${hm(at.startAt)} à ${hm(at.endAt)}' : '${cap(dayLabel(at.startAt))}, de ${hm(at.startAt)} à ${hm(at.endAt)}', style: const TextStyle(fontWeight: FontWeight.w700)),
        Text('Vous aviez demandé : ${a.date == null ? '' : '${dayLabel(at.originalStartAt)}, '}${hm(at.originalStartAt)}.'),
        if (late) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('L’aide finirait ${minutesLabel(at.lateMinutes)} après votre départ prévu à ${hm(at.departure!)} pour « ${at.planTitle} ».', style: const TextStyle(fontWeight: FontWeight.w600))),
        const SizedBox(height: Space.s),
        if (late) FilledButton(key: const Key('help-accept-shift'), onPressed: busy ? null : () => _decide(n, a, plan: true), child: const Text('Accepter et revoir mon départ', textAlign: TextAlign.center)),
        if (late) const SizedBox(height: Space.s),
        late
            ? OutlinedButton(onPressed: busy ? null : () => _decide(n, a), child: const Text('Accepter sans changer mon départ', textAlign: TextAlign.center))
            : FilledButton(key: const Key('help-accept'), onPressed: busy ? null : () => _decide(n, a), child: const Text('Accepter cet horaire', textAlign: TextAlign.center)),
        TextButton(onPressed: busy ? null : () => _do((r) => r.decideHelp(a.id, false), done: 'Demande renvoyée à ${a.name}'), child: const Text('Garder mon horaire et redemander', textAlign: TextAlign.center)),
      ])),
    );
  }

  Widget _asked(HelpNeed n, HelpAskInfo a) => Padding(
        padding: const EdgeInsets.only(bottom: Space.s),
        child: GlassCard(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.xs, Space.s), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text([if (n.freq != null) a.date == null ? 'Toute la série' : cap(localDay(a.date!)), a.state == 'PENDING' ? 'Réponse attendue avant : ${togetherDate(a.replyBy)}' : _askState[a.state] ?? a.state].join('\n')),
          ])),
          IconButton(tooltip: 'Retirer l’accès de ${a.name}${a.date == null ? '' : ', ${localDay(a.date!)}'}', icon: const Icon(Icons.person_remove_rounded), onPressed: busy ? null : () async {
            final active = a.state == 'ACCEPTED';
            if (await confirmAction(context, title: 'Retirer l’accès de ${a.name} ?', action: 'Retirer', body: '${active ? 'Le créneau sera de nouveau à couvrir. ' : ''}Son ancien lien ne marchera plus. ${a.name} ne sera pas prévenu·e : faites-le vous-même si besoin.') && mounted) {
              await _do((r) => r.revokeHelp(a.id), done: 'Accès retiré');
            }
          }),
        ])),
      );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    ref.listen(togetherActivityProvider.select((a) => a?.items.where((i) => i.needId == widget.id).map((i) => '${i.key}${i.at}').join()), (before, now) {
      if (before != null && before != now && (now ?? '').isNotEmpty && !busy) _load(quiet: true);
    });
    return ListenableBuilder(listenable: _live, builder: (context, _) {
      final need = _live.data;
      final open = need?.slots.where((s) => !s.past && s.state != 'SKIPPED' && !s.covered).toList() ?? const <HelpSlot>[];
      // Toute la série si personne ne la tient, sinon seulement la première date à couvrir.
      final series = need != null && need.freq != null && !need.noted && !need.asks.any((a) => a.date == null && a.state == 'ACCEPTED');
      return Scaffold(
        appBar: AppBar(title: BarTitle(need?.label ?? 'Aide humaine'), actions: [IconButton(tooltip: 'Actualiser', onPressed: busy ? null : _load, icon: const Icon(Icons.refresh_rounded))]),
        bottomNavigationBar: open.isEmpty ? null : BottomActionBar(children: [PrimaryAction(key: const Key('help-ask'), icon: Icons.person_add_rounded, busy: busy, label: need!.freq == null || series ? 'Demander à quelqu’un' : 'Trouver un remplaçant', onPressed: () => _ask(need, need.freq == null || series ? null : open.first))]),
        body: LiveView<HelpNeed>(live: _live, loadingLabel: 'Chargement de l’aide', builder: (context, n) {
          final proposals = [for (final a in n.asks) if (a.proposal != null) a];
          return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            Text(needRhythm(n), style: Theme.of(context).textTheme.titleMedium),
            Text(n.windowStart == n.windowEnd ? minutesLabel(n.durationMinutes) : 'Entre ${n.windowStart} et ${n.windowEnd}, ${minutesLabel(n.durationMinutes)}'),
            if (n.helperName != null) Text('Convenu avec ${n.helperName}'),
            if (n.planTitle != null) Text('Pour votre sortie « ${n.planTitle} »'),
            if (n.planCancelled && !n.past) _planGone(n),
            if (n.note != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('Note pour vous : ${n.note}', style: TextStyle(color: p.muted))),
            if (_error != null) InlineError(_error!),
            const SizedBox(height: Space.s),
            for (final a in proposals) _proposal(n, a),
            SectionHeader(n.freq == null ? 'Date' : 'Prochaines dates'),
            for (final s in n.slots) Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(padding: EdgeInsets.zero, child: ListTile(
                key: Key('slot-${s.date}'),
                minTileHeight: 68,
                leading: Icon(slotLook(context, s).$1, color: slotLook(context, s).$2),
                title: Text(cap(slotWhen(s)), style: TextStyle(fontWeight: FontWeight.w700, decoration: s.state == 'SKIPPED' ? TextDecoration.lineThrough : null)),
                subtitle: Text('${slotStateText(s)}${s.moved ? '\nHoraire changé pour cette date' : ''}'),
                trailing: s.past ? null : const Icon(Icons.chevron_right_rounded),
                onTap: busy || s.past ? null : () => _slot(n, s),
              )),
            ),
            if (n.asks.isNotEmpty) const SectionHeader('Personnes sollicitées'),
            for (final a in n.asks) _asked(n, a),
            const SizedBox(height: Space.m),
            OutlinedButton.icon(onPressed: busy ? null : () async {
              await context.push('/life/help/${n.id}/edit', extra: n);
              if (mounted) await _load(quiet: true);
            }, icon: const Icon(Icons.edit_rounded), label: const Text('Modifier')),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(onPressed: busy ? null : () async {
              if (!await confirmAction(context, title: 'Supprimer cette aide ?', action: 'Supprimer', body: 'Toutes ses dates et ses demandes seront effacées. Les personnes concernées ne sont pas prévenues : faites-le vous-même si besoin.') || !mounted) return;
              if (await run((r) => r.deleteHelp(n.id), onError: (e) => setState(() => _error = e.message)) && context.mounted) {
                ref.invalidate(agendaProvider);
                context.pop();
              }
            }, icon: Icon(Icons.delete_outline_rounded, color: p.danger), label: Text('Supprimer', style: TextStyle(color: p.danger))),
          ]);
        }),
      );
    });
  }
}
