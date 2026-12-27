import 'dart:ui' show Tristate;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// Audit de l'arbre sémantique : ce que TalkBack, Voice Access et un contacteur reçoivent de l'application.
/// Ne remplace pas un essai sur un vrai téléphone (docs/TALKBACK_PROTOCOL.md).

class Action {
  final String name;
  final bool focusable;
  final Rect rect;
  const Action(this.name, this.focusable, this.rect);
}

/// Contrôles activables et activés, dans l'ordre de l'arbre, avec leur nom complet.
List<Action> visibleActions(WidgetTester tester) {
  final out = <Action>[];
  final view = tester.view.physicalSize / tester.view.devicePixelRatio;
  void walk(SemanticsNode node, Matrix4 parent) {
    final m = parent.multiplied(node.transform ?? Matrix4.identity());
    final d = node.getSemanticsData();
    final rect = MatrixUtils.transformRect(m, node.rect);
    final hidden = d.flagsCollection.isHidden || !rect.overlaps(Offset.zero & view);
    if (!hidden && d.hasAction(SemanticsAction.tap) && d.flagsCollection.isEnabled != Tristate.isFalse) {
      out.add(Action([d.label, d.value, d.tooltip].where((s) => s.isNotEmpty).join(' | ').replaceAll('\n', ' '), d.flagsCollection.isFocused != Tristate.none, rect));
    }
    // Une ligne fusionnée (case et son texte, par exemple) est un seul élément pour l'utilisateur.
    if (node.mergeAllDescendantsIntoThisNode) return;
    node.visitChildren((c) { walk(c, m); return true; });
  }
  final root = tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!;
  walk(root, Matrix4.diagonal3Values(1 / tester.view.devicePixelRatio, 1 / tester.view.devicePixelRatio, 1));
  return out;
}

/// Deux contrôles de même nom sur un écran : impossible de les distinguer à l'oreille ou à la voix.
List<String> ambiguousNames(WidgetTester tester) {
  final seen = <String, int>{};
  for (final a in visibleActions(tester)) {
    seen[a.name] = (seen[a.name] ?? 0) + 1;
  }
  return [for (final e in seen.entries) if (e.value > 1) '${e.key} (×${e.value})'];
}

/// Contrôles sans nom, ou hors d'atteinte du clavier et du contacteur.
List<String> unreachable(WidgetTester tester) => [
      for (final a in visibleActions(tester)) ...[
        if (a.name.isEmpty) 'sans nom à ${a.rect}',
        if (!a.focusable) 'pas de focus : ${a.name}',
      ],
    ];

/// Après un saut de défilement, Flutter garde parfois l'ancien rectangle (coupé) d'une ligne : on le fait recalculer.
Future<void> freshSemantics(WidgetTester tester) async {
  void mark(RenderObject r) {
    r.markNeedsSemanticsUpdate();
    r.visitChildren(mark);
  }

  mark(tester.binding.renderViews.first);
  await tester.pump();
}
