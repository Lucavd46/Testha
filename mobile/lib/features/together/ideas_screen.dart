import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'outing_form.dart';
import 'poll_screens.dart' show PollDraft;
import 'widgets.dart';

/// Idées de sorties d'après les centres d'intérêt visibles. Un appui remplit le formulaire, rien n'est envoyé.
class TogetherIdeasScreen extends ConsumerStatefulWidget {
  final String groupId;
  const TogetherIdeasScreen({super.key, required this.groupId});
  @override
  ConsumerState<TogetherIdeasScreen> createState() => _TogetherIdeasState();
}

class _TogetherIdeasState extends ConsumerState<TogetherIdeasScreen> {
  late final _live = Live<TogetherIdeas>(() => ref.read(repositoryProvider).togetherIdeas(widget.groupId));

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

  static String _cut(String s, int max) => s.characters.length <= max ? s : s.characters.take(max).toString();

  void _outing(TogetherIdea i) => context.push('/together/groups/${widget.groupId}/outing', extra: OutingDraft(
    title: _cut(i.title, 80), location: _cut(i.location, 120), startAt: i.startAt, dateOnly: i.allDay, place: i.place));

  void _poll(TogetherIdea i) => context.push('/together/groups/${widget.groupId}/poll', extra: PollDraft(
    kind: i.kind == 'PLACE' ? 'PLACE' : 'ACTIVITY', label: _cut(i.title, 80), place: i.kind == 'PLACE' ? i.place : null));

  Widget _card(TogetherIdea i, bool canPropose) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text(i.title, style: Theme.of(context).textTheme.titleLarge)),
      if (i.startAt != null) Text(i.allDay ? '${dayLabel(i.startAt!)}, heure à vérifier' : togetherDate(i.startAt!)),
      if (i.location.isNotEmpty && i.location != i.title) Text(i.location),
      const SizedBox(height: Space.xs),
      Wrap(spacing: Space.s, runSpacing: Space.xs, children: [PlaceBrief(i.place), if (i.isDemo && !(i.place?.isDemo ?? false)) const DemoBadge()]),
      const SizedBox(height: Space.s),
      Text('Pourquoi cette idée ? ${i.why}', style: TextStyle(color: context.palette.muted)),
      const SizedBox(height: Space.s),
      if (canPropose) FilledButton(onPressed: () => _outing(i), child: actionLabel('Préparer cette sortie', i.title)),
      if (canPropose) const SizedBox(height: Space.s),
      OutlinedButton(onPressed: () => _poll(i), child: actionLabel('Mettre dans un sondage', i.title)),
    ])),
  );

  Widget _missing(TogetherIdeas d) => switch (d.missing) {
    'INTERESTS' => EmptyState(icon: Icons.interests_rounded, title: 'Il manque un centre d’intérêt', body: 'Indiquez ce que vous aimez dans votre profil Together. Voyage et jeux ne donnent pas encore d’idées.',
        action: FilledButton(onPressed: () async { await context.push('/together/edit'); if (mounted) await _live.reload(); }, child: const Text('Modifier mon profil'))),
    'CITY' => const EmptyState(icon: Icons.location_city_rounded, title: 'Il manque une ville', body: 'Indiquez votre ville dans votre profil UNLIMITED. Le groupe ne la verra pas.'),
    _ => EmptyState(icon: Icons.search_off_rounded, title: 'Aucune idée pour le moment', body: 'Nous n’avons rien trouvé à ${d.city} pour vos centres d’intérêt.'),
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Idées de sorties'), actions: [
      IconButton(tooltip: 'Actualiser', onPressed: _live.reload, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: LiveView<TogetherIdeas>(live: _live, loadingLabel: 'Recherche d’idées', builder: (context, d) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      const Text('Ces idées viennent des centres d’intérêt que vous pouvez déjà voir, et des lieux connus d’UNLIMITED. Vos besoins et votre planning ne sont pas utilisés.'),
      const SizedBox(height: Space.s),
      const Text('Un appui remplit le formulaire. Rien n’est envoyé sans vous.', style: TextStyle(fontWeight: FontWeight.w700)),
      if (d.city != null) Text(d.cityFrom == 'GROUP' ? 'Ville des sorties du groupe : ${d.city}' : 'Votre ville : ${d.city}. Le groupe ne la voit pas.', style: TextStyle(color: context.palette.muted)),
      const SizedBox(height: Space.m),
      if (d.items.isEmpty) _missing(d),
      for (final i in d.items) _card(i, d.canPropose),
    ])),
  );
}
