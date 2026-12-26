import 'package:flutter/material.dart';
import '../theme.dart';
import '../tokens.dart';

/// Barre d'action inférieure : action principale atteignable au pouce, 56 dp ou plus.
/// Sur un écran large, elle reste du côté de la main choisie au lieu de s'étirer.
class BottomActionBar extends StatelessWidget {
  final List<Widget> children;
  const BottomActionBar({super.key, required this.children});
  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
          child: Align(
            alignment: context.hand == Hand.left ? Alignment.bottomLeft : Alignment.bottomRight,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: Space.s), children[i]],
              ]),
            ),
          ),
        ),
      );
}

/// Bouton principal pleine largeur d'une [BottomActionBar].
class PrimaryAction extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  /// Travail en cours : le bouton le montre et ne repart pas une seconde fois.
  final bool busy;
  const PrimaryAction({super.key, required this.label, this.icon, required this.onPressed, this.busy = false});
  @override
  Widget build(BuildContext context) {
    final u = context.u;
    return FilledButton(
      style: FilledButton.styleFrom(minimumSize: Size.fromHeight(u.simplified ? u.primaryTap + 8 : u.primaryTap)),
      onPressed: busy ? null : onPressed,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (busy) const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) else if (icon != null) Icon(icon, size: 22),
        if (busy || icon != null) const SizedBox(width: Space.s),
        Flexible(child: Text(label, textAlign: TextAlign.center)),
      ]),
    );
  }
}

/// Rangée dont l'élément principal se place du côté de la main utilisée (à droite sans préférence).
/// [children] va du moins important au plus important ; l'ordre du focus suit l'ordre à l'écran.
class HandRow extends StatelessWidget {
  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;
  const HandRow({super.key, required this.children, this.crossAxisAlignment = CrossAxisAlignment.center});
  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: crossAxisAlignment, children: context.hand == Hand.left ? children.reversed.toList() : children);
}

/// Contenu secondaire. Affiché tel quel d'habitude ; en affichage simplifié, il attend derrière « Voir plus ».
/// Rien n'est supprimé : tout reste atteignable en un appui.
class MoreContent extends StatefulWidget {
  final List<Widget> children;
  /// Ce que contient la suite, dit dans le bouton : « Voir plus : contacts, source ».
  final String? about;
  /// Replié même hors affichage simplifié (détails rarement utiles).
  final bool always;
  const MoreContent({super.key, required this.children, this.about, this.always = false});
  @override
  State<MoreContent> createState() => _MoreContentState();
}

class _MoreContentState extends State<MoreContent> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    final fold = widget.always || context.simplified;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (fold)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s),
          child: Semantics(
            expanded: _open,
            child: () {
              void toggle() => setState(() => _open = !_open);
              final icon = Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded);
              final label = Text(_open ? 'Voir moins' : 'Voir plus${widget.about == null ? '' : ' : ${widget.about}'}');
              // Simple détail : un bouton discret. Suite de l'écran en affichage simplifié : un vrai bouton.
              return context.simplified ? OutlinedButton.icon(onPressed: toggle, icon: icon, label: label) : TextButton.icon(onPressed: toggle, icon: icon, label: label);
            }(),
          ),
        ),
      if (!fold || _open) ...widget.children,
    ]);
  }
}

/// Titre d'une barre supérieure : jamais abrégé. S'il ne tient pas, il passe sur deux lignes plus serrées.
class BarTitle extends StatelessWidget {
  final String text;
  const BarTitle(this.text, {super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final style = DefaultTextStyle.of(context).style;
        final scaler = MediaQuery.textScalerOf(context);
        final tp = TextPainter(textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 2);
        final base = style.fontSize ?? 20;
        var size = base;
        // Descend au plus à 12 (avant agrandissement) : seulement pour les titres les plus longs sur 320 dp.
        for (; size > 12; size -= 1) {
          tp.text = TextSpan(text: text, style: style.copyWith(fontSize: size, height: 1.1));
          tp.layout(maxWidth: c.maxWidth);
          if (!tp.didExceedMaxLines && tp.height <= kToolbarHeight - 4 && _wordsFit(tp, c.maxWidth, scaler)) break;
        }
        tp.dispose();
        return Text(text, softWrap: true, maxLines: 2, overflow: TextOverflow.visible, style: TextStyle(fontSize: size, height: size == base ? null : 1.1));
      });

  /// Aucun mot coupé au milieu.
  bool _wordsFit(TextPainter tp, double max, TextScaler scaler) {
    final style = (tp.text! as TextSpan).style;
    final w = TextPainter(textDirection: TextDirection.ltr, textScaler: scaler);
    var ok = true;
    for (final word in text.split(' ')) {
      w.text = TextSpan(text: word, style: style);
      w.layout();
      if (w.width > max) ok = false;
    }
    w.dispose();
    return ok;
  }
}

/// Réglage par pas : deux boutons, sans avoir à faire glisser un curseur (WCAG 2.5.7).
class StepperField extends StatelessWidget {
  final String label;
  final int value, min, max, step;
  final String Function(int v) format;
  final ValueChanged<int> onChanged;
  const StepperField({super.key, required this.label, required this.value, required this.min, required this.max, this.step = 1, required this.format, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    int clamp(int v) => v < min ? min : (v > max ? max : v);
    return Row(children: [
      IconButton.outlined(tooltip: 'Diminuer : $label', onPressed: value <= min ? null : () => onChanged(clamp(value - step)), icon: const Icon(Icons.remove_rounded)),
      Expanded(
        child: Semantics(
          liveRegion: true,
          child: Column(children: [
            Text(label, textAlign: TextAlign.center, style: TextStyle(color: context.palette.muted)),
            Text(format(value), textAlign: TextAlign.center, style: t.titleMedium),
          ]),
        ),
      ),
      IconButton.outlined(tooltip: 'Augmenter : $label', onPressed: value >= max ? null : () => onChanged(clamp(value + step)), icon: const Icon(Icons.add_rounded)),
    ]);
  }
}
