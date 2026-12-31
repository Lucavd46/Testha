// F9 « Que demander au lieu ? » sur émulateur : plan → questions → porte de 72 cm notée → plan bloqué → note supprimée.
// Lieu de démonstration (fictif), captures f901 à f907.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _password = 'TestUnlimited2026';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('questions au lieu : noter, voir l’effet sur le plan, supprimer', (tester) async {
    final email = 'questions-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': 'Questions E2E', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    final consent = await testApi('GET', '/me/consents/needs', token: token);
    await testApi('PATCH', '/me/profile', token: token, body: {
      'needsConsent': consent['version'],
      'city': 'Paris',
      'mobilityModes': ['electric_wheelchair'],
      'transportPrefs': ['taxi'],
      'sensitive': {'accessNeeds': ['step_free_entrance', 'wide_door'], 'minDoorWidthCm': 75},
      'onboardingCompleted': true,
    });
    final place = ((await testApi('GET', '/places?q=Lucioles', token: token))['items'] as List).first as Map;
    final d = DateTime.now().add(const Duration(days: 12));
    final input = {'placeId': place['id'], 'date': '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}', 'startTime': '19:30', 'door': {'tripMinutes': 20, 'leaveAt': '21:30'}};
    final proposal = ((await testApi('POST', '/planner/outing-checks', token: token, body: input))['proposals'] as List).first as Map;
    final planId = (await testApi('POST', '/planner/outing-checks/save', token: token, expected: 201, body: {...input, 'proposalId': proposal['id']}))['id'] as String;

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), email);
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), _password);
    await tester.tap(find.text('Se connecter'));
    await waitFor(tester, find.text('Accueil'));
    await hold(tester, 2);

    // 1. Depuis le plan.
    final title = find.textContaining('${place['name']}');
    await reveal(tester, find.byKey(Key('plan-$planId')));
    await tester.tap(find.byKey(Key('plan-$planId')));
    await waitFor(tester, find.text('Votre plan'));
    await waitFor(tester, title); // La barre « Votre plan » apparaît avant le contenu.
    await reveal(tester, find.byKey(const Key('venue-questions')));
    await shot(tester, 'f901-plan');
    await tester.tap(find.byKey(const Key('venue-questions')));
    await waitFor(tester, find.text('À demander en priorité'));
    await shot(tester, 'f902-questions');
    await reveal(tester, find.byKey(const Key('copy-questions')));
    await shot(tester, 'f903-texte');

    // 2. Porte de 72 cm pour 75 cm demandés.
    await reveal(tester, find.byKey(const Key('add-note')));
    await tester.tap(find.byKey(const Key('add-note')));
    await waitFor(tester, find.text('Largeur de passage de la porte'));
    await tester.tap(find.text('Largeur de passage de la porte'));
    await waitFor(tester, find.byKey(const Key('answer-cm')));
    await tester.enterText(find.byKey(const Key('answer-cm')), '72');
    await hold(tester, 1);
    await shot(tester, 'f904-noter');
    await tester.ensureVisible(find.byKey(const Key('save-answer')));
    await tester.tap(find.byKey(const Key('save-answer')));
    await waitGone(tester, find.byKey(const Key('save-answer')));
    await hold(tester, 2);
    await reveal(tester, find.byKey(const Key('answer-door_width')));
    await shot(tester, 'f905-note');

    // 3. Le plan dit l'obstacle, avec la note pour source.
    await tester.tap(find.byTooltip('Retour'));
    await waitFor(tester, find.text('Votre plan'));
    await hold(tester, 2);
    await reveal(tester, find.text('Obstacles'));
    await shot(tester, 'f906-obstacle');
    expect((await testApi('GET', '/planner/plans/$planId', token: token))['content']['findings'].toString(), contains('72 cm'));
    // L'obstacle est dit dès le haut du plan.
    await reveal(tester, find.textContaining('Obstacle connu : porte assez large'), delta: -300);

    // 4. Supprimer la note : le point redevient à confirmer, sans trace.
    await reveal(tester, find.byKey(const Key('venue-questions')));
    await tester.tap(find.byKey(const Key('venue-questions')));
    await hold(tester, 2);
    await reveal(tester, find.byKey(const Key('answer-door_width')));
    await reveal(tester, find.text('Supprimer'));
    await tester.tap(find.text('Supprimer'));
    await hold(tester, 1);
    await tester.tap(find.text('Supprimer').last);
    await waitGone(tester, find.byKey(const Key('answer-door_width')));
    await shot(tester, 'f907-supprimee');
    expect((await testApi('GET', '/planner/plans/$planId/questions', token: token))['answers'], isEmpty);
    step('fin');
  });
}
