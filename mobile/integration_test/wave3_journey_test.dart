// Vague 3 sur émulateur : Freedom Admin, Copilot 3.0 (résumé, réglages), mode autonomie maximale.
// Compte de démonstration (données fictives) ; captures w01 à w08 prises côté hôte.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await hold(tester, 2);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('vague 3 : démarche AAH, résumé du jour, réglages du Copilot, mode autonomie', (tester) async {
    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), 'demo@unlimited.app');
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), 'DemoUnlimited2026');
    await tester.tap(find.text('Se connecter'));
    await waitFor(tester, find.text('Accueil'));
    await hold(tester, 2);

    // 1. Freedom Admin : liste, création d'une démarche AAH, détail (échéances, pièces, sources).
    await tester.tap(find.text('Profil'));
    await hold(tester, 2);
    await reveal(tester, find.text('Mes démarches'));
    await tester.tap(find.text('Mes démarches'));
    await waitFor(tester, find.text('Suivre une démarche'));
    step('w01-demarches');
    await hold(tester, 3);
    transition();
    await tester.tap(find.text('Suivre une démarche'));
    await waitFor(tester, find.text('Quelle démarche suivre ?'));
    step('w02-choix-demarche');
    await hold(tester, 3);
    transition();
    await tester.tap(find.text('AAH'));
    await waitFor(tester, find.textContaining('Allocation aux adultes handicapés'));
    await hold(tester, 2);
    step('w03-demarche-aah');
    await hold(tester, 3);
    transition();
    // La démarche est découpée en trois parties : les sources sont dans « Comprendre ».
    await tapText(tester, 'Comprendre');
    await reveal(tester, find.text('Sources officielles'));
    step('w03b-sources-officielles');
    await hold(tester, 3);
    transition();
    await back(tester);
    await back(tester);

    // 2. Copilot 3.0 : résumé de la journée puis réglages (modules, mémoire).
    await tester.tap(find.text('Copilot'));
    await hold(tester, 2);
    await tester.tap(find.byTooltip('Résumé de ma journée'));
    await waitFor(tester, find.textContaining('Résumé du'));
    await hold(tester, 2);
    step('w04-resume-du-jour');
    await hold(tester, 3);
    transition();
    await back(tester);
    await tester.tap(find.byTooltip('Réglages du Copilot'));
    await waitFor(tester, find.textContaining('ne lit que les modules'));
    step('w05-reglages-copilot');
    await hold(tester, 3);
    transition();
    await back(tester);

    // 3. Mode autonomie maximale : réglage puis accueil avec raccourcis et grandes cibles.
    await tester.tap(find.text('Profil'));
    await hold(tester, 2);
    await reveal(tester, find.text('Affichage et accessibilité'));
    await tester.tap(find.text('Affichage et accessibilité'));
    await hold(tester, 2);
    await reveal(tester, find.text('Mode autonomie maximale'));
    await tester.tap(find.text('Mode autonomie maximale'));
    await waitFor(tester, find.text('Activer le mode autonomie maximale'));
    await tester.tap(find.text('Activer le mode autonomie maximale'));
    await hold(tester, 2);
    step('w06-autonomie-reglages');
    await hold(tester, 3);
    transition();
    await back(tester);
    await back(tester);
    await tester.tap(find.text('Accueil'));
    await waitFor(tester, find.text('Mes raccourcis'));
    step('w07-accueil-autonomie');
    await hold(tester, 3);
    transition();
    await tester.tap(find.ancestor(of: find.text('Planning').first, matching: find.byType(FilledButton)).first);
    await hold(tester, 3);
    step('w08-raccourci-planning');
    await hold(tester, 3);
    step('fin');
  });
}
