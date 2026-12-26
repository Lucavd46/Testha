import 'package:flutter/material.dart';
import '../theme.dart';
import '../tokens.dart';

/// Accord en nombre : jamais de « élément(s) », pénible à lire et mal prononcé par un lecteur d'écran.
/// En français, zéro est au singulier.
String plural(num n, String one, [String? many]) => '$n ${n < 2 ? one : many ?? '${one}s'}';

/// Confirmation avant une action qui efface ou qui coûte un effort à refaire. Le bouton dit ce qui va se passer.
Future<bool> confirmAction(BuildContext context, {required String title, required String body, required String action, String cancel = 'Annuler', bool danger = true}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(cancel)),
          FilledButton(
            style: danger ? FilledButton.styleFrom(backgroundColor: ctx.palette.danger, foregroundColor: Theme.of(ctx).colorScheme.onError) : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Protège une saisie longue : retour ou appui à côté de la feuille demandent d'abord si on abandonne.
/// [value] décrit la saisie ; tant qu'elle est identique à l'état chargé, on quitte sans question.
class UnsavedGuard extends StatefulWidget {
  final String Function() value;
  final Widget child;
  const UnsavedGuard({super.key, required this.value, required this.child});
  @override
  State<UnsavedGuard> createState() => _UnsavedGuardState();
}

class _UnsavedGuardState extends State<UnsavedGuard> {
  late final String _start = widget.value();

  @override
  void initState() {
    super.initState();
    _start; // Lue tout de suite : c'est l'état de départ.
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          final leave = widget.value() == _start ||
              await confirmAction(context, title: 'Quitter sans enregistrer ?', body: 'Vos changements seront perdus.', action: 'Quitter', cancel: 'Continuer', danger: false);
          if (leave && context.mounted) Navigator.of(context).pop();
        },
        child: widget.child,
      );
}

/// Choix exclusif court. En texte agrandi, des puces à la ligne remplacent les segments : aucun mot n'est coupé.
class SegmentChoice<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onChanged;
  const SegmentChoice({super.key, required this.options, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (MediaQuery.textScalerOf(context).scale(14) >= 20) {
      return Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
        for (final (v, label) in options)
          ChoiceChip(label: Text(label), selected: v == selected, labelStyle: TextStyle(color: v == selected ? p.onPrimary : p.onSurface), onSelected: (_) => onChanged(v)),
      ]);
    }
    return SegmentedButton<T>(
      segments: [for (final (v, label) in options) ButtonSegment(value: v, label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, softWrap: false)))],
      selected: {selected},
      onSelectionChanged: (s) => onChanged(s.first),
    );
  }
}
