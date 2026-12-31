import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../core/api/trips.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart';
import 'trip_dossier.dart';

final tripsProvider = FutureProvider.autoDispose<List<TripBrief>>((ref) => ref.watch(repositoryProvider).trips());
final tripProvider = FutureProvider.autoDispose.family<Trip, String>((ref, id) => ref.watch(repositoryProvider).trip(id));

(IconData, Color, String) issueLook(TripIssue i, Palette p) => switch (i.level) {
      'blocking' => (Icons.error_rounded, p.danger, 'Problème'),
      'warning' => (Icons.warning_amber_rounded, p.declared, 'Attention'),
      _ => (Icons.help_rounded, p.unknown, 'À compléter'),
    };

/// Un problème : icône, mot et texte, jamais la couleur seule.
class IssueLine extends StatelessWidget {
  final TripIssue issue;
  const IssueLine(this.issue, {super.key});
  @override
  Widget build(BuildContext context) {
    final (icon, color, word) = issueLook(issue, context.palette);
    return MergeSemantics(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(width: Space.s),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(word, style: TextStyle(color: color, fontWeight: FontWeight.w700)), Text(issue.text)])),
      ]),
    );
  }
}

/// Montre l'effet d'un changement, puis l'enregistre. Sans nouveau problème, un seul geste suffit.
/// Renvoie le voyage enregistré, ou null si la personne a renoncé ou si le serveur a refusé.
/// [busy] suit l'attente du serveur, pas la lecture de l'aperçu.
Future<Trip?> applyChange(BuildContext context, WidgetRef ref, Trip trip, Json change, ValueChanged<bool> busy) async {
  final repo = ref.read(repositoryProvider);
  void waiting(bool on) {
    if (context.mounted) busy(on);
  }

  waiting(true);
  try {
    final preview = await repo.changeTrip(trip.id, trip.version, change);
    final problems = preview.added.where((i) => !i.missing).toList();
    if (!context.mounted) return null;
    if (problems.isNotEmpty) {
      waiting(false);
      final go = await showAppSheet<bool>(context, title: problems.any((i) => i.blocking) ? 'Ce changement pose un problème' : 'À savoir avant d’enregistrer', builder: (_) => _Preview(preview, problems));
      if (go != true || !context.mounted) return null;
      waiting(true);
    }
    final done = await repo.changeTrip(trip.id, trip.version, change, apply: true, acknowledge: problems.isNotEmpty);
    if (!context.mounted) return done.trip;
    ref.invalidate(tripProvider(trip.id));
    ref.invalidate(tripsProvider);
    if (trip.inCalendar || done.trip.inCalendar) {
      ref.invalidate(agendaProvider);
      ref.invalidate(daySummaryProvider);
    }
    // La copie du téléphone suit, si la personne en garde une.
    refreshDossier(ref, trip.id);
    showDone(context, [
      'Enregistré.',
      if (done.solved.any((i) => !i.missing)) '${plural(done.solved.where((i) => !i.missing).length, 'problème réglé', 'problèmes réglés')}.',
      if (problems.isEmpty) ...done.notes,
    ].join(' '));
    return done.trip;
  } catch (e) {
    final err = ApiException.from(e);
    if (!context.mounted) return null;
    // Changé ailleurs : la page se remet à jour, la saisie reste à l'écran.
    if (err.code == 'trip_changed' || err.code == 'item_gone') ref.invalidate(tripProvider(trip.id));
    showMessage(context, err.message);
    return null;
  } finally {
    waiting(false);
  }
}

class _Preview extends StatelessWidget {
  final TripChange c;
  final List<TripIssue> problems;
  const _Preview(this.c, this.problems);
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final solved = c.solved.where((i) => !i.missing).toList();
    return Column(key: const Key('change-preview'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final i in problems) Padding(padding: const EdgeInsets.only(bottom: Space.m), child: IssueLine(i)),
      if (problems.any((i) => i.code == 'keys_late')) const Padding(padding: EdgeInsets.only(bottom: Space.m), child: Text('Après l’enregistrement, vous pourrez préparer une demande d’arrivée tardive.')),
      if (solved.isNotEmpty) ...[
        Text('Réglé par ce changement', style: TextStyle(color: p.verified, fontWeight: FontWeight.w700)),
        for (final i in solved) Text(i.text),
        const SizedBox(height: Space.m),
      ],
      for (final n in c.notes) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Text(n, style: const TextStyle(fontWeight: FontWeight.w600))),
      Text('${plural(c.recalculated, 'trajet recalculé', 'trajets recalculés')}, ${plural(c.kept, 'inchangé', 'inchangés')}. Rien n’est encore enregistré.', style: TextStyle(color: p.muted)),
      const SizedBox(height: Space.m),
      FilledButton(key: const Key('change-keep'), style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)), onPressed: () => Navigator.pop(context, false), child: const Text('Ne rien changer')),
      const SizedBox(height: Space.s),
      OutlinedButton(key: const Key('change-anyway'), style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)), onPressed: () => Navigator.pop(context, true), child: const Text('Enregistrer quand même')),
    ]);
  }
}

/// Choix d'un jour du voyage, en un appui.
Future<String?> pickDay(BuildContext context, String from, String to, {required String title, Set<String> except = const {}}) => showActionSheet<String>(context, title: title, actions: [
      for (var d = from; d.compareTo(to) <= 0; d = nextDay(d))
        if (!except.contains(d)) (Icons.event_rounded, dayTitle(d), null, d),
    ]);
