// F10 « En sortie » sur émulateur : accueil le jour J → étapes → imprévu → taxi noté → nouveau déroulé → ancien repris → fin.
// Lieu de démonstration (fictif), captures f1001 à f1008.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _password = 'TestUnlimited2026';
String _two(int n) => '$n'.padLeft(2, '0');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('en sortie : étapes, imprévu, comparaison, retour en arrière', (tester) async {
    final email = 'ensortie-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': 'En sortie E2E', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    final consent = await testApi('GET', '/me/consents/needs', token: token);
    // Fuseau où il est midi : la sortie reste le jour même, même si le parcours tourne la nuit.
    final (:zone, :offset) = zoneAround(12);
    await testApi('PATCH', '/me/profile', token: token, body: {
      'needsConsent': consent['version'],
      'city': 'Paris',
      'timeZone': zone,
      'mobilityModes': ['electric_wheelchair'],
      'transportPrefs': ['taxi'],
      'sensitive': {'accessNeeds': ['step_free_entrance']},
      'onboardingCompleted': true,
    });
    final place = ((await testApi('GET', '/places?q=Lucioles', token: token))['items'] as List).first as Map;
    final start = DateTime.now().toUtc().add(offset + const Duration(minutes: 75)), leave = start.add(const Duration(hours: 2));
    final input = {
      'placeId': place['id'],
      'date': '${start.year}-${_two(start.month)}-${_two(start.day)}',
      'startTime': '${_two(start.hour)}:${_two(start.minute)}',
      'door': {'tripMinutes': 20, 'settleMinutes': 10, 'leaveAt': '${_two(leave.hour)}:${_two(leave.minute)}'},
    };
    final proposal = ((await testApi('POST', '/planner/outing-checks', token: token, body: input))['proposals'] as List).first as Map;
    final planId = (await testApi('POST', '/planner/outing-checks/save', token: token, expected: 201, body: {...input, 'proposalId': proposal['id']}))['id'] as String;
    await testApi('POST', '/planner/plans/$planId/confirm', token: token, body: {'acknowledgeWarnings': true});

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), email);
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), _password);
    await tester.tap(find.text('Se connecter'));

    // 1. L'accueil propose la sortie du jour.
    await waitFor(tester, find.byKey(const Key('start-outing')));
    await hold(tester, 2);
    await shot(tester, 'f1001-accueil-jour-j');
    await tester.tap(find.byKey(const Key('start-outing')));
    await waitFor(tester, find.byKey(const Key('current-step')));
    await hold(tester, 1);
    await shot(tester, 'f1002-en-sortie');
    await tester.tap(find.byKey(const Key('step-done')));
    await waitFor(tester, find.textContaining('étape 2 sur'));
    await tapReady(tester, const Key('step-done'));
    await waitFor(tester, find.textContaining('étape 3 sur'));

    // 2. Un imprévu : 30 min de retard, avec un taxi décrit par la personne.
    await tapReady(tester, const Key('problem'));
    await waitFor(tester, find.byKey(const Key('issue-delay')));
    await shot(tester, 'f1003-imprevu');
    await tester.tap(find.byKey(const Key('issue-delay')));
    await waitFor(tester, find.byKey(const Key('delay-30')));
    await shot(tester, 'f1004-retard');
    await tester.tap(find.byKey(const Key('delay-30')));
    await waitFor(tester, find.text('Déroulé actuel'));
    await reveal(tester, find.byKey(const Key('add-road')));
    await tester.tap(find.byKey(const Key('add-road')));
    await waitFor(tester, find.byKey(const Key('road-cost')));
    await tester.enterText(find.byKey(const Key('road-cost')), '38');
    await tester.ensureVisible(find.byKey(const Key('save-road')));
    await tester.tap(find.byKey(const Key('save-road')));
    await waitGone(tester, find.byKey(const Key('save-road')));
    await hold(tester, 2);
    await reveal(tester, find.textContaining('38 €'), delta: -200);
    await shot(tester, 'f1005-comparer');
    expect(((await testApi('GET', '/outing-sessions/current', token: token))['session'] as Map)['version'], 1);
    await reveal(tester, find.byKey(const Key('choose-taxi')));
    await tester.tap(find.byKey(const Key('choose-taxi')));
    await waitFor(tester, find.byKey(const Key('current-step')));
    await hold(tester, 5);
    await shot(tester, 'f1006-nouveau-deroule');

    // 3. L'ancien déroulé se reprend, après vérification.
    await reveal(tester, find.byKey(const Key('restore-1')));
    await shot(tester, 'f1007-versions');
    await tester.tap(find.byKey(const Key('restore-1')));
    await hold(tester, 6);
    expect(((await testApi('GET', '/outing-sessions/current', token: token))['session'] as Map)['version'], 3);

    // 4. Fin : plus rien en cours.
    await reveal(tester, find.byKey(const Key('end-outing')));
    await tester.tap(find.byKey(const Key('end-outing')));
    await waitFor(tester, find.text('Terminer'));
    await tester.tap(find.text('Terminer'));
    await waitFor(tester, find.text('Sortie terminée.'));
    await shot(tester, 'f1008-terminee');
    expect((await testApi('GET', '/outing-sessions/current', token: token))['session'], isNull);
    step('fin');
  });
}
