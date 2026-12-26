import 'package:flutter/material.dart';
import '../theme.dart';
import '../tokens.dart';
import 'actions.dart';
import 'forms.dart';

/// Filtres regroupés : une seule rangée à l'écran, le reste dans une feuille.
class FilterButton extends StatelessWidget {
  final int active;
  final VoidCallback onPressed;
  const FilterButton({super.key, required this.active, required this.onPressed});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ActionChip(
      key: const Key('filters'),
      avatar: Icon(Icons.tune_rounded, size: 18, color: p.primary),
      label: Text(active == 0 ? 'Filtres' : 'Filtres ($active)', semanticsLabel: active == 0 ? 'Filtres' : 'Filtres, ${plural(active, 'actif')}'),
      side: active == 0 ? null : BorderSide(color: p.primary, width: 1.5),
      onPressed: onPressed,
    );
  }
}

/// Groupe de choix : une question, des puces entières qui passent à la ligne. Toucher la puce choisie l'annule.
class FilterGroup<T> extends StatelessWidget {
  final String title;
  final List<(T, String)> options;
  final T? selected;
  final ValueChanged<T?> onChanged;
  const FilterGroup({super.key, required this.title, required this.options, required this.selected, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
          for (final (v, label) in options)
            ChoiceChip(
              label: Text(label),
              selected: v == selected,
              labelStyle: TextStyle(color: v == selected ? p.onPrimary : p.onSurface),
              onSelected: (on) => onChanged(on ? v : null),
            ),
        ]),
      ]),
    );
  }
}

/// Feuille de filtres : chaque choix s'applique tout de suite, « Voir les résultats » referme.
/// [groups] est reconstruit après chaque choix ; appeler `refresh` pour redessiner la feuille.
Future<void> showFilterSheet(BuildContext context, {required List<Widget> Function(void Function(VoidCallback change) refresh) groups, required VoidCallback onClear, required bool Function() canClear}) => showAppSheet<void>(
      context,
      title: 'Filtres',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ...groups((change) => setSheet(change)),
          if (canClear()) TextButton.icon(onPressed: () => setSheet(onClear), icon: const Icon(Icons.filter_alt_off_rounded), label: const Text('Effacer les filtres')),
          const SizedBox(height: Space.s),
          PrimaryAction(label: 'Voir les résultats', onPressed: () => Navigator.of(ctx).pop()),
        ]),
      ),
    );
