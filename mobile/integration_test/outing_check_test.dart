// F8 « Est-ce que je peux vraiment y aller ? » sur émulateur : lieu → « Vérifier ma sortie » → durée inconnue →
// dépassement → modification prévisualisée → brouillon → relecture. Lieu de démonstration (fictif), captures f801 à f807.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/features/planner/outing_check_screen.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _password = 'TestUnlimited2026';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('vérifier une sortie : inconnu, dépassement, aperçu, brouillon, relecture', (tester) async {
    final email = 'sortie-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': 'Sortie E2E', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    final consent = await testApi('GET', '/me/consents/needs', token: token);
    await testApi('PATCH', '/me/profile', token: token, body: {
      'needsConsent': consent['version'],
      'city': 'Paris',
      'mobilityModes': ['electric_wheelchair'],
      'transportPrefs': ['taxi'],
      // Le lieu ferme tard dans l'exemple : 21 h 30 (fin supposée) + 45 min dépasse 22 h.
      'sensitive': {'accessNeeds': ['step_free_entrance'], 'returnBy': '22:00'},
      'onboardingCompleted': true,
    });
    final places = (await testApi('GET', '/places?q=Margot', token: token))['items'] as List;
    final place = (places.first as Map)['name'] as String;

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), email);
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), _password);
    await tester.tap(find.text('Se connecter'));
    await waitFor(tester, find.text('Accueil'));
    await hold(tester, 2);

    // 1. Depuis la fiche du lieu. L'accueil propose toujours ce restaurant compatible.
    await reveal(tester, find.text(place));
    await tester.tap(find.text(place).first);
    await waitFor(tester, find.byKey(const Key('check-outing')));
    await shot(tester, 'f801-fiche-lieu');
    await tester.tap(find.byKey(const Key('check-outing')));
    await waitFor(tester, find.byKey(const Key('run-check')));
    await shot(tester, 'f802-quand');

    // 2. Durée du trajet inconnue : aucune heure chez soi, une question.
    await tester.tap(find.byKey(const Key('run-check')));
    await waitFor(tester, find.byKey(const Key('question-tripMinutes')));
    await reveal(tester, find.text('Heure inconnue').first);
    await shot(tester, 'f803-duree-inconnue');
    await reveal(tester, find.byKey(const Key('question-tripMinutes')), delta: -200);
    await tester.tap(find.byKey(const Key('question-tripMinutes')));
    await waitFor(tester, find.text('45 min'));
    await shot(tester, 'f804-choisir-duree');

    // 3. 45 min : l'heure limite est dépassée, l'app dit de combien et propose une sortie plus tôt.
    await tester.tap(find.text('45 min'));
    await waitGone(tester, find.byKey(const Key('question-tripMinutes')));
    await reveal(tester, find.text('Ne convient pas'));
    final change = find.textContaining('Voir en sortant à');
    await reveal(tester, change);
    await shot(tester, 'f805-depassement');
    await tester.tap(change);
    await hold(tester, 3);

    // 4. L'aperçu n'enregistre rien ; la proposition devient tenable.
    await reveal(tester, find.byKey(const Key('preview')), delta: -200);
    expect((await testApi('GET', '/planner/plans', token: token))['items'], isEmpty);
    await reveal(tester, find.text('Garder cette proposition'));
    expect(find.text('Ne convient pas'), findsNothing);
    await shot(tester, 'f806-apercu');
    await tester.tap(find.text('Garder cette proposition'));

    // 5. Brouillon relu : mêmes heures, même lieu.
    await waitFor(tester, find.text('Votre plan'));
    await reveal(tester, find.byType(DoorFacts));
    await shot(tester, 'f807-brouillon');
    final plan = ((await testApi('GET', '/planner/plans', token: token))['items'] as List).single as Map;
    expect(plan['status'], 'DRAFT');
    expect(((plan['content'] as Map)['place'] as Map)['name'], place);
    expect((((plan['content'] as Map)['door'] as Map)['overrunMinutes']), isNull);
    step('fin');
  });
}
