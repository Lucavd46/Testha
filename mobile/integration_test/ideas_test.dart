// F12 « Trouver une sortie qui rentre dans ma journée » sur émulateur, avec l'API réelle.
// La base de la CI ne contient que des lieux fictifs : la vraie liste reste vide, les exemples se demandent à part.
// Captures f1201 à f1207.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _password = 'TestUnlimited2026';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('idées du week-end : exemples à part, prix, écart, réglages et vérification', (tester) async {
    final email = 'idees-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Paris', 'timeZone': zoneAround(9).zone, 'mobilityModes': ['electric_wheelchair'], 'transportPrefs': ['taxi'], 'sensitive': {'accessNeeds': ['step_free_entrance']}, 'onboardingCompleted': true});

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), email);
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), _password);
    await tester.tap(find.text('Se connecter'));
    await waitFor(tester, find.text('Accueil'));
    await hold(tester, 2);

    // 1. Depuis l'accueil. Aucune donnée fictive dans la vraie liste.
    await reveal(tester, find.byKey(const Key('ideas-weekend')));
    await shot(tester, 'f1201-accueil');
    await tester.tap(find.byKey(const Key('ideas-weekend')));
    await waitFor(tester, find.byKey(const Key('ideas-count')));
    final real = await testApi('POST', '/ideas/search', token: token, body: {'window': 'weekend'});
    expect((real['ideas'] as List).where((i) => (i as Map)['isDemo'] == true), isEmpty);
    await shot(tester, 'f1202-vraie-liste');

    // 2. Exemples fictifs, demandés explicitement, et comparaison en liste.
    if (find.byKey(const Key('ideas-demo')).evaluate().isEmpty) await reveal(tester, find.byKey(const Key('ideas-demo')));
    await tester.tap(find.byKey(const Key('ideas-demo')));
    await waitFor(tester, find.textContaining('Exemples fictifs'));
    await waitFor(tester, find.text('Comparer'));
    await shot(tester, 'f1203-exemples');
    await tester.tap(find.text('Comparer'));
    await hold(tester, 1);
    await shot(tester, 'f1204-comparer');
    await tester.tap(find.text('Une par une'));
    await hold(tester, 1);

    // 3. Budget de 45 € et prix habituels : 28 + 4 + 8 + 2, reste 3 €.
    await tester.tap(find.byKey(const Key('ideas-settings')));
    await waitFor(tester, find.text('Budget au plus'));
    for (final (label, value) in [('Budget au plus', '45'), ('Trajet aller', '4'), ('Trajet retour', '8'), ('Frais', '2')]) {
      await fill(tester, label, value);
    }
    await shot(tester, 'f1205-budget');
    await tester.tap(find.byKey(const Key('save-idea-settings')));
    await waitFor(tester, find.byKey(const Key('ideas-count')));
    await hold(tester, 2);
    final demo = await testApi('POST', '/ideas/search', token: token, body: {'window': 'weekend', 'dataset': 'demo'});
    final first = (demo['ideas'] as List).first as Map;
    final more = find.byKey(Key('more-${first['key']}'));
    await reveal(tester, more);
    await tester.tap(more);
    await waitFor(tester, find.text('Noter les prix'));
    await tester.tap(find.text('Noter les prix'));
    await waitFor(tester, find.byKey(const Key('save-costs')));
    await tester.enterText(find.descendant(of: find.byKey(const Key('cost-ticket')), matching: find.byType(TextField)), '28');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    await tester.ensureVisible(find.byKey(const Key('save-costs')));
    await tester.tap(find.byKey(const Key('save-costs')));
    await waitGone(tester, find.byKey(const Key('save-costs')));
    await hold(tester, 4);
    final priced = ((await testApi('POST', '/ideas/search', token: token, body: {'window': 'weekend', 'dataset': 'demo'}))['ideas'] as List).firstWhere((i) => (i as Map)['key'] == first['key']) as Map;
    expect((priced['budget'] as Map)['leftCents'], 300);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await hold(tester, 1);
    await reveal(tester, find.text('Total 42 €, reste 3 €.'));
    await shot(tester, 'f1206-reste-3-euros');

    // 4. Écarter, avec une raison relue par le serveur.
    await reveal(tester, more);
    await tester.tap(more);
    await waitFor(tester, find.text('Écarter cette idée'));
    await tester.tap(find.text('Écarter cette idée'));
    await waitFor(tester, find.text('Trop loin'));
    await tester.tap(find.text('Trop loin'));
    await hold(tester, 4);
    final out = (await testApi('GET', '/ideas/dismissed', token: token))['items'] as List;
    expect((out.single as Map)['reason'], 'TOO_FAR');

    // 5. Une autre idée mène à la vérification complète, à son heure.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await hold(tester, 1);
    await reveal(tester, find.text('Vérifier l’aller et le retour').first);
    await tester.tap(find.text('Vérifier l’aller et le retour').first);
    await waitFor(tester, find.byKey(const Key('question-tripMinutes')));
    await hold(tester, 2);
    await shot(tester, 'f1207-verifier');
    step('fin');
  });
}
