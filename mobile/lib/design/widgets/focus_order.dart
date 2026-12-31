import 'package:flutter/widgets.dart';

/// Ordre du clavier et du contacteur : une zone qui défile se parcourt en entier avant de passer à la suite.
/// Sans cela, la barre du bas s'intercale entre deux lignes d'une liste longue, au gré du défilement.
/// Posé une seule fois dans `app.dart` : les pages, feuilles et fenêtres héritent de cet ordre.
class PageOrderPolicy extends ReadingOrderTraversalPolicy {
  PageOrderPolicy();

  @override
  Iterable<FocusNode> sortDescendants(Iterable<FocusNode> descendants, FocusNode currentNode) {
    final areas = <Object, _Area>{};
    for (final n in descendants) {
      final scroll = _outermost(n);
      if (scroll == null) {
        areas[n] = _Area(n.rect)..nodes.add(n);
      } else {
        (areas[scroll] ??= _Area(_rectOf(scroll) ?? n.rect)).nodes.add(n);
      }
    }
    final left = areas.values.toList();
    final out = <FocusNode>[];
    while (left.isNotEmpty) {
      final top = left.reduce((a, b) => b.rect.top < a.rect.top ? b : a);
      // Même ligne : de gauche à droite.
      final row = left.where((a) => a == top || a.rect.top < top.rect.center.dy && a.rect.center.dy < top.rect.bottom).toList()
        ..sort((a, b) => a.rect.left.compareTo(b.rect.left));
      for (final a in row) {
        out.addAll(super.sortDescendants(a.nodes, currentNode));
        left.remove(a);
      }
    }
    return out;
  }

  static ScrollableState? _outermost(FocusNode n) {
    ScrollableState? found;
    final c = n.context;
    if (c == null || !c.mounted) return null;
    c.visitAncestorElements((e) {
      if (e is StatefulElement && e.state is ScrollableState) found = e.state as ScrollableState;
      return e is! StatefulElement || e.state is! NavigatorState;
    });
    return found;
  }

  static Rect? _rectOf(ScrollableState s) {
    final box = s.context.findRenderObject();
    return box is RenderBox && box.hasSize ? MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size) : null;
  }
}

class _Area {
  final Rect rect;
  final nodes = <FocusNode>[];
  _Area(this.rect);
}
