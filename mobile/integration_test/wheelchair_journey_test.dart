// Sortie en fauteuil électrique sur émulateur : profil → envie → plan → accessibilité et transport → validation → alerte.
// Compte créé pour l'occasion, lieux de démonstration (fictifs) à Paris ; captures x01 à x09 prises côté hôte.
// Les mêmes libellés sont vérifiés contre la vraie API par backend/tests/w7.wheelchair.test.ts (E01).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _password = 'TestUnlimited2026';

/// Compte avec un profil complet : fauteuil électrique, porte de 85 cm, transport adapté.
Future<({String email, String token})> _account() async {
  final email = 'fauteuil-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
  final r = await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': 'Fauteuil E2E', 'acceptPrivacy': true, 'confirmMinAge': 15});
  final token = r['accessToken'] as String;
  final consent = await testApi('GET', '/me/consents/needs', token: token);
  await testApi('PATCH', '/me/profile', token: token, body: {
    'needsConsent': consent['version'],
    'city': 'Paris',
    'mobilityModes': ['electric_wheelchair'],
    'transportPrefs': ['adapted_transport'],
    'sensitive': {'accessNeeds': ['step_free_entrance', 'accessible_toilet', 'wide_door'], 'minDoorWidthCm': 85, 'returnBy': '23:30'},
    'onboardingCompleted': true,
  });
  return (email: email, token: token);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('fauteuil électrique : profil, plan, accessibilité, transport, validation, alerte', (tester) async {
    final account = await _account();
    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), account.email);
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), _password);
    await tester.tap(find.text('Se connecter'));
    await waitFor(tester, find.text('Accueil'));
    await hold(tester, 2);

    // 1. Le profil : fauteuil électrique et largeur de porte.
    await tester.tap(find.text('Profil'));
    await hold(tester, 2);
    await reveal(tester, find.text('Besoins, déplacements et routines'));
    await tester.tap(find.text('Besoins, déplacements et routines'));
    await waitFor(tester, find.text('Fauteuil électrique'));
    await shot(tester, 'x01-profil-fauteuil');
    await reveal(tester, find.widgetWithText(TextField, 'Largeur de porte minimale (cm, facultatif)'));
    expect(find.text('85'), findsOneWidget);
    await shot(tester, 'x02-largeur-porte');
    await back(tester);

    // 2. L'envie, puis le plan : un lieu compatible, jamais « prêt » tant que le trajet n'est pas vérifié.
    await tester.tap(find.text('Accueil'));
    // « Ensuite » et « À confirmer » passent avant le Planner : on descend jusqu'au champ.
    await waitFor(tester, find.text('Ensuite'));
    await reveal(tester, find.byTooltip('Créer le plan'));
    await tester.enterText(find.widgetWithText(TextField, 'Votre envie'), 'restaurant samedi prochain à 19h');
    await tester.tap(find.byTooltip('Créer le plan'));
    await waitFor(tester, find.text('Votre plan'));
    await waitFor(tester, find.text('Chez Margot'));
    expect(find.text('Plan prêt'), findsNothing);
    expect(find.text('Quelques points à confirmer'), findsOneWidget);
    expect(find.textContaining('Information indispensable manquante : transport à réserver'), findsOneWidget);
    await shot(tester, 'x03-plan-a-confirmer');
    await reveal(tester, find.text('Informations manquantes'));
    await reveal(tester, find.text('Transport adapté : disponibilité non vérifiée.'));

    // 3. Étape accessibilité : chaque besoin et sa fiabilité.
    await reveal(tester, find.text("Vérification de l'accessibilité"));
    await tester.tap(find.text("Vérification de l'accessibilité"));
    await hold(tester, 1);
    await reveal(tester, find.textContaining('Porte assez large (≥ 85 cm)'));
    await shot(tester, 'x04-etape-accessibilite');

    // 4. Étape transport : estimation annoncée, transport adapté à réserver soi-même.
    await reveal(tester, find.text('Organisation du transport'));
    await reveal(tester, find.textContaining('Réserver le transport adapté aller et retour'));
    await shot(tester, 'x05-etape-transport');

    // 5. Validation, après lecture des points ouverts.
    await tester.tap(find.text('Valider et ajouter au planning'));
    await waitFor(tester, find.text('Avant de valider'));
    await shot(tester, 'x06-points-ouverts');
    await tester.tap(find.text('J’ai compris, valider'));
    await waitGone(tester, find.text('Valider et ajouter au planning'));
    await hold(tester, 2);
    await reveal(tester, find.text('Validé'), delta: -300);
    await shot(tester, 'x07-plan-valide');
    await back(tester);

    // 6. Un signalement arrive après la validation : le plan rouvert prévient.
    final plan = ((await testApi('GET', '/planner/plans', token: account.token))['items'] as List).single as Map;
    final placeId = ((plan['content'] as Map)['place'] as Map)['placeId'];
    await testApi('POST', '/places/$placeId/reports', token: account.token, body: {'type': 'WORKS', 'description': 'Signalement fictif E2E'}, expected: 201);
    await tester.tap(find.text('Accueil'));
    await hold(tester, 2);
    await reveal(tester, find.text(plan['title'] as String));
    await tester.tap(find.text(plan['title'] as String));
    await waitFor(tester, find.text('Changé depuis votre validation'));
    expect(find.textContaining('Signalement en cours sur ce lieu, non vérifié : travaux'), findsWidgets);
    await shot(tester, 'x08-alerte-apres-validation');

    // 7. Annulation : la barre d'actions disparaît, plus rien au planning.
    await tester.tap(find.text('Annuler'));
    await waitFor(tester, find.text('Annuler la sortie'));
    await tester.tap(find.text('Annuler la sortie'));
    await waitFor(tester, find.text('Annulé'));
    await shot(tester, 'x09-plan-annule');
    step('fin');
  });
}
