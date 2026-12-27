import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_widgets.dart' show minutesLabel;
import '../together/activity.dart';
import '../together/widgets.dart';
import 'help_screen.dart';

/// La demande, écrite de la même façon dans l'aperçu et chez la personne qui la reçoit.
class AskSummary extends StatelessWidget {
  final ReceivedHelp ask;
  const AskSummary(this.ask, {super.key});
  @override
  Widget build(BuildContext context) {
    final a = ask;
    final t = Theme.of(context).textTheme;
    final flexible = a.slots.any((s) => s.flexible);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${a.from} vous demande : ${a.task ?? 'une aide'}', style: t.titleMedium),
      const SizedBox(height: Space.xs),
      if (a.recurrenceLabel != null) Text('${cap(a.recurrenceLabel!)}${a.endsOn == null ? '' : ', jusqu’au ${localDay(a.endsOn!)}'}'),
      Text('Durée : ${minutesLabel(a.durationMinutes)}${flexible ? ', à l’heure de votre choix dans la plage' : ''}'),
      const SizedBox(height: Space.s),
      for (final s in a.slots) Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text('${cap(slotWhen(s))}${s.moved ? ' (horaire changé)' : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
      if (a.state == 'PENDING') Text('Répondre avant : ${togetherDate(a.replyBy)}'),
    ]);
  }
}

/// Aide demandée par un contact. La personne qui aide répond ici, et ne voit rien d'autre du compte.
class ReceivedHelpScreen extends ConsumerStatefulWidget {
  final String id;
  const ReceivedHelpScreen({super.key, required this.id});
  @override
  ConsumerState<ReceivedHelpScreen> createState() => _ReceivedHelpState();
}

