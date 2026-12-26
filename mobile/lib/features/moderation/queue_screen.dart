import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/account_screens.dart';
import '../together/widgets.dart';
import 'together_decision_screen.dart';
import 'widgets.dart';

const _titles = {'together': 'Signalements', 'appeals': 'Réexamens', 'contributions': 'Contributions', 'reports': 'Signalements de lieux', 'obstacles': 'Obstacles'};

/// Une file de modération, du plus ancien au plus récent (signalements concernant un mineur en premier).
class ModerationQueueScreen extends ConsumerStatefulWidget {
  final String kind;
  const ModerationQueueScreen({super.key, required this.kind});
  @override
  ConsumerState<ModerationQueueScreen> createState() => _ModerationQueueScreenState();
}

class _ModerationQueueScreenState extends ConsumerState<ModerationQueueScreen> with BusyAction {
  late final _live = Live<List<Map<String, dynamic>>>(() => ref.read(repositoryProvider).moderationQueue(widget.kind));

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

  /// Titre, puis une idée par ligne.
  (String, List<String>) _describe(Map<String, dynamic> it) {
    final place = it['place'] as Map?;
    final where = place == null ? null : '${place['name']}${place['city'] != null ? ' (${place['city']})' : ''}';
    return switch (widget.kind) {
      'contributions' => ('${it['key']} → ${it['value']}', [?where, if (it['contradicts'] == true) 'Contredit une information existante.']),
      'reports' => ('${it['type']}', [?where, if (it['description'] != null) '${it['description']}']),
      'together' => ('Profil signalé : ${it['reportedAlias']}', [
        'Motif : ${reasonOf(it)}',
        'Pseudo actuel : ${it['currentAlias'] ?? 'Profil retiré'}',
        previousMeasures(it),
        if (it['evidence'] is String) 'Un message est joint.',
        ?claimText(it),
      ]),
      'appeals' => ('Réexamen : ${kindOf(it)}', ['Motif : ${reasonOf(it)}', if (it['reportedAlias'] != null) 'Pseudo : ${it['reportedAlias']}', '${it['message']}']),
      _ => (obstacleKindLabels[it['kind']] ?? '${it['kind']}', [
        if (it['stopId'] != null) 'Arrêt ${it['stopId']}',
        '${(it['lat'] as num).toStringAsFixed(5)}, ${(it['lon'] as num).toStringAsFixed(5)}',
        if (it['description'] != null) '${it['description']}',
      ]),
    };
  }

  Future<void> _decide(Map<String, dynamic> it, bool approve) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(approve ? (widget.kind == 'reports' ? 'Marquer comme traité ?' : 'Approuver ?') : 'Refuser ?'),
        content: TextField(controller: note, maxLength: 500, decoration: const InputDecoration(labelText: 'Note de modération (facultative)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await run((r) => r.moderate(widget.kind, it['id'] as String, approve, note: note.text.trim()), success: 'Décision enregistrée');
    if (mounted) await _live.reload(quiet: true);
  }

  Future<void> _openReport(Map<String, dynamic> it) async {
    final done = await context.push<bool>('/moderation/together/${it['id']}');
    if (!mounted) return;
    if (done == true) showMessage(context, 'Décision enregistrée');
    // Même sans décision, la prise en charge a pu changer.
    await _live.reload(quiet: true);
  }

  Future<void> _openAppeal(Map<String, dynamic> it) async {
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => AppealDecisionScreen(appeal: it)));
    if (done != true || !mounted) return;
    showMessage(context, 'Décision enregistrée');
    await _live.reload(quiet: true);
  }

  /// [subject] contient le rang : deux signalements identiques gardent des boutons distincts à l'oreille et à la voix.
  List<Widget> _actions(Map<String, dynamic> it, String subject) => switch (widget.kind) {
    'together' => [
        FilledButton.icon(onPressed: () => _openReport(it), icon: const Icon(Icons.folder_open_rounded), label: actionLabel('Ouvrir le dossier', subject)),
      ],
    'appeals' => [
        if (it['canDecide'] == true)
          FilledButton.icon(onPressed: () => _openAppeal(it), icon: const Icon(Icons.rate_review_rounded), label: actionLabel('Réexaminer', subject))
        else
          const Text('Vous avez pris cette mesure : une autre personne de la modération doit la réexaminer.'),
      ],
    _ => [
        FilledButton.icon(onPressed: busy ? null : () => _decide(it, true), icon: const Icon(Icons.check_rounded), label: actionLabel(widget.kind == 'reports' ? 'Traité' : 'Approuver', subject)),
        OutlinedButton.icon(onPressed: busy ? null : () => _decide(it, false), icon: const Icon(Icons.close_rounded), label: actionLabel('Refuser', subject)),
      ],
  };

  @override
  Widget build(BuildContext context) {
    final title = _titles[widget.kind];
    if (title == null) return Scaffold(appBar: AppBar(title: const Text('Modération')), body: const SingleChildScrollView(child: EmptyState(icon: Icons.help_outline_rounded, title: 'Cette file n’existe pas')));
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _live.reload, icon: const Icon(Icons.refresh_rounded)),
      ]),
      body: LiveView<List<Map<String, dynamic>>>(live: _live, loadingLabel: 'Chargement de la file', builder: (context, items) => RefreshIndicator(
        onRefresh: () => _live.reload(quiet: true),
        child: items.isEmpty
          ? ListView(children: const [EmptyState(icon: Icons.inbox_rounded, title: 'Rien à traiter', body: 'La file de modération est vide.')])
          : ListView.separated(
              padding: const EdgeInsets.all(Space.m),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: Space.s),
              itemBuilder: (_, i) {
                final it = items[i];
                final (title, lines) = _describe(it);
                final who = it['reportedAlias'] == null ? title : '${it['reportedAlias']}, ${reasonOf(it)}';
                return GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (isUrgent(it)) const MinorPriority(),
                  Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                  for (final line in lines) Text(line),
                  Text('Reçu le ${moderationDate(it['createdAt'])}', style: TextStyle(color: context.palette.muted)),
                  const SizedBox(height: Space.s),
                  Wrap(spacing: Space.s, runSpacing: Space.s, children: _actions(it, '$who, numéro ${i + 1}')),
                ]));
              },
            ),
      )),
    );
  }
}
