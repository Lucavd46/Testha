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

class _MyReportsState extends ConsumerState<MyReportsScreen> {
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
      child: GlassCard(child: MergeSemantics(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: p.primary),
        const SizedBox(width: Space.m),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(state, style: Theme.of(context).textTheme.titleMedium),
          if (r.place != null) Text(r.place!),
          Text((r.place == null ? reportReasonLabels[r.subject] : reportTypeLabels[r.subject]) ?? r.subject),
          Text('Envoyé le ${togetherDate(r.createdAt)}', style: TextStyle(color: p.muted)),
          if (r.closedAt != null) Text('Traité le ${togetherDate(r.closedAt!)}', style: TextStyle(color: p.muted)),
        ])),
      ]))),
    );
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
