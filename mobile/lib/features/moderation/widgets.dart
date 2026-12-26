import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../together/widgets.dart';

/// Textes et composants communs aux écrans de modération.

String moderationDate(Object? iso) => DateFormat('d MMM yyyy HH:mm', 'fr_FR').format(DateTime.parse(iso as String).toLocal());
String reasonOf(Map<dynamic, dynamic> it) => reportReasonLabels[it['reason']] ?? '${it['reason']}';
String kindOf(Map<dynamic, dynamic> it) => sanctionLabels[it['kind']] ?? '${it['kind']}';

/// « 4 jours », « 3 heures » : durée d'attente, arrondie vers le bas.
String waitingFor(Object? iso, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(DateTime.parse(iso as String));
  if (d.inDays > 0) return '${d.inDays} jour${d.inDays > 1 ? 's' : ''}';
  if (d.inHours > 0) return '${d.inHours} heure${d.inHours > 1 ? 's' : ''}';
  return 'moins d’une heure';
}

/// Auteur d'une décision, jamais nommé.
String authorOf(Object? author) => switch (author) {
  'ME' => 'vous',
  'OTHER' => 'une autre personne de la modération',
  _ => 'une personne dont le compte n’existe plus',
};

String stateOf(Map<dynamic, dynamic> it) => switch (it['state']) {
  'LIFTED' => 'Cette mesure est annulée ou levée.',
  'ENDED' => 'Cette mesure est terminée.',
  _ when it['kind'] == 'WARNING' => 'Un avertissement ne bloque rien.',
  _ => it['endsAt'] == null ? 'En cours, sans date de fin.' : 'En cours jusqu’au ${moderationDate(it['endsAt'])}.',
};

/// Qui s'occupe du signalement ; nul si personne.
String? claimText(Map<dynamic, dynamic> report) {
  final claim = report['claim'];
  if (claim is! Map) return null;
  return claim['mine'] == true ? 'Vous vous en occupez.' : 'Une autre personne s’en occupe.';
}

/// Priorité écrite et illustrée : jamais par la couleur seule.
class MinorPriority extends StatelessWidget {
  const MinorPriority({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(children: [
      Icon(Icons.priority_high_rounded, color: p.danger),
      const SizedBox(width: Space.xs),
      Expanded(child: Text('Priorité : concerne un mineur', style: TextStyle(color: p.danger, fontWeight: FontWeight.w700))),
    ]);
  }
}
bool isUrgent(Map<dynamic, dynamic> it) => it['minorInvolved'] == true || it['reason'] == 'MINOR_SAFETY';

/// Un intitulé et sa valeur, lus ensemble par TalkBack. Rien si la valeur manque.
class Fact extends StatelessWidget {
  final String title;
  final Object? value;
  const Fact(this.title, this.value, {super.key});
  @override
  Widget build(BuildContext context) => value == null ? const SizedBox.shrink() : Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: TextStyle(color: context.palette.muted)), Text('$value')])),
  );
}