class _ReceivedHelpState extends ConsumerState<ReceivedHelpScreen> with BusyAction {
  late final Live<ReceivedHelp> _live = Live(() => ref.read(repositoryProvider).receivedHelpOne(widget.id));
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
    if (mounted) await ref.read(togetherActivityProvider.notifier).refresh();
  }

  Future<void> _answer(Map<String, dynamic> body, String done) async {
    setState(() => _error = null);
    final ok = await run((r) => r.answerHelp(widget.id, body), onError: (e) => setState(() => _error = e.message));
    if (!mounted) return;
    // Même refusée, la réponse a pu changer l'état : quelqu'un d'autre a accepté entre-temps.
    await _load(quiet: true);
    if (ok && mounted) showDone(context, done);
  }

  Future<String?> _time(DateTime initial, String help) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial), initialEntryMode: TimePickerEntryMode.input, helpText: help);
    return t == null ? null : '${two(t.hour)}:${two(t.minute)}';
  }

  DateTime _at(DateTime day, String t) => DateTime(day.year, day.month, day.day, int.parse(t.substring(0, 2)), int.parse(t.substring(3)));

  Future<void> _accept(ReceivedHelp a) async {
    final s = a.slots.first;
    final body = <String, dynamic>{'answer': 'ACCEPT'};
    if (s.flexible) {
      final t = await _time(s.from, 'À quelle heure arrivez-vous ?');
      if (t == null) return;
      if (a.series) {
        body['startTime'] = t;
      } else {
        // Une plage de nuit continue le lendemain.
        final at = _at(s.from, t);
        body['startAt'] = (at.isBefore(s.from) ? _at(s.to, t) : at).toUtc().toIso8601String();
      }
    }
    await _answer(body, 'Merci. ${a.from} le verra dans l’application');
  }

  Future<void> _propose(ReceivedHelp a) async {
    final s = a.slots.first;
    if (a.series) {
      final t = await _time(s.startAt, 'Autre heure, pour toute la série');
      if (t != null) await _answer({'answer': 'PROPOSE', 'startTime': t}, 'Horaire proposé à ${a.from}');
      return;
    }
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: s.from.isBefore(now) ? now : s.from, firstDate: now, lastDate: s.from.add(const Duration(days: 14)), helpText: 'Autre jour');
    if (d == null || !mounted) return;
    final t = await _time(s.startAt, 'Heure d’arrivée');
    if (t != null) await _answer({'answer': 'PROPOSE', 'startAt': _at(d, t).toUtc().toIso8601String()}, 'Horaire proposé à ${a.from}');
  }

  Future<void> _quit(ReceivedHelp a, [HelpSlot? s]) async {
    final sure = await confirmAction(context,
        title: s == null ? 'Arrêter cette aide ?' : 'Ne pas venir ${dayLabel(s.startAt)} ?',
        body: '${a.from} verra que ce créneau est à couvrir. ${s == null || !a.series ? '' : 'Vos autres dates ne changent pas. '}Si c’est proche, prévenez aussi directement.', action: s == null ? 'Arrêter' : 'Je ne peux pas');
    if (sure && mounted) await _answer({'answer': 'QUIT', if (s != null && a.series) 'date': s.date}, 'C’est noté');
  }

  Widget _state(ReceivedHelp a) {
    final p = context.palette;
    final (icon, color, text) = switch (a.state) {
      'ACCEPTED' => (Icons.check_circle_rounded, p.verified, a.cancelled ? '${a.from} n’a plus besoin de vous à cette date.' : 'Vous avez accepté. Merci.'),
      'PROPOSED' => (Icons.update_rounded, p.declared, 'Vous avez proposé ${a.series ? '${a.startTime} pour toute la série' : togetherDate(a.startAt!)}. ${a.from} doit encore répondre.'),
      'TAKEN' => (Icons.info_rounded, p.primary, 'Quelqu’un d’autre a déjà accepté cette aide. Merci d’avoir répondu : vous n’avez rien à faire.'),
      'EXPIRED' => (Icons.timer_off_rounded, p.muted, 'Le délai de réponse est passé.'),
      'DECLINED' => (Icons.info_rounded, p.muted, 'Vous avez répondu que vous ne pouviez pas.'),
      'QUIT' => (Icons.info_rounded, p.muted, 'Vous ne participez plus à cette aide.'),
      _ => (Icons.mail_rounded, p.primary, 'Votre réponse est libre. Aucune raison ne vous sera demandée.'),
    };
    return GlassCard(tint: color.withValues(alpha: 0.10), child: Row(children: [
      Icon(icon, color: color),
      const SizedBox(width: Space.s),
      Expanded(child: Semantics(liveRegion: true, child: Text(text, key: const Key('help-state')))),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Demande d’aide'), actions: [IconButton(tooltip: 'Actualiser', onPressed: busy ? null : _load, icon: const Icon(Icons.refresh_rounded))]),
      body: LiveView<ReceivedHelp>(live: _live, loadingLabel: 'Chargement de la demande', builder: (context, a) => ListView(padding: const EdgeInsets.all(Space.m), children: [
        _state(a),
        const SizedBox(height: Space.m),
        if (a.state == 'ACCEPTED') ...[
          Text('${a.task ?? 'Aide'} pour ${a.from}', style: Theme.of(context).textTheme.titleMedium),
          for (final s in a.slots) Padding(
            padding: const EdgeInsets.only(top: Space.s),
            child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(cap(slotWhen(s)), style: const TextStyle(fontWeight: FontWeight.w700)),
              if (s.moved) const Text('Horaire changé pour cette date'),
              if (!a.cancelled && !s.past) TextButton(onPressed: busy ? null : () => _quit(a, s), child: actionLabel('Je ne peux pas venir', dayLabel(s.startAt))),
            ])),
          ),
        ] else
          GlassCard(child: AskSummary(a)),
        for (final c in a.clashes) Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.warning_amber_rounded, color: p.declared),
            const SizedBox(width: Space.s),
            Expanded(child: Text('Vous avez déjà « ${c.title} », ${dayLabel(c.startAt)} de ${hm(c.startAt)} à ${hm(c.endAt)}. Vous seul·e voyez cette ligne.')),
          ]),
        ),
        if (_error != null) InlineError(_error!),
        const SizedBox(height: Space.m),
        if (a.waiting && a.slots.isNotEmpty) ...[
          PrimaryAction(key: const Key('help-yes'), icon: Icons.check_rounded, busy: busy, label: a.slots.first.flexible ? 'Accepter et choisir l’heure' : 'Accepter', onPressed: () => _accept(a)),
          const SizedBox(height: Space.s),
          OutlinedButton.icon(key: const Key('help-other'), onPressed: busy ? null : () => _propose(a), icon: const Icon(Icons.update_rounded), label: const Text('Proposer un autre horaire')),
          const SizedBox(height: Space.s),
          OutlinedButton(key: const Key('help-no'), onPressed: busy ? null : () => _answer({'answer': 'DECLINE'}, 'Réponse envoyée à ${a.from}'), child: const Text('Je ne peux pas')),
        ],
        if (a.state == 'ACCEPTED' && a.series) OutlinedButton(onPressed: busy ? null : () => _quit(a), child: const Text('Arrêter toute la série')),
      ])),
    );
  }
}
