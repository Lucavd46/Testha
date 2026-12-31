// F24 « Faire une demande d'aide avec très peu de gestes » sur émulateur, avec l'API réelle : phrase favorite réglée à l'écran,
// puis réseau et position coupés, phrase affichée en un appui depuis l'accueil, message préparé puis abandonné.
// Phrases et proche fictifs. Captures f2401 à f2407. Le script hôte coupe le réseau et la position.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('une phrase en un appui sans réseau, puis un message préparé et abandonné', (tester) async {
    final email = 'phrase-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Paris', 'mobilityModes': ['electric_wheelchair'], 'onboardingCompleted': true});
    await testApi('POST', '/life/helpers', token: token, expected: 201, body: {'name': 'Proche Fictif', 'role': 'OTHER', 'phone': '+33 1 99 00 00 02'});
    void check(bool ok, String why) => ok ? null : throw TestFailure(why);

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, (token: token, pid: '', email: email));
    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 1);
    }

    // 1. Accueil jamais réglé : le panneau, puis la phrase choisie pour l'accueil.
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/home');
    await waitFor(tester, find.byKey(const Key('say-open'), skipOffstage: false));
    await tap(find.byKey(const Key('say-open')));
    await waitFor(tester, find.byKey(const Key('say-door')));
    await shot(tester, 'f2401-demander-de-l-aide');
    await tester.tap(find.byKey(const Key('say-manage')));
    await waitFor(tester, find.byKey(const Key('home-door')));
    await tester.tap(find.byKey(const Key('home-door')));
    await waitFor(tester, find.textContaining('sauvegardées dans votre compte'));
    await shot(tester, 'f2402-mes-phrases');
    final saved = ((await testApi('GET', '/phrases', token: token))['board'] as Map)['phrases'] as List;
    check((saved.first as Map)['home'] == true, 'Choix non sauvegardé');
    // Les proches sont lus une fois avec le réseau.
    await back(tester);
    await waitFor(tester, find.byKey(const Key('open-reach'), skipOffstage: false));
    await tap(find.byKey(const Key('open-reach')));
    await waitFor(tester, find.byKey(const Key('to-Proche Fictif')));
    await back(tester);
    await back(tester);
    await waitFor(tester, find.byKey(const Key('say-home-door'), skipOffstage: false));
    await reveal(tester, find.byKey(const Key('say-home-door')), delta: -200);
    await shot(tester, 'f2403-accueil-regle');

    // 2. Réseau et position coupés : un seul appui.
    if (Platform.isAndroid) {
      await positionOff(tester);
      await network(tester, on: false);
    }
    await tester.tap(find.byKey(const Key('say-home-door')));
    await waitFor(tester, find.byKey(const Key('say-text')));
    // Fin de l'animation : l'accueil n'est plus visible derrière.
    await waitGone(tester, find.byKey(const Key('say-home-door')));
    check(find.text('Pouvez-vous ouvrir la porte ?').evaluate().length == 1, 'La phrase doit être seule à l’écran');
    await shot(tester, 'f2404-phrase-en-grand');
    // Avec ou sans voix française sur cet appareil, l'écran reste utilisable.
    await tester.tap(find.byKey(const Key('say-speak')));
    await hold(tester, 4);
    await tester.tap(find.byKey(const Key('say-stop')));
    await shot(tester, 'f2405-apres-lecture');
    step(find.byKey(const Key('voice-missing')).evaluate().isEmpty ? 'voix-presente' : 'voix-absente');
    await tester.tap(find.byKey(const Key('say-close')));
    await waitFor(tester, find.byKey(const Key('say-open'), skipOffstage: false));

    // 3. Un message à un proche, sans position, puis retour : rien n'est créé.
    await tap(find.byKey(const Key('say-open')));
    await waitFor(tester, find.byKey(const Key('open-reach'), skipOffstage: false));
    await tap(find.byKey(const Key('open-reach')));
    await waitFor(tester, find.byKey(const Key('to-Proche Fictif')));
    await tester.tap(find.byKey(const Key('to-Proche Fictif')));
    if (Platform.isAndroid) {
      await tap(find.byKey(const Key('fix-add')));
      await waitFor(tester, find.byKey(const Key('no-fix')));
      await shot(tester, 'f2406-sans-position');
    }
    await reveal(tester, find.byKey(const Key('reach-where')));
    await typeIn(tester, find.byKey(const Key('reach-where')), 'Devant la mairie fictive');
    await reveal(tester, find.textContaining('Pour Proche Fictif'));
    await shot(tester, 'f2407-apercu-du-message');
    await back(tester);
    await waitFor(tester, find.byKey(const Key('say-door'), skipOffstage: false));
    if (Platform.isAndroid) await network(tester, on: true);
    result('F24 : phrase favorite affichée en un appui sans réseau, message relu puis abandonné sans envoi');
  });
}
