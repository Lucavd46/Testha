import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/ideas.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F12 « Trouver une sortie qui rentre dans ma journée ». Fixture : réponses réelles du serveur, ville et lieux fictifs.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  test('montants : centimes exacts, vide inconnu, zéro gratuit', () {
    expect([centsOf('28'), centsOf('28,5'), centsOf('0'), centsOf(''), centsOf('1.2.3'), centsOf('9999')], [2800, 2850, 0, null, -1, -1]);
    expect([euros(300), euros(1250), euros(5), euros(0)], ['3 €', '12,50 €', '0,05 €', '0 €']);
  });

  group('accessibilité', () {
    for (final (name, route, none) in [('idées', '/ideas?window=now', false), ('aucune idée', '/ideas?window=weekend', true), ('réglages', '/ideas/settings', false), ('écartées', '/ideas/dismissed', false)]) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$name, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          final repo = FakeRepository()..noIdeas = none;
          await repo.dismissIdea('place:1', 'Musée Fictif', 'TOO_FAR');
          await pumpApp(tester, location: route, repoOverride: repo, size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectAccessibleScreen(tester);
          if (name == 'idées') {
            await _tap(tester, find.text('Comparer'));
            expect(find.byKey(const Key('comparison')), findsOneWidget);
            await expectAccessibleScreen(tester);
          }
          h.dispose();
        });
      }
    }
  });

  testWidgets('depuis l’accueil : reste 3 €, total incomplet dit, puis « Vérifier ma sortie » avec l’heure de l’idée', (tester) async {
    final h = await pumpApp(tester, location: '/home');
    await _tap(tester, find.byKey(const Key('ideas-now')));
    expect(h.repo.ideaBodies.single, {'window': 'now'});
    await reveal(tester, find.text('Total 42 €, reste 3 €.'));
    await reveal(tester, find.textContaining('Total incomplet').first);
    final museum = (h.repo.ideasFixture['found']['ideas'] as List).firstWhere((i) => (i as Map)['kind'] == 'place') as Map;
    final card = find.byKey(Key('idea-${museum['key']}'));
    await _tap(tester, find.descendant(of: card, matching: find.text('Vérifier l’aller et le retour')));
    expect(h.repo.outingBodies.last, containsPair('startTime', museum['startTime']));
    expect(h.repo.outingBodies.last, containsPair('date', museum['date']));
  });

  testWidgets('aucun résultat : chaque filtre dit ce qu’il bloque, et seul un appui l’assouplit', (tester) async {
    final h = await pumpApp(tester, location: '/ideas?window=now', repoOverride: FakeRepository()..noIdeas = true);
    expect(find.text('Aucune sortie ne passe tous vos filtres'), findsOneWidget);
    await reveal(tester, find.textContaining('ce changement seul ne suffira pas').first);
    expect(h.repo.ideaBodies, hasLength(1));
    await _tap(tester, find.byKey(const Key('relax-trip')));
    expect(h.repo.ideaBodies.last['maxTripMinutes'], greaterThan(10));
    expect(h.repo.ideaBodies.last.containsKey('budgetCents'), isFalse);
    await _tap(tester, find.byKey(const Key('ideas-demo')));
    expect(h.repo.ideaBodies.last['dataset'], 'demo');
    expect(find.textContaining('Exemples fictifs'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('ideas-reset')));
    expect(h.repo.ideaBodies.last, {'window': 'now', 'dataset': 'demo'});
  });

  testWidgets('écarter avec une raison, la changer, reprendre ; noter les prix', (tester) async {
    final h = await pumpApp(tester, location: '/ideas?window=now');
    final first = ((h.repo.ideasFixture['found'] as Map)['ideas'] as List).first as Map;
    await _tap(tester, find.byKey(Key('more-${first['key']}')));
    await tester.tap(find.text('Écarter cette idée'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trop loin'));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(h.repo.calls, contains('dismiss:TOO_FAR'));
    await _tap(tester, find.byKey(Key('more-${first['key']}')));
    await tester.tap(find.text('Noter les prix'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byKey(const Key('cost-inbound')), matching: find.byType(TextField)), '8,5');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('save-costs')));
    await tester.tap(find.byKey(const Key('save-costs')));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(h.repo.calls, contains('ideaCosts:{inbound: 850}'));
    h.router.push('/ideas/dismissed');
    await tester.pumpAndSettle();
    expect(find.text('Raison : Trop loin'), findsOneWidget);
    await tester.tap(find.text('Changer la raison'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trop cher'));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(find.text('Raison : Trop cher'), findsOneWidget);
    await tester.tap(find.text('Reprendre cette idée'));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(find.text('Aucune idée écartée'), findsOneWidget);
  });

  testWidgets('réglages : un champ vide reste inconnu, un montant faux bloque l’enregistrement', (tester) async {
    final h = await pumpApp(tester, location: '/ideas/settings');
    Finder field(String k) => find.descendant(of: find.byKey(Key('money-$k')), matching: find.byType(TextField));
    await reveal(tester, find.byKey(const Key('money-inbound')));
    await tester.enterText(field('inbound'), '1.2.3');
    await tester.pump();
    expect(find.text('Montant non compris'), findsOneWidget);
    await tester.enterText(field('inbound'), '');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-idea-settings')));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(h.repo.savedIdeaSettings!.costs['inbound'], isNull);
    expect(h.repo.savedIdeaSettings!.budgetCents, 4500);
  });

  testWidgets('ville manquante : le bouton mène au profil', (tester) async {
    await pumpApp(tester, location: '/ideas?window=now', repoOverride: FakeRepository()..ideasError = ApiException(422, 'city_needed', 'Indiquez votre ville'));
    expect(find.text('Indiquer ma ville'), findsOneWidget);
  });
}
