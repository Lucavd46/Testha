import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'activity.dart';
import 'poll_screens.dart' show pollOptionLabel;
import 'widgets.dart';

/// Récapitulatif d'un groupe : ce qui attend ma réponse, puis ce qui est décidé.
class TogetherSummaryScreen extends ConsumerStatefulWidget {
  final String groupId;
  const TogetherSummaryScreen({super.key, required this.groupId});
  @override
  ConsumerState<TogetherSummaryScreen> createState() => _TogetherSummaryState();
}

class _TogetherSummaryState extends ConsumerState<TogetherSummaryScreen> {
  late final _live = Live<TogetherSummary>(() => ref.read(repositoryProvider).togetherSummary(widget.groupId));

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

  Future<void> _open(String path) async {
    await context.push(path);
    if (!mounted) return;
    ref.read(togetherActivityProvider.notifier).refresh(force: true).ignore();
    await _live.reload(quiet: true);
  }
  String _outingPath(String id) => '/together/groups/${widget.groupId}/outings/$id';

  Widget _waiting(TogetherWaiting w) => ActionTile(
    icon: switch (w.kind) { 'POLL' => Icons.how_to_vote_rounded, 'MEET' => Icons.event_available_rounded, 'CONSULT' => Icons.groups_rounded, 'RIDE_REQUEST' => Icons.directions_car_rounded, _ => Icons.celebration_rounded },
    title: switch (w.kind) { 'POLL' => 'Voter : ${w.title}', 'MEET' => 'Dire quand vous pouvez : ${w.title}', 'CONSULT' => 'Donner vos heures libres : ${w.title}', 'RIDE_REQUEST' => 'Répondre à une demande de trajet : ${w.title}', _ => 'Dire si vous venez : ${w.title}' },
    subtitle: w.startAt == null ? null : togetherDate(w.startAt!),
    onTap: () => _open(switch (w.kind) { 'POLL' => '/together/groups/${widget.groupId}?section=polls', 'MEET' => '/together/groups/${widget.groupId}/meets/${w.id}', 'CONSULT' => '/together/groups/${widget.groupId}/consults/${w.id}', _ => _outingPath(w.id) }),
  );

  /// Qui vient : les pseudos de celles et ceux qui l'ont accepté, puis le reste en nombre.
  static String _who(TogetherSummaryOuting s) {
    final names = [if (s.outing.myDecision == 'GOING') 'Vous', ...s.attendees];
    final more = s.others == 0 ? null : names.isEmpty ? plural(s.others, 'personne') : '${s.others} autre${s.others > 1 ? 's' : ''}';
    if (names.isEmpty && more == null) return 'Personne n’a encore dit venir.';
    return 'Participation : ${[...names, ?more].join(', ')}.';
  }

  static String _ride(TogetherRide r) => switch (r.kind) {
    'OFFER' => '${r.mine ? 'Vous proposez' : '${r.alias} propose'} un trajet, ${plural(r.seatsLeft, 'place')} libre${r.seatsLeft > 1 ? 's' : ''}',
    'NEED' => '${r.mine ? 'Vous cherchez' : '${r.alias} cherche'} un trajet',
    _ => '${r.mine ? 'Vous proposez' : '${r.alias} propose'} de voyager ensemble',
  };
  static String _task(TogetherTask t) => '${t.label} : ${t.done ? 'fait' : t.assignee == null ? (t.toReassign ? 'à réattribuer' : 'personne pour l’instant') : t.mine ? 'vous' : t.assignee}';

  Widget _outing(TogetherSummaryOuting s) {
    final o = s.outing;
    final cancelled = o.status == 'CANCELLED';
    Widget part(String title, List<String> lines) => Padding(padding: const EdgeInsets.only(top: Space.s), child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      for (final l in lines) Text(l),
    ])));
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DateBlock(o.startAt),
          const SizedBox(width: Space.m),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(o.title, style: Theme.of(context).textTheme.titleLarge),
            Text(togetherDate(o.startAt)),
            Text(o.location),
            if (cancelled) Text('Annulée', style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w700)) else Text(_who(s)),
          ])),
        ]),
        if (s.rides.isNotEmpty) part('Trajets', s.rides.map(_ride).toList()),
        if (s.tasks.isNotEmpty) part('Tâches', s.tasks.map(_task).toList()),
        if (!cancelled) ...[
          const SizedBox(height: Space.s),
          OutlinedButton(onPressed: () => _open(_outingPath(o.id)), child: actionLabel('Voir la sortie', o.title)),
        ],
      ])),
    );
  }

  Widget _poll(TogetherPollResult p) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: GlassCard(child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(p.title, style: Theme.of(context).textTheme.titleMedium),
      if (p.winners.isEmpty) const Text('Aucun vote.')
      else Text('${p.winners.length > 1 ? 'Égalité' : 'Résultat'} : ${p.winners.map(pollOptionLabel).join(', ')} (${plural(p.winners.first.votes, 'voix', 'voix')})'),
      Text(plural(p.voters, 'participant'), style: TextStyle(color: context.palette.muted)),
    ]))),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Récapitulatif'), actions: [
      IconButton(tooltip: 'Actualiser', onPressed: _live.reload, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: LiveView<TogetherSummary>(live: _live, loadingLabel: 'Chargement du récapitulatif', builder: (context, d) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Text('Groupe ${d.groupName}', style: TextStyle(color: context.palette.muted)),
      const SectionHeader('En attente de votre réponse'),
      if (d.waiting.isEmpty) const Text('Rien. Vous avez répondu à tout.'),
      for (final w in d.waiting) _waiting(w),
      const SectionHeader('Sorties confirmées'),
      Text('Au moins deux personnes participent.', style: TextStyle(color: context.palette.muted)),
      if (d.confirmed.isEmpty) const Text('Aucune pour le moment.'),
      for (final s in d.confirmed) _outing(s),
      if (d.upcoming.isNotEmpty) ...[const SectionHeader('À venir, pas encore confirmées'), for (final s in d.upcoming) _outing(s)],
      if (d.closedPolls.isNotEmpty) ...[const SectionHeader('Sondages terminés'), for (final p in d.closedPolls) _poll(p)],
      if (d.cancelled.isNotEmpty) ...[const SectionHeader('Sorties annulées'), for (final s in d.cancelled) _outing(s)],
      const SizedBox(height: Space.s),
      Text('Un pseudo n’apparaît que si la personne l’a accepté pour ce groupe. Sinon, elle compte seulement dans le total.', style: TextStyle(color: context.palette.muted)),
    ])),
  );
}
