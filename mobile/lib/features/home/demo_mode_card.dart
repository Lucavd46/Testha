import '../../seuil.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/auth/auth_controller.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Rappel permanent du mode essai : tout est fictif, et la sortie est à portée de main.
class DemoModeCard extends ConsumerWidget {
  const DemoModeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    if (ref.watch(seuilProvider)) {
      return Container(
        decoration: BoxDecoration(color: p.surfaceHigh, borderRadius: BorderRadius.circular(16)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(children: [
          Expanded(child: Text('Essai · Données fictives et temporaires', style: Theme.of(context).textTheme.bodySmall)),
          TextButton(
            onPressed: () => ref.read(authProvider.notifier).logout(),
            child: const Text('Quitter', semanticsLabel: 'Quitter le mode essai'),
          ),
        ]),
      );
    }
    return GlassCard(
      tint: p.accent.withValues(alpha: 0.1),
      padding: const EdgeInsets.fromLTRB(Space.m, 12, Space.m, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        MergeSemantics(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ExcludeSemantics(child: Icon(Icons.science_rounded, color: p.accent)),
            const SizedBox(width: Space.s),
            const Expanded(child: Text('Mode essai : personnes, lieux et rendez-vous fictifs. Vos changements disparaissent à la fermeture.')),
          ]),
        ),
        Padding(padding: const EdgeInsets.only(left: 20), child: TextButton(onPressed: () => ref.read(authProvider.notifier).logout(), child: const Text('Quitter le mode essai'))),
      ]),
    );
  }
}
