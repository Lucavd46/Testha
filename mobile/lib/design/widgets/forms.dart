import 'package:flutter/material.dart';
import '../theme.dart';
import '../tokens.dart';
import 'actions.dart';

/// Accord en nombre : jamais de « élément(s) », pénible à lire et mal prononcé par un lecteur d'écran.
/// En français, zéro est au singulier.
String plural(num n, String one, [String? many]) => '$n ${n < 2 ? one : many ?? '${one}s'}';

/// Accorde les « (s) » d'un texte du serveur avec le nombre qui précède : « 1 élément(s) » → « 1 élément ».
String accord(String text) {
  int? n;
  return text.replaceAllMapped(RegExp(r'(\d+)|\((s|x)\)|\battendent\b|[.!?\n]'), (m) {
    if (m[1] != null) {
      n = int.parse(m[1]!);
    } else if (m[2] != null) {
      return n != null && n! < 2 ? '' : m[2]!;
    } else if (m[0] == 'attendent') {
      return n == 1 ? 'attend' : m[0]!;
    } else {
      n = null; // Nouvelle phrase : le nombre d'avant ne compte plus.
    }
    return m[0]!;
  });
}

/// Confirmation avant une action qui efface ou qui coûte un effort à refaire. Le bouton dit ce qui va se passer.
/// Deux grands boutons l'un sous l'autre : on ne touche pas le mauvais avec une main qui tremble.
Future<bool> confirmAction(BuildContext context, {required String title, String? body, required String action, String cancel = 'Annuler', bool danger = true}) async =>
    await showDialog<bool>(
      context: context,
      animationStyle: context.motionStyle,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (body != null) Text(body),
            const SizedBox(height: Space.l),
            FilledButton(
              style: danger ? FilledButton.styleFrom(backgroundColor: ctx.palette.danger, foregroundColor: Theme.of(ctx).colorScheme.onError) : null,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action, textAlign: TextAlign.center),
            ),
            const SizedBox(height: Space.s),
            OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: Text(cancel, textAlign: TextAlign.center)),
          ]),
        ),
      ),
    ) ??
    false;

/// Feuille montant du bas. Elle a toujours un bouton « Fermer » visible : ni glisser ni appui à côté obligatoires.
/// Avec [form], on ne peut pas la fermer en la tirant : ce geste contournait « Quitter sans enregistrer ? ».
Future<T?> showAppSheet<T>(BuildContext context, {required String title, required WidgetBuilder builder, bool form = false}) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: !form,
      showDragHandle: false,
      sheetAnimationStyle: context.motionStyle,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.m),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              HandRow(children: [
                Expanded(child: Semantics(header: true, child: Text(title, style: Theme.of(ctx).textTheme.titleLarge))),
                IconButton(tooltip: 'Fermer', onPressed: () => Navigator.of(ctx).maybePop(), icon: const Icon(Icons.close_rounded)),
              ]),
              const SizedBox(height: Space.s),
              Builder(builder: builder),
            ]),
          ),
        ),
      ),
    );

/// Liste d'actions dans une feuille : une ligne, un appui. Renvoie la valeur choisie.
Future<T?> showActionSheet<T>(BuildContext context, {required String title, required List<(IconData, String, String?, T)> actions}) => showAppSheet<T>(
      context,
      title: title,
      builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (icon, label, detail, value) in actions)
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: ctx.u.primaryTap,
            leading: Icon(icon, color: ctx.palette.primary),
            title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: detail == null ? null : Text(detail),
            onTap: () => Navigator.pop(ctx, value),
          ),
      ]),
    );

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

  /// Chaque mot tient-il dans son segment ? Sinon des puces entières, plutôt qu'un texte rétréci.
  bool _fits(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 14, fontWeight: FontWeight.w700);
    // Marges de la page, marges du segment et coche.
    final room = (MediaQuery.sizeOf(context).width - 2 * Space.m) / options.length - 50;
    final tp = TextPainter(textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context));
    try {
      return options.every((o) {
        tp.text = TextSpan(text: o.$2, style: style);
        tp.layout();
        return tp.width * 0.75 <= room; // Un léger rétrécissement reste lisible.
      });
    } finally {
      tp.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (MediaQuery.textScalerOf(context).scale(14) >= 20 || !_fits(context)) {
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
