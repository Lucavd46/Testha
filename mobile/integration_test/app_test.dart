// Parcours réel sur émulateur Android, contre l'API locale (données de démo).
// Lancé par la CI : flutter test integration_test --dart-define=API_URL=http://10.0.2.2:3000
// Les captures sont prises côté hôte (adb screencap), y compris la carte MapLibre (vue native).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;

/// Repère lu par le script CI (adb run-as) pour nommer les captures.
/// Les print() d'un testWidgets sont captés par le framework de test et n'arrivent pas dans logcat :
/// on écrit donc l'étape dans le dossier privé de l'app.
void step(String name) {
  debugPrint('E2E_STEP $name');
  try {
    Directory('/data/user/0/app.unlimited.unlimited/cache').createSync(recursive: true);
    File('/data/user/0/app.unlimited.unlimited/cache/e2e_step').writeAsStringSync(name, flush: true);
  } catch (_) {}
}

Future<void> waitFor(WidgetTester tester, Finder f, {Duration timeout = const Duration(seconds: 30)}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (f.evaluate().isNotEmpty) return;
  }
  throw TestFailure('Introuvable après ${timeout.inSeconds} s : $f');
}

/// Marque la fin d'un écran : les captures prises ensuite (pendant l'action suivante) sont ignorées.
void transition() => step('transition');

Future<void> hold(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds * 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('parcours : connexion → accueil → plan → Explorer (liste, carte) → planning → profil', (tester) async {
    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    step('01-connexion');
    await hold(tester, 4);

    transition();
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), 'demo@unlimited.app');
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), 'DemoUnlimited2026');
    await tester.tap(find.text('Se connecter'));
    await waitFor(tester, find.text('Accueil'));
    step('02-accueil');
    await hold(tester, 4);

    transition();
    await tester.enterText(find.widgetWithText(TextField, 'Votre envie'), 'Je veux aller à un concert samedi soir avec mes amis');
    await tester.tap(find.byTooltip('Créer le plan'));
    // « Les 8 étapes » est plus bas dans une liste paresseuse : on attend le titre puis le lieu retenu.
    await waitFor(tester, find.text('Votre plan'));
    await waitFor(tester, find.textContaining('Station Lumière'));
    step('03-plan');
    await hold(tester, 4);
    transition();
    await tester.scrollUntilVisible(find.text('Les 8 étapes'), 300, scrollable: find.byType(Scrollable).first);
    step('03b-plan-etapes');
    await hold(tester, 4);
    transition();
    // Retour système Android (comme le bouton retour du téléphone).
    await tester.binding.handlePopRoute();
    await hold(tester, 1);

    await tester.tap(find.text('Explorer'));
    await waitFor(tester, find.text('Liste'));
    await hold(tester, 3);
    step('04-explorer-liste');
    await hold(tester, 4);

    transition();
    await tester.tap(find.text('Carte'));
    await hold(tester, 2);
    step('05-explorer-carte');
    // Laisse le temps aux tuiles OpenFreeMap de se charger avant les captures.
    await hold(tester, 12);

    transition();
    await tester.tap(find.text('Planning'));
    await hold(tester, 3);
    step('06-planning');
    await hold(tester, 4);

    transition();
    await tester.tap(find.text('Profil'));
    await hold(tester, 3);
    step('07-profil');
    await hold(tester, 4);
    transition();
    step('fin');
  });
}
