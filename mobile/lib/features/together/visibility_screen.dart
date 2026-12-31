import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'safety_actions.dart';
import 'sharing_screen.dart' show shareLabels;
import 'widgets.dart';

/// « Qui voit quoi » : ce que voient l'annuaire, mes contacts et mes groupes, avec les réglages au même endroit.
class TogetherVisibilityScreen extends ConsumerStatefulWidget {
  const TogetherVisibilityScreen({super.key});
  @override
  ConsumerState<TogetherVisibilityScreen> createState() => _TogetherVisibilityState();
}

class _TogetherVisibilityState extends ConsumerState<TogetherVisibilityScreen> with BusyAction {
  late final _live = Live<TogetherVisibility>(() => ref.read(repositoryProvider).togetherVisibility());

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

  Future<void> _act(Future<void> Function(Repository) action, String success) async {
    if (await run(action, success: success) && mounted) refreshTogether(ref);
    if (mounted) await _live.reload(quiet: true);
  }

  Future<void> _open(String path) async {
    await context.push(path);
    if (mounted) await _live.reload(quiet: true);
  }

  Future<void> _directory(TogetherVisibility v, bool show) async {
    if (show && !await confirmTogether(context, 'Apparaître dans l’annuaire ?', 'Tous les membres adultes de Together pourront voir votre pseudo et vos centres d’intérêt, et vous inviter.')) return;
    if (mounted) await _act((r) => r.saveTogether(v.preview.alias, v.preview.interests, show), show ? 'Vous apparaissez dans l’annuaire' : 'Vous n’apparaissez plus dans l’annuaire');
  }

  Widget _group(TogetherGroupVisibility g) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text(g.name, style: Theme.of(context).textTheme.titleMedium)),
      Text('${plural(g.memberCount, 'membre')}, vous compris. Ils voient votre pseudo, vos messages et vos propositions.'),
      if (g.shared.isEmpty) const Text('Aucune autre information partagée.'),
      for (final s in g.shared) Text('${shareLabels[s.key]?.label ?? s.key} : ${s.content}'),
      SettingSwitch(
        title: 'Montrer mon pseudo quand je participe', subtitle: 'Groupe ${g.name}. Désactivé : seul le total est affiché.', value: g.showRsvp,
        onChanged: busy ? null : (v) => _act((r) => r.setTogetherGroupShowRsvp(g.id, v), v ? 'Ce groupe verra quand vous participez' : 'Seul le total est affiché'),
      ),
      OutlinedButton(onPressed: busy ? null : () => _open('/together/groups/${g.id}/sharing'), child: actionLabel('Modifier ce que je partage', g.name)),
    ])),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Qui voit quoi'), actions: [
      IconButton(tooltip: 'Actualiser', onPressed: busy ? null : _live.reload, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: LiveView<TogetherVisibility>(live: _live, loadingLabel: 'Chargement de votre visibilité', builder: (context, v) {
      final me = v.preview;
      final muted = TextStyle(color: context.palette.muted);
      final hidden = v.directoryChosen && !v.directoryListed;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          const SectionHeader('Mon profil vu par les autres'),
          GlassCard(child: MergeSemantics(child: Row(children: [
            AliasAvatar(me.alias),
            const SizedBox(width: Space.m),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(me.alias, style: Theme.of(context).textTheme.titleLarge),
              Text(me.interests.isEmpty ? 'Aucun centre d’intérêt indiqué' : me.interests.map((i) => togetherInterests[i] ?? i).join(' · '), style: muted),
            ])),
          ]))),
          const SizedBox(height: Space.s),
          OutlinedButton.icon(onPressed: busy ? null : () => _open('/together/edit'), icon: const Icon(Icons.edit_rounded), label: const Text('Modifier mon profil')),
          const SectionHeader('Dans l’annuaire'),
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(v.directoryListed ? 'Les membres adultes voient votre pseudo et vos centres d’intérêt.' : 'Personne ne vous y trouve. Il faut votre code pour vous inviter.'),
            if (hidden) const Text('Votre profil reste masqué pour le moment, même si vous l’avez choisi. L’annuaire est réservé aux adultes en règle.'),
            SettingSwitch(title: 'Apparaître dans l’annuaire', value: v.directoryChosen, onChanged: busy ? null : (on) => _directory(v, on)),
          ])),
          const SectionHeader('Mes contacts'),
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(v.contacts.isEmpty ? 'Vous n’avez pas encore de contact.' : '${v.contacts.join(', ')} : ${v.contacts.length > 1 ? 'ces personnes voient' : 'cette personne voit'} votre pseudo, vos centres d’intérêt et ce que vous lui écrivez.'),
            if (v.pending > 0) Text('${plural(v.pending, 'invitation')} en attente : ${v.pending > 1 ? 'ces personnes voient' : 'cette personne voit'} votre pseudo et vos centres d’intérêt.'),
          ])),
          const SectionHeader('Mes groupes'),
          if (v.groups.isEmpty) const GlassCard(child: Text('Vous n’êtes dans aucun groupe.')),
          for (final g in v.groups) _group(g),
          const SectionHeader('Personne ne voit'),
          const GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('• Vos besoins et votre Freedom Pass'),
            Text('• Votre planning, vos routines et vos démarches'),
            Text('• Votre nom, votre adresse e-mail et votre âge'),
            Text('• Votre position et votre ville'),
            Text('• Si vous avez lu un message'),
            Text('• Vos votes : seuls les totaux sont visibles'),
          ])),
          const SectionHeader('En dehors de Together'),
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Vos avis sur les lieux sont publics. Ils portent le nom de votre compte : ${v.reviewName}.'),
            Text(v.reviewCount == 0 ? 'Vous n’en avez publié aucun.' : 'Vous en avez publié ${v.reviewCount}.'),
            const Text('Les liens que vous créez vous-même pour votre planning ou votre Freedom Pass montrent ce que vous y avez choisi, à qui a le lien.'),
          ])),
        ])),
      ]);
    }),
  );
}
