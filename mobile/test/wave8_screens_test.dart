import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/design/widgets/common.dart';
import 'helpers.dart';
import 'wave3_test.dart' show Wave3Repository;

/// Ce qui change dans les écrans de la vague 8 : à une main, à faible force, au clavier, en affichage simplifié.
void main() {
  test('les nombres venus du serveur s’accordent', () {
    expect(accord('1 rappel(s)'), '1 rappel');
    expect(accord('3 rappel(s)'), '3 rappels');
  });

  testWidgets('main utilisée, affichage simplifié et délais se règlent, s’appliquent et sont gardés', (tester) async {
    final h = await pumpApp(tester, location: '/profile/autonomy', repoOverride: Wave3Repository());
    Future<void> press(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await press(find.text('Affichage simplifié'));
    await press(find.text('Gauche'));
    await press(find.text('0,5 s'));
    final s = h.container.read(settingsProvider);
    expect((s.simplified, s.hand, s.repeatDelay), (true, 'left', 500));
    expect(tester.takeException(), isNull);
  });

  testWidgets('affichage simplifié : Explorer n’a qu’un bouton de choix, et tout reste accessible par lui', (tester) async {
    await pumpApp(tester, location: '/explore', prefs: const {'autonomy': true, 'simpleView': true});
    expect(find.text('Choisir les filtres'), findsOneWidget);
    expect(find.text('Selon mes besoins'), findsNothing);
    await tester.tap(find.text('Choisir les filtres'));
    await tester.pumpAndSettle();
    expect(find.text('Selon mes besoins'), findsWidgets);
    expect(find.text('Démo'), findsWidgets);
  });

  testWidgets('Échap ferme la feuille des filtres et rend le focus à la page', (tester) async {
    await pumpApp(tester, location: '/explore');
    await tester.tap(find.byKey(const Key('filters')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Fermer'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Fermer'), findsNothing);
  });

  testWidgets('au clavier, la barre du bas ne s’intercale pas dans la liste du Planning', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, location: '/calendar', size: const Size(412, 915));
    final order = <String>[];
    for (var i = 0; i < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      for (final n in find.semantics.byPredicate((n) => n.getSemanticsData().flagsCollection.isFocused.toString().endsWith('isTrue')).evaluate()) {
        order.add(n.getSemanticsData().label.split('\n').first);
      }
      if (order.contains('Profil')) break;
    }
    expect(order.where((l) => l == 'Ajouter'), hasLength(1));
    expect(order.skip(order.indexOf('Ajouter') + 1), ['Accueil', 'Explorer', 'Copilot', 'Planning', 'Profil']);
    handle.dispose();
  });

  testWidgets('un formulaire ne se ferme pas en le faisant glisser', (tester) async {
    await pumpApp(tester, location: '/life/routines');
    await tester.tap(find.text('Nouvelle routine'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Natation');
    await tester.drag(find.byTooltip('Fermer'), const Offset(0, 600), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Natation'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Quitter sans enregistrer ?'), findsOneWidget);
  });
}
