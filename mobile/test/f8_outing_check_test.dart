import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'helpers.dart';

/// F8 « Est-ce que je peux vraiment y aller ? ». Fixtures : réponses réelles du serveur sur un réseau fictif.
Future<void> _to(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 180, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('le retour : 00 h 24 chez soi, 6 min de marge, et la rampe inconnue reste à confirmer', (tester) async {
    final h = await pumpApp(tester, location: '/outing-check?planId=p', repoOverride: FakeRepository()..outingScenario = 'ok');
    expect(h.repo.outingBodies.single, {'planId': 'p', 'door': <String, dynamic>{}});
    expect(find.text('Accès au lieu : à confirmer'), findsOneWidget);
    await _to(tester, find.text('00 h 24'));
    expect(find.text('6 min avant 00 h 30'), findsOneWidget);
    expect(find.text('À confirmer'), findsOneWidget);
    await expectAccessibleScreen(tester);
  });

  testWidgets('la chronologie est datée : le retour arrive le lendemain', (tester) async {
    await pumpApp(tester, location: '/outing-check?planId=p');
    await _to(tester, find.text('Voir plus : le trajet, étape par étape'));
    await tester.tap(find.text('Voir plus : le trajet, étape par étape'));
    await tester.pumpAndSettle();
    await _to(tester, find.text('dimanche 17 janvier'));
    expect(find.text('23 h 58 à 00 h 12 · 14 min'), findsOneWidget);
    expect(find.text('Donné par vous'), findsWidgets);
  });

  testWidgets('dépassement : dit combien, et la solution se prévisualise puis s’annule', (tester) async {
    final h = await pumpApp(tester, location: '/outing-check?planId=p', repoOverride: FakeRepository()..outingScenario = 'late');
    await _to(tester, find.text('Ne convient pas'));
    await _to(tester, find.text('Voir en sortant à 23 h 25'));
    expect(find.text('2 min après 00 h 30'), findsOneWidget);
    h.repo.outingScenario = 'ok';
    await tester.tap(find.text('Voir en sortant à 23 h 25'));
    await tester.pumpAndSettle();
    // Seul ce qui change part au serveur : le reste vient toujours du plan ou du profil.
    expect(h.repo.outingBodies.last['door'], {'leaveAt': '23:25'});
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.text('Aperçu : en sortant à 23 h 25'), findsOneWidget);
    expect(h.repo.calls.where((c) => c.startsWith('saveOuting')), isEmpty);
    await tester.tap(find.text('Revenir à ma demande'));
    await tester.pumpAndSettle();
    expect(h.repo.outingBodies.last['door'], isEmpty);
  });

  testWidgets('marge trop courte : 4 min manquantes', (tester) async {
    await pumpApp(tester, location: '/outing-check?planId=p', repoOverride: FakeRepository()..outingScenario = 'short');
    await _to(tester, find.text('6 min avant 00 h 30, il manque 4 min'));
  });

  testWidgets('durée inconnue : la question est posée ; 0 et « je ne sais pas » sont deux réponses', (tester) async {
    final h = await pumpApp(tester, location: '/outing-check?planId=p', repoOverride: FakeRepository()..outingScenario = 'unknown');
    await tester.tap(find.byKey(const Key('question-stopToHomeMinutes')));
    await tester.pumpAndSettle();
    await expectAccessibleScreen(tester);
    await tester.tap(find.text('Aucun (0 min)'));
    await tester.pumpAndSettle();
    expect(h.repo.outingBodies.last['door'], {'stopToHomeMinutes': 0});
    await tester.tap(find.byKey(const Key('question-stopToHomeMinutes')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Je ne sais pas'));
    await tester.pumpAndSettle();
    expect(h.repo.outingBodies.last['door'], {'stopToHomeMinutes': null});
    await _to(tester, find.textContaining('00 h 12 (puis durée inconnue)'));
  });

  testWidgets('depuis un lieu : l’identifiant exact, puis le jour et l’heure avant tout calcul', (tester) async {
    final h = await pumpApp(tester, location: '/places/x');
    await tester.tap(find.byKey(const Key('check-outing')));
    await tester.pumpAndSettle();
    final id = h.router.state.uri.queryParameters['placeId'];
    expect(id, isNotNull);
    expect(h.repo.outingBodies, isEmpty);
    await tester.tap(find.byKey(const Key('run-check')));
    await tester.pumpAndSettle();
    final body = h.repo.outingBodies.single;
    expect(body['placeId'], id);
    expect(body['startTime'], '19:30');
    expect(DateTime.parse(body['date'] as String).weekday, DateTime.saturday);
  });

  testWidgets('panne : les réponses restent, l’ancien résultat disparaît, on peut réessayer', (tester) async {
    final repo = FakeRepository()..outingError = ApiException(0, 'network', 'Connexion impossible');
    await pumpApp(tester, location: '/outing-check?planId=p', repoOverride: repo);
    expect(find.byKey(const Key('check-error')), findsOneWidget);
    repo.outingError = null;
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('check-error')), findsNothing);
    await _to(tester, find.text('00 h 24'));
  });

  testWidgets('garder : un brouillon à relire, jamais une réservation', (tester) async {
    final h = await pumpApp(tester, location: '/outing-check?planId=p');
    await _to(tester, find.text('Garder cette proposition'));
    await tester.tap(find.text('Garder cette proposition'));
    await tester.pumpAndSettle();
    expect(h.repo.calls.where((c) => c.startsWith('saveOuting')), hasLength(1));
    expect(h.router.state.uri.path, '/plans/garde');
  });

  testWidgets('une proposition refusée ne peut pas être gardée', (tester) async {
    await pumpApp(tester, location: '/outing-check?planId=p', repoOverride: FakeRepository()..outingScenario = 'late');
    // Deux propositions affichées, une seule gardable (le taxi).
    await _to(tester, find.text('Ne convient pas'));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Garder : En transports en commun'), findsNothing);
  });
}
