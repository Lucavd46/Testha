import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../together/widgets.dart';
import 'together_decision_screen.dart';
import 'widgets.dart';

/// Dossier d'un signalement : les faits, qui s'en occupe, ce qui a déjà été décidé, puis la décision.
class ModerationReportScreen extends ConsumerStatefulWidget {
  final String id;
  const ModerationReportScreen({super.key, required this.id});
  @override
  ConsumerState<ModerationReportScreen> createState() => _ModerationReportScreenState();
}

class _ModerationReportScreenState extends ConsumerState<ModerationReportScreen> with BusyAction {
  late final _live = Live<Map<String, dynamic>>(() => ref.read(repositoryProvider).moderationReport(widget.id));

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

  Future<void> _claim(bool take) async {
    await run((r) => take ? r.claimReport(widget.id) : r.releaseReport(widget.id), success: take ? 'Vous vous occupez de ce signalement' : 'Signalement libéré');
    if (mounted) await _live.reload(quiet: true);
  }

  /// Décider prend en charge : deux personnes ne rédigent pas la même décision en même temps.
  Future<void> _decide() async {
    final claimed = await run((r) => r.claimReport(widget.id));
    if (!mounted) return;
    if (claimed) {
      final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TogetherDecisionScreen(report: _live.data!)));
      if (!mounted) return;
      if (done == true) return context.canPop() ? context.pop(true) : context.go('/moderation/together');
    }
    await _live.reload(quiet: true);
  }

  Widget _claimCard(Map<String, dynamic> r) {
    final claim = r['claim'] as Map?;
    final mine = claim?['mine'] == true;
    final until = claim == null ? null : hm(DateTime.parse(claim['until'] as String).toLocal());
    return GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(claimText(r) ?? 'Personne ne s’en occupe pour le moment.', style: const TextStyle(fontWeight: FontWeight.w700)),
      if (until != null) Text('Le signalement se libère tout seul à $until.')
      else const Text('Le prendre en charge évite un double traitement pendant 30 minutes.'),
      if (claim == null) ...[
        const SizedBox(height: Space.s),
        OutlinedButton.icon(onPressed: busy ? null : () => _claim(true), icon: const Icon(Icons.back_hand_rounded), label: const Text('Prendre en charge')),
      ] else if (mine) ...[
        const SizedBox(height: Space.s),
        OutlinedButton.icon(onPressed: busy ? null : () => _claim(false), icon: const Icon(Icons.lock_open_rounded), label: const Text('Libérer')),
      ],
    ]));
  }

  Widget _measure(Map m) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text(kindOf(m), style: Theme.of(context).textTheme.titleMedium)),
      Text('Motif : ${reasonOf(m)}'),
      Text('Décision du ${moderationDate(m['createdAt'])}, prise par ${authorOf(m['author'])}.'),
      Text(stateOf(m)),
      if (m['explanation'] is String) Text('Explication : ${m['explanation']}'),
      ...switch (m['appeal']) {
        'OPEN' => const [Text('Un réexamen est en attente.')],
        'UPHELD' => const [Text('Réexaminée, puis maintenue.')],
        'OVERTURNED' => const [Text('Réexaminée, puis annulée.')],
        _ => const <Widget>[],
      },
    ])),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _live, builder: (context, _) {
    final data = _live.data;
    final open = data?['status'] == 'OPEN';
    final elsewhere = data?['claim'] is Map && (data!['claim'] as Map)['mine'] != true;
    return Scaffold(
      appBar: AppBar(title: const Text('Dossier'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: busy ? null : _live.reload, icon: const Icon(Icons.refresh_rounded)),
      ]),
      body: LiveView<Map<String, dynamic>>(live: _live, loadingLabel: 'Chargement du dossier', builder: (context, r) {
        final measures = (r['measures'] as List?)?.cast<Map>() ?? const [];
        final more = (r['otherOpenReports'] as num?)?.toInt() ?? 0;
        return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          if (isUrgent(r)) const MinorPriority(),
          Semantics(header: true, child: Text('Profil signalé : ${r['reportedAlias']}', style: Theme.of(context).textTheme.titleLarge)),
          const SizedBox(height: Space.s),
          Fact('Motif', reasonOf(r)),
          Fact('Pseudo actuel', r['currentAlias'] ?? 'Profil retiré'),
          Fact('Reçu le', moderationDate(r['createdAt'])),
          Fact('Message transmis volontairement au signalement', r['evidence']),
          if (more > 0) Text(more == 1 ? 'Un autre signalement ouvert vise la même personne.' : '$more autres signalements ouverts visent la même personne.'),
          const SizedBox(height: Space.s),
          if (open) _claimCard(r)
          else const GlassCard(child: Text('Ce signalement a déjà été traité.', style: TextStyle(fontWeight: FontWeight.w700))),
          const SectionHeader('Mesures déjà prises'),
          if (measures.isEmpty) const Text('Aucune mesure depuis un an.'),
          for (final m in measures) _measure(m),
        ]);
      }),
      bottomNavigationBar: open ? BottomAction(icon: Icons.gavel_rounded, label: 'Décider', onPressed: busy || elsewhere ? null : _decide) : null,
    );
  });
}
