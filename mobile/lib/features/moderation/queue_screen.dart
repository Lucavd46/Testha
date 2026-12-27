import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart' show reportTypeLabels;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../explore/report_screen.dart' show observedLabel, reportZoneLabels;
import '../profile/account_screens.dart';
import '../together/widgets.dart';
import 'together_decision_screen.dart';
import 'widgets.dart';

const _titles = {'together': 'Signalements', 'appeals': 'Réexamens', 'contributions': 'Contributions', 'reports': 'Signalements de lieux', 'obstacles': 'Obstacles', 'texts': 'Textes à relire'};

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
      'contributions' => ('${it['key']} → ${it['value']}', [?where, if (it['contradicts'] == true) 'Contredit une information existante.', ?claimText(it)]),
      'reports' => (reportTypeLabels[it['type']] ?? '${it['type']}', [
        ?where,
        if (reportZoneLabels[it['zone']] != null) 'Endroit : ${reportZoneLabels[it['zone']]}',
        if (it['observedOn'] != null) 'Vu ${observedLabel((it['observedOn'] as String).substring(0, 10))}',
        if (it['description'] != null) '${it['description']}',
        if ((it['denials'] as int? ?? 0) > 0) '${plural(it['denials'] as int, 'personne')} ${it['denials'] == 1 ? 'n’a' : 'n’ont'} pas vu ce problème.',
        if (it['status'] == 'APPEALED') 'Refus contesté par la personne qui a signalé.',
        ?claimText(it),
      ]),
      'texts' => (it['kind'] == 'REVIEW' ? 'Commentaire d’un avis' : 'Précisions d’un signalement', [
        ?where,
        if (it['rating'] != null) 'Note donnée : ${it['rating']} sur 5',
        if (it['type'] != null) 'Type : ${reportTypeLabels[it['type']] ?? it['type']}',
        '« ${it['text']} »',
        ?claimText(it),
      ]),
      'together' => ('Profil signalé : ${it['reportedAlias']}', [
        'Motif : ${reasonOf(it)}',
        'Pseudo actuel : ${it['currentAlias'] ?? 'Profil retiré'}',
        previousMeasures(it),
        if (it['evidence'] is String) 'Un message est joint.',
        ?claimText(it),
      ]),
      'appeals' => ('Réexamen : ${kindOf(it)}', ['Motif : ${reasonOf(it)}', if (it['reportedAlias'] != null) 'Pseudo : ${it['reportedAlias']}', '${it['message']}', ?claimText(it)]),
      _ => (obstacleKindLabels[it['kind']] ?? '${it['kind']}', [
        if (it['stopId'] != null) 'Arrêt ${it['stopId']}',
        '${(it['lat'] as num).toStringAsFixed(5)}, ${(it['lon'] as num).toStringAsFixed(5)}',
        if (it['description'] != null) '${it['description']}',
        ?claimText(it),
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

  Future<void> _reviewRefusal(Map<String, dynamic> it, bool restore) async {
    if (!await confirmTogether(context, restore ? 'Remettre en ligne ?' : 'Maintenir le refus ?', restore ? 'Le signalement compte de nouveau sur la fiche du lieu.' : 'La personne ne pourra plus contester.') || !mounted) return;
    await run((r) => r.reviewRefusal(it['id'] as String, restore: restore), success: 'Décision enregistrée');
    if (mounted) await _live.reload(quiet: true);
  }

  /// Publier un texte relu, ou le refuser avec un motif lu par son auteur.
  Future<void> _decideText(Map<String, dynamic> it, bool publish) async {
    final refusal = publish ? null : await showDialog<String>(context: context, builder: (_) => const _RefusalDialog());
    if (!mounted || (!publish && refusal == null)) return;
    if (publish && (!await confirmTogether(context, 'Publier ce texte ?', '« ${it['text']} »\n\nTout le monde pourra le lire sur la fiche du lieu.') || !mounted)) return;
    await run((r) => r.decideText(it['id'] as String, it['version'] as String, refusal: refusal), success: publish ? 'Texte publié' : 'Texte refusé');
    if (mounted) await _live.reload(quiet: true);
  }

  Future<void> _claim(Map<String, dynamic> it, bool take) async {
    final id = it['id'] as String;
    await run((r) => take ? r.claimModeration(widget.kind, id) : r.releaseModeration(widget.kind, id), success: take ? 'Vous vous en occupez pendant 30 minutes' : 'Dossier libéré');
    if (mounted) await _live.reload(quiet: true);
  }

  List<Widget> _claimAction(Map<String, dynamic> it, String subject) => [
    it['claim'] is Map
        ? TextButton.icon(onPressed: busy ? null : () => _claim(it, false), icon: const Icon(Icons.lock_open_rounded), label: actionLabel('Libérer', subject))
        : OutlinedButton.icon(onPressed: busy ? null : () => _claim(it, true), icon: const Icon(Icons.pan_tool_alt_rounded), label: actionLabel('Prendre en charge', subject)),
  ];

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
    // Une autre personne traite ce dossier : il se libère tout seul au bout de 30 minutes.
    _ when it['claim'] is Map && (it['claim'] as Map)['mine'] != true => const [],
    'appeals' => [
        if (it['canDecide'] == true) ...[
          FilledButton.icon(onPressed: () => _openAppeal(it), icon: const Icon(Icons.rate_review_rounded), label: actionLabel('Réexaminer', subject)),
          ..._claimAction(it, subject),
        ] else
          const Text('Vous avez pris cette mesure : une autre personne de la modération doit la réexaminer.'),
      ],
    'texts' => [
        FilledButton.icon(onPressed: busy ? null : () => _decideText(it, true), icon: const Icon(Icons.check_rounded), label: actionLabel('Publier', subject)),
        OutlinedButton.icon(onPressed: busy ? null : () => _decideText(it, false), icon: const Icon(Icons.close_rounded), label: actionLabel('Refuser', subject)),
        ..._claimAction(it, subject),
      ],
    // Un refus contesté est relu par une autre personne que celle qui l'a décidé.
    'reports' when it['status'] == 'APPEALED' => it['sameModerator'] == true
        ? const [Text('Vous avez refusé ce signalement : une autre personne de la modération doit le relire.')]
        : [
            FilledButton.icon(onPressed: busy ? null : () => _reviewRefusal(it, true), icon: const Icon(Icons.undo_rounded), label: actionLabel('Remettre en ligne', subject)),
            OutlinedButton.icon(onPressed: busy ? null : () => _reviewRefusal(it, false), icon: const Icon(Icons.close_rounded), label: actionLabel('Maintenir le refus', subject)),
            ..._claimAction(it, subject),
          ],
    _ => [
        FilledButton.icon(onPressed: busy ? null : () => _decide(it, true), icon: const Icon(Icons.check_rounded), label: actionLabel(widget.kind == 'reports' ? 'Traité' : 'Approuver', subject)),
        OutlinedButton.icon(onPressed: busy ? null : () => _decide(it, false), icon: const Icon(Icons.close_rounded), label: actionLabel('Refuser', subject)),
        ..._claimAction(it, subject),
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

/// Motif d'un refus : obligatoire, car l'auteur du texte le lira.
class _RefusalDialog extends StatefulWidget {
  const _RefusalDialog();
  @override
  State<_RefusalDialog> createState() => _RefusalDialogState();
}

class _RefusalDialogState extends State<_RefusalDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Refuser ce texte ?'),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Les autres ne le verront pas. La note ou le type de signalement reste visible.'),
      const SizedBox(height: Space.m),
      TextField(controller: _reason, minLines: 2, maxLines: 5, maxLength: 500, onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(labelText: 'Motif, lu par l’auteur', helperText: 'Par exemple : ce texte nomme une personne. 10 caractères au moins.', helperMaxLines: 4)),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
      FilledButton(onPressed: _reason.text.trim().length < 10 ? null : () => Navigator.pop(context, _reason.text.trim()), child: const Text('Confirmer')),
    ],
  );
}
