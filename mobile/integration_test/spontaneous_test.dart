// F18 « J'ai 2 heures » sur émulateur, avec l'API réelle : ce qui manque est demandé, un seul changement débloque,
// un retour inconnu reste à part, et le choix devient un brouillon sans ressaisie.
// La base de la CI ne contient que des lieux fictifs, demandés à part. Captures f1801 à f1807.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _password = 'TestUnlimited2026';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('du temps limité, une hypothèse à la fois, puis un brouillon modifiable', (tester) async {
    final email = 'deuxheures-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Paris', 'mobilityModes': ['electric_wheelchair'], 'transportPrefs': ['taxi'], 'sensitive': {'accessNeeds': ['step_free_entrance'], 'prepTimeMinutes': 10}, 'onboardingCompleted': true});

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), email);
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), _password);
    await tester.tap(find.text('Se connecter'));
    await waitFor(tester, find.text('Accueil'));
    await hold(tester, 2);

    Future<void> tap(Finder f) async {
      await reveal(tester, f);
      await tester.tap(f);
      await hold(tester, 1);
    }

    Future<void> top() async {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 6000));
      await hold(tester, 1);
    }

    // 1. Depuis l'accueil : une seule question.
    await reveal(tester, find.byKey(const Key('ideas-time')));
    await shot(tester, 'f1801-accueil');
    await tester.tap(find.byKey(const Key('ideas-time')));
    await waitFor(tester, find.byKey(const Key('ask-tripMinutes')));
    expect(find.text('Il manque une durée'), findsOneWidget);
    await shot(tester, 'f1802-une-question');
    await tap(find.byKey(const Key('ask-tripMinutes')));
    await waitFor(tester, find.text('20 min'));
    await tester.tap(find.text('20 min'));
    await waitFor(tester, find.byKey(const Key('time-count')));
    // 120 − 10 − 20 − 15 − 20 − 10 : le retour est supposé comme l'aller.
    await waitFor(tester, find.text('45 min sur place'));
    await shot(tester, 'f1803-temps-sur-place');

    // 2. Exemples fictifs, demandés explicitement, puis exigence plus longue : exclusions et déblocage.
    await tap(find.byKey(const Key('time-demo')));
    await waitFor(tester, find.textContaining('Exemples fictifs'));
    await tap(find.byKey(const Key('row-minStayMinutes')));
    await waitFor(tester, find.text('60 min'));
    await tester.tap(find.text('60 min'));
    await waitFor(tester, find.byKey(const Key('effect')));
    await hold(tester, 2);
    await reveal(tester, find.byKey(const Key('unlock-minutes')));
    await shot(tester, 'f1804-ce-que-cela-debloque');
    await tester.tap(find.byKey(const Key('unlock-minutes')));
    await waitFor(tester, find.textContaining('En plus : '));
    await shot(tester, 'f1805-changement');

    // 3. Retour inconnu : à part.
    await tap(find.byKey(const Key('row-tripBackMinutes')));
    await waitFor(tester, find.text('Je ne sais pas'));
    await reveal(tester, find.text('Je ne sais pas'));
    await tester.tap(find.text('Je ne sais pas'));
    await waitFor(tester, find.byKey(const Key('to-check')));
    expect(find.byKey(const Key('time-count')), findsNothing);
    await shot(tester, 'f1806-retour-inconnu');
    await top();
    await tap(find.byKey(const Key('undo')));
    await waitFor(tester, find.byKey(const Key('time-count')));

    // 4. Le choix devient un brouillon, avec les mêmes durées.
    await tap(find.text('Préparer cette sortie').first);
    await waitFor(tester, find.byKey(const Key('reused-start')));
    await waitFor(tester, find.byKey(const Key('proposal-taxi')));
    await shot(tester, 'f1807-meme-demande');
    await tap(find.text('Garder cette proposition').first);
    await hold(tester, 4);
    final plan = ((await testApi('GET', '/planner/plans', token: token))['items'] as List).single as Map;
    final full = await testApi('GET', '/planner/plans/${plan['id']}', token: token);
    final door = (((full['content'] as Map)['adjustments'] as Map)['door'] as Map);
    expect(door['tripMinutes'], 20);
    expect(door['prepMinutes'], 10);
    expect(full['status'], 'DRAFT');
    step('fin');
  });
}
