import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'activity.dart';
import 'widgets.dart';

/// Accès direct à Together depuis l'accueil, avec ce qui attend la personne.
class TogetherHomeCard extends ConsumerWidget {
  const TogetherHomeCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(togetherActivityProvider)?.items ?? const [];
    return ActionTile(
      icon: Icons.diversity_1_rounded, title: 'Sortir à plusieurs',
      subtitle: items.isEmpty ? 'Vos amis, vos groupes et vos sorties' : activityLabel(items.first),
      count: items.fold(0, (n, i) => n + i.count), messages: false,
      onTap: () => context.push('/together'),
    );
  }
}
