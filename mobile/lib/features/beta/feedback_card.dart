import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'feedback_labels.dart';

/// Un retour et son état : icône, mots et couleur, jamais la couleur seule.
class FeedbackCard extends StatelessWidget {
  const FeedbackCard(this.item, {super.key, required this.action});
  final BetaFeedback item;
  final Widget action;

  static String dateOf(BetaFeedback f) => DateFormat("d MMMM 'à' HH:mm", 'fr_FR').format(f.createdAt.toLocal());

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (icon, color) = switch (item.status) {
      'DONE' => (Icons.check_circle_rounded, p.verified),
      'IN_PROGRESS' => (Icons.build_circle_rounded, p.declared),
      _ => (Icons.mark_email_read_rounded, p.unknown),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(feedbackKindLabels[item.kind] ?? item.kind, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: Space.xs),
              Row(children: [
                Icon(icon, size: 20, color: color),
                const SizedBox(width: Space.xs),
                Expanded(child: Text(feedbackStatusLabels[item.status] ?? item.status, style: const TextStyle(fontWeight: FontWeight.w700))),
              ]),
              const SizedBox(height: Space.xs),
              Text(
                [
                  'Envoyé le ${dateOf(item)}',
                  if (item.screen != null) feedbackScreenLabels[item.screen] ?? item.screen!,
                  if (item.appVersion != null) 'UNLIMITED ${item.appVersion}',
                  if (item.androidVersion != null) 'Android ${item.androidVersion}',
                ].join(' · '),
                style: TextStyle(color: p.muted),
              ),
              const SizedBox(height: Space.s),
              Text(item.message),
            ]),
          ),
          const SizedBox(height: Space.s),
          action,
        ]),
      ),
    );
  }
}
