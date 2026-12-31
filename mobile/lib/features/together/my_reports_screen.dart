import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'widgets.dart';

/// Où en sont mes signalements : reçu, en cours, traité. Rien de plus n'est transmis par le serveur.
class MyReportsScreen extends ConsumerStatefulWidget {
  const MyReportsScreen({super.key});
  @override
  ConsumerState<MyReportsScreen> createState() => _MyReportsState();
}

class _MyReportsState extends ConsumerState<MyReportsScreen> with BusyAction {
  late final _live = Live<({List<MyReport> members, List<MyReport> places})>(() async {
    final repo = ref.read(repositoryProvider);
    return (members: await repo.myReports(places: false), places: await repo.myReports(places: true));
  });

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

  Widget _card(MyReport r) {
    final p = context.palette;
    final (icon, state) = switch (r.state) {
      'DONE' => (Icons.check_circle_rounded, 'Traité'),
      'IN_PROGRESS' => (Icons.hourglass_top_rounded, 'En cours'),
      _ => (Icons.inbox_rounded, 'Reçu'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [MergeSemantics(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: p.primary),
        const SizedBox(width: Space.m),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(state, style: Theme.of(context).textTheme.titleMedium),
          if (r.place != null) Text(r.place!),
          Text((r.place == null ? reportReasonLabels[r.subject] : reportTypeLabels[r.subject]) ?? r.subject),
          Text('Envoyé le ${togetherDate(r.createdAt)}', style: TextStyle(color: p.muted)),
          if (r.closedAt != null) Text('Traité le ${togetherDate(r.closedAt!)}', style: TextStyle(color: p.muted)),
          if (_outcomes[r.outcome] != null) Text(_outcomes[r.outcome]!),
        ])),
      ])),
      // Lieux seulement : la personne garde la main sur ce qu'elle a publié.
      if (r.outcome != null) Wrap(spacing: Space.s, children: [
        if (r.canResolve) TextButton.icon(key: Key('resolve-${r.id}'), onPressed: busy ? null : () => _act(r, 'resolve'), icon: const Icon(Icons.check_rounded), label: Text('C’est réglé', semanticsLabel: 'C’est réglé : ${_name(r)}')),
        if (r.canAppeal) TextButton.icon(key: Key('appeal-${r.id}'), onPressed: busy ? null : () => _act(r, 'appeal'), icon: const Icon(Icons.rate_review_rounded), label: Text('Demander une autre lecture', semanticsLabel: 'Demander une autre lecture : ${_name(r)}')),
        TextButton.icon(key: Key('withdraw-${r.id}'), onPressed: busy ? null : () => _act(r, 'withdraw'), icon: const Icon(Icons.delete_outline_rounded), label: Text('Retirer', semanticsLabel: 'Retirer : ${_name(r)}')),
      ]),
      ])),
    );
  }

  static const _outcomes = {
    'VISIBLE': 'Visible sur la fiche du lieu.', 'EXPIRED': 'Expiré : il ne compte plus. Signalez de nouveau si le problème est toujours là.',
    'NOT_KEPT': 'Non retenu par la modération.', 'IN_REVIEW': 'Une autre personne le relit. Il n’est pas visible pendant ce temps.',
  };
  String _name(MyReport r) => '${reportTypeLabels[r.subject] ?? r.subject}, ${r.place ?? ''}, envoyé le ${togetherDate(r.createdAt)}';

  Future<void> _act(MyReport r, String action) async {
    if (action == 'withdraw' && (!await confirmAction(context, title: 'Retirer ce signalement ?', body: 'Il disparaît complètement, texte compris.', action: 'Retirer') || !mounted)) return;
    await run((repo) => action == 'withdraw' ? repo.withdrawReport(r.id) : repo.followReport(r.id, action),
        success: switch (action) { 'withdraw' => 'Signalement retiré', 'resolve' => 'Merci, le lieu est à jour', _ => 'Une autre personne va le relire' });
    if (mounted) await _live.reload(quiet: true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Mes signalements'), actions: [
      IconButton(tooltip: 'Actualiser', onPressed: _live.reload, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: LiveView(live: _live, loadingLabel: 'Chargement de vos signalements', builder: (context, d) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      const GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Chaque signalement est lu par une personne de la modération.'),
        SizedBox(height: Space.s),
        Text('Pour protéger tout le monde, vous ne verrez ici ni la décision prise, ni aucune information sur l’autre personne. Elle ne saura pas qui l’a signalée.'),
        SizedBox(height: Space.s),
        Text('En danger maintenant ? Appelez le 112, ou le 114 par SMS. La modération ne remplace pas les secours.'),
      ])),
      const SectionHeader('Membres de Together'),
      if (d.members.isEmpty) const Text('Aucun signalement de membre.'),
      for (final r in d.members) _card(r),
      const SectionHeader('Lieux'),
      if (d.places.isEmpty) const Text('Aucun signalement de lieu.'),
      for (final r in d.places) _card(r),
      const SizedBox(height: Space.s),
      Text('« En cours » veut dire qu’une personne s’en occupe en ce moment. Le signalement peut revenir à « Reçu » si elle s’arrête avant de décider.', style: TextStyle(color: context.palette.muted)),
    ])),
  );
}
