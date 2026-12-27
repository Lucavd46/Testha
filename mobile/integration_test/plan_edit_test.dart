// F13 « Un Copilot qui modifie le plan avec précision » sur émulateur, avec l'API réelle et des lieux fictifs.
// Les cinq demandes en chaîne, une modification concurrente, le recalcul puis l'application. Captures f1301 à f1308.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _password = 'TestUnlimited2026';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('cinq demandes, plan changé ailleurs, recalcul et application', (tester) async {
    await initializeDateFormatting('fr_FR');
    final now = DateTime.now();
    String day(int n) => DateFormat('EEEE', 'fr_FR').format(now.add(Duration(days: n)));
    final email = 'copilot-${now.microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Paris', 'mobilityModes': ['electric_wheelchair'], 'transportPrefs': ['taxi'], 'sensitive': {'accessNeeds': ['step_free_entrance']}, 'onboardingCompleted': true});
    final plan = await testApi('POST', '/planner/plans', token: token, expected: 201, body: {'intent': 'Un restaurant ${day(3)} à 19h30'});
    final id = plan['id'] as String;
    final path = '/planner/plans/$id/edit';
    Future<List<Object?>> steps() async => (((await testApi('GET', path, token: token))['edit'] as Map?)?['steps'] as List?) ?? const [];

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), email);
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), _password);
    await tester.tap(find.text('Se connecter'));
    await waitFor(tester, find.text('Accueil'));
    await hold(tester, 2);

    // 1. Du plan au formulaire, puis au Copilot, qui sait de quel plan on parle.
    unawaited(GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/plans/$id'));
    await waitFor(tester, find.text('Votre plan'));
    await hold(tester, 1);
    await reveal(tester, find.byKey(const Key('plan-edit')));
    await tester.tap(find.byKey(const Key('plan-edit')));
    await waitFor(tester, find.byKey(const Key('edit-day')));
    await shot(tester, 'f1301-modifier');
    await reveal(tester, find.byKey(const Key('edit-copilot')));
    await tester.tap(find.byKey(const Key('edit-copilot')));
    await waitFor(tester, find.byKey(const Key('about-plan')));
    await hold(tester, 1);
    await shot(tester, 'f1302-copilot-plan');

    // 2. Les cinq demandes en chaîne.
    Future<void> say(String text) async {
      final field = find.byType(TextField).last;
      // Comme une personne : toucher le champ, attendre le clavier, écrire. Le clavier d'Android peut rendre un
      // texte vide s'il s'ouvre pendant l'écriture (vu en CI : le deuxième message n'est jamais parti).
      for (var i = 0; i < 3 && tester.widget<TextField>(field).controller!.text != text; i++) {
        await tester.tap(field);
        await hold(tester, 2);
        await tester.enterText(field, text);
        await hold(tester, 1);
      }
      expect(tester.widget<TextField>(field).controller!.text, text, reason: 'texte écrit dans le Copilot');
      FocusManager.instance.primaryFocus?.unfocus();
      await hold(tester, 1);
      await tester.tap(find.byTooltip('Envoyer'));
      await waitGone(tester, find.bySemanticsLabel('Le Copilot réfléchit'));
      await hold(tester, 3);
    }

    await say('Même sortie ${day(2)}');
    expect(await steps(), hasLength(1));
    await shot(tester, 'f1303-autre-jour');
    await say('Garde la salle');
    await say('Ajoute deux amis');
    await say('Et si je pars 20 minutes plus tôt ?');
    expect(await steps(), hasLength(4));
    await shot(tester, 'f1304-depart');
    await say('Annule juste ce changement');
    expect(await steps(), hasLength(3));
    await shot(tester, 'f1305-annule');
    // Rien n'a bougé : ni le plan, ni le planning.
    expect((await testApi('GET', '/planner/plans/$id', token: token))['date'], plan['date']);

    // 3. L'aperçu est retrouvé dans le formulaire.
    final open = find.text('Ouvrir l’aperçu').last;
    await reveal(tester, open);
    await tester.tap(open);
    await waitFor(tester, find.byKey(const Key('edit-preview')));
    await hold(tester, 1);
    await shot(tester, 'f1306-apercu');

    // 4. Le plan change ailleurs pendant la lecture : refusé, recalculé, relu, puis appliqué.
    await testApi('POST', '/planner/plans/$id/replan', token: token, body: {'placeId': (((plan['content'] as Map)['alternatives'] as List).first as Map)['placeId']});
    await tester.tap(find.byKey(const Key('edit-apply')));
    await waitFor(tester, find.byKey(const Key('edit-stale')));
    await shot(tester, 'f1307-a-recalculer');
    await tester.tap(find.byKey(const Key('edit-rebase')));
    await waitFor(tester, find.byKey(const Key('edit-apply')));
    await hold(tester, 1);
    await tester.tap(find.byKey(const Key('edit-apply')));
    await waitFor(tester, find.byKey(const Key('edit-done')));
    await shot(tester, 'f1308-applique');
    final after = await testApi('GET', '/planner/plans/$id', token: token);
    expect(after['locks'], ['place']);
    expect((((after['content'] as Map)['adjustments']) as Map)['friends'], 2);
    expect(DateTime.parse(after['date'] as String), DateTime.parse(plan['date'] as String).subtract(const Duration(days: 1)));
    step('fin');
  });
}
