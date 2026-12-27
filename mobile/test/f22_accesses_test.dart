import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F22 « Relier l'arrêt à la bonne porte ». Fixture : réponses réelles du serveur, salle fictive.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _tall = Size(412, 5200);
Finder _in(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: find.textContaining(text));

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('à 23 h, aucun retour confirmé : chaque porte dit pourquoi', (tester) async {
    await pumpApp(tester, location: '/accesses/x', repoOverride: FakeRepository(), size: _tall);
    expect(_in('route-out', 'Aller confirmé à 20 h'), findsOneWidget);
    expect(_in('route-out', 'Entrée B, 8 min à pied'), findsOneWidget);
    expect(_in('route-back', 'Aucun retour confirmé à 23 h'), findsOneWidget);
    await _tap(tester, find.text('Voir plus : retour, porte par porte'));
    expect(find.textContaining('Fermée depuis 22 h'), findsOneWidget);
    expect(find.textContaining('6 marches'), findsWidgets);
    expect(find.textContaining('Horaires inconnus'), findsOneWidget);
  });

  testWidgets('une sortie documentée : consignes du retour, numérotées, avec repères', (tester) async {
    await pumpApp(tester, location: '/accesses/x', repoOverride: FakeRepository()..accessCase = 'found', size: _tall);
    expect(_in('route-back', 'Retour confirmé à 23 h'), findsOneWidget);
    expect(_in('route-back', 'En sens inverse : Suivre le trottoir de droite, 4 min'), findsOneWidget);
    expect(_in('route-back', 'Rendez-vous : Devant la borne fictive'), findsOneWidget);
    expect(_in('route-back', 'Repère : Kiosque fictif'), findsNWidgets(2));
    expect(_in('route-back', 'Sortie D : toujours ouverte'), findsOneWidget);
  });

  testWidgets('heures du plan transmises ; changer l’heure de départ relit seulement ce lieu', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/accesses/x?planId=p', repoOverride: repo, size: _tall);
    expect(repo.accessQueries.last, (placeId: 'x', planId: 'p', date: null, out: null, back: null));
    await _tap(tester, find.byKey(const Key('access-back')));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(repo.accessQueries.last.back, '23:00');
  });

  testWidgets('nouvelle porte : ce qui n’est pas dit reste inconnu', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/accesses/x', repoOverride: repo, size: _tall);
    await _tap(tester, find.byKey(const Key('door-add')));
    await _tap(tester, find.byKey(const Key('door-save')));
    expect(find.text('Donnez un nom à cette porte.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('door-label')), 'Sortie parking');
    await _tap(tester, find.text('Sortie seule'));
    await _tap(tester, find.byKey(const Key('door-save')));
    final d = repo.accessChanges.single['door'] as Map;
    expect([d['label'], d['use'], d['hours'], d['steps'], d['widthCm']], ['Sortie parking', 'out', null, null, null]);
  });

  testWidgets('porte existante : heures et marches relues, erreur affichée sans perdre la saisie', (tester) async {
    final repo = FakeRepository()..accessError = ApiException(422, 'bad_steps', 'Un seuil de plus de 5 cm compte comme une marche : indiquez 1 marche');
    await pumpApp(tester, location: '/accesses/x/door?id=B', repoOverride: repo, size: _tall);
    expect(find.text('22 h 00'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('door-label')), 'Entrée du parc');
    await _tap(tester, find.byKey(const Key('door-save')));
    expect(find.byKey(const Key('access-error')), findsOneWidget);
    expect(find.text('Entrée du parc'), findsOneWidget);
    repo.accessError = null;
    await _tap(tester, find.byKey(const Key('door-save')));
    final d = repo.accessChanges.single['door'] as Map;
    expect([d['id'], d['steps'], d['hours']], ['B', 0, [{'days': [1, 2, 3, 4, 5, 6, 7], 'from': '18:00', 'to': '22:00'}]]);
  });

  testWidgets('chemin en morceaux : l’inconnu s’enregistre comme inconnu', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/accesses/x/path?door=C&end=s&way=back', repoOverride: repo, size: _tall);
    await tester.enterText(find.byKey(const Key('part-text-0')), 'Longer le mur');
    await tester.enterText(find.byKey(const Key('part-minutes-0')), '3');
    await _tap(tester, find.text('Sans marche').first);
    await _tap(tester, find.byKey(const Key('part-add')));
    await _tap(tester, find.byKey(const Key('path-save')));
    expect(find.text('Décrivez chaque morceau, ou retirez-le.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('part-text-1')), 'Traverser la place');
    await _tap(tester, find.byKey(const Key('path-save')));
    final c = repo.accessChanges.single;
    expect([c['doorId'], c['end'], c['way']], ['C', 's', 'back']);
    expect([for (final s in c['sections'] as List) ((s as Map)['text'], s['minutes'], s['stepFree'])], [('Longer le mur', 3, 'yes'), ('Traverser la place', null, null)]);
  });

  testWidgets('données fictives d’une source externe : dites, et non modifiables', (tester) async {
    final repo = FakeRepository()..accessCase = 'demo';
    await pumpApp(tester, location: '/accesses/x', repoOverride: repo, size: _tall);
    await _tap(tester, find.textContaining('Entrée Sud').last);
    expect(find.text('Données fictives de démonstration'), findsOneWidget);
    expect(find.byKey(const Key('door-save')), findsNothing);
  });

  group('accessibilité', () {
    for (final (route, state) in [('/accesses/x', 'empty'), ('/accesses/x', 'blocked'), ('/accesses/x', 'found'), ('/accesses/x/door', 'found'), ('/accesses/x/door?id=B', 'found'), ('/accesses/x/door?id=D', 'found'), ('/accesses/x/path?door=D&end=s&way=back', 'found')]) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$route, $state, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, repoOverride: FakeRepository()..accessCase = state, size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          h.dispose();
        });
      }
    }
  });
}
