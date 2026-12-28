// F14 « Retours de terrain et sorties réutilisables » sur émulateur, avec l'API réelle et des lieux fictifs.
// Bilan privé en trois appuis, signalement relu puis refusé, publié, contredit par une autre personne,
// marge acceptée, sortie refaite et modèle. Captures f1401 à f1408.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _password = 'TestUnlimited2026';
String _two(int n) => '$n'.padLeft(2, '0');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('bilan, signalement, avis contraire, marge et sortie refaite', (tester) async {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    Future<String> account(String name) async => (await testApi('POST', '/auth/register', expected: 201, body: {'email': '$name-$stamp@test.invalid', 'password': _password, 'displayName': name, 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    final token = await account('bilan'), other = await account('temoin');
    // Fuseau où il est midi : la sortie reste le jour même, même si le parcours tourne la nuit.
    final (:zone, :offset) = zoneAround(12);
    await testApi('PATCH', '/me/profile', token: token, body: {
      'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'],
      'city': 'Paris', 'timeZone': zone, 'mobilityModes': ['electric_wheelchair'], 'transportPrefs': ['taxi'],
      'sensitive': {'accessNeeds': ['step_free_entrance']}, 'onboardingCompleted': true,
    });
    final place = ((await testApi('GET', '/places?q=Lucioles', token: token))['items'] as List).first as Map;
    final placeId = place['id'] as String;

    // Trois sorties du jour : deux terminées avec leur bilan, la troisième en cours.
    await testApi('PUT', '/outing-reviews/settings', token: token, body: {'marginConsent': true});
    final start = DateTime.now().toUtc().add(offset + const Duration(minutes: 75)), leave = start.add(const Duration(hours: 2));
    for (final extra in [8, 12, null]) {
      final input = {
        'placeId': placeId,
        'date': '${start.year}-${_two(start.month)}-${_two(start.day)}',
        'startTime': '${_two(start.hour)}:${_two(start.minute)}',
        'door': {'tripMinutes': 20, 'settleMinutes': 10, 'leaveAt': '${_two(leave.hour)}:${_two(leave.minute)}'},
      };
      final proposal = ((await testApi('POST', '/planner/outing-checks', token: token, body: input))['proposals'] as List).first as Map;
      final planId = (await testApi('POST', '/planner/outing-checks/save', token: token, expected: 201, body: {...input, 'proposalId': proposal['id']}))['id'] as String;
      await testApi('POST', '/planner/plans/$planId/confirm', token: token, body: {'acknowledgeWarnings': true});
      final session = await testApi('POST', '/outing-sessions', token: token, expected: 201, body: {'planId': planId});
      // La troisième se termine dans l'app.
      if (extra == null) break;
      await testApi('POST', '/outing-sessions/${session['id']}/end', token: token);
      await testApi('PUT', '/outing-reviews/$planId', token: token, body: {'worked': ['place'], 'extraMinutes': extra});
    }
    Future<List<Map<String, dynamic>>> mine() async => [for (final r in (await testApi('GET', '/places/reports/mine', token: token))['items'] as List) (r as Map).cast()];
    Future<int> plans() async => ((await testApi('GET', '/planner/plans', token: token))['items'] as List).length;
    final before = await plans();

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), 'bilan-$stamp@test.invalid');
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), _password);
    await tester.tap(find.text('Se connecter'));

    Future<void> tap(String key) async {
      await waitFor(tester, find.byKey(Key(key), skipOffstage: false));
      await reveal(tester, find.byKey(Key(key)));
      await tester.tap(find.byKey(Key(key)));
      await hold(tester, 1);
    }

    // 1. La sortie se termine, le bilan est proposé ; trois appuis suffisent.
    await waitFor(tester, find.byKey(const Key('resume-outing')));
    await hold(tester, 2);
    await tap('resume-outing');
    await waitFor(tester, find.byKey(const Key('current-step')));
    await reveal(tester, find.byKey(const Key('end-outing')));
    await tester.tap(find.byKey(const Key('end-outing')));
    await hold(tester, 1);
    await tester.tap(find.widgetWithText(FilledButton, 'Terminer'));
    await waitFor(tester, find.byKey(const Key('outing-review')));
    await shot(tester, 'f1401-sortie-terminee');
    await tester.tap(find.byKey(const Key('outing-review')));
    await tap('worked-place');
    await tap('obstacle-access');
    await tap('extra-10');
    await waitFor(tester, find.text('Gardé. Vous seul·e pouvez le lire.', skipOffstage: false));
    await shot(tester, 'f1402-bilan');
    expect(await mine(), isEmpty);

    // 2. Signaler : relire, refuser, puis publier la version relue.
    Future<void> compose() async {
      await tap('report-info');
      await tap('type-ELEVATOR_OUT_OF_ORDER');
      await tap('zone-INSIDE');
      await reveal(tester, find.byKey(const Key('report-text')));
      await typeIn(tester, find.byKey(const Key('report-text')), 'Ascenseur arrêté. Je viens tous les mardis à 9h15.');
      FocusManager.instance.primaryFocus?.unfocus();
      await hold(tester, 1);
      await tester.tap(find.byKey(const Key('preview-report')));
      await waitFor(tester, find.byKey(const Key('report-preview')));
      await hold(tester, 1);
    }

    await compose();
    expect(find.text('« Ascenseur arrêté. »'), findsOneWidget);
    await shot(tester, 'f1403-relire');
    await tester.tap(find.byKey(const Key('dont-publish')));
    await hold(tester, 2);
    expect(await mine(), isEmpty);
    await compose();
    await tester.tap(find.byKey(const Key('publish-report')));
    await hold(tester, 2);
    final report = (await mine()).single;

    // 3. Une autre personne, un autre avis : les deux sont montrés, à vérifier.
    await testApi('PUT', '/places/reports/${report['id']}/denial', token: other, body: const {}, expected: 204);
    Future<void> open(String route) async => unawaited(GoRouter.of(tester.element(find.byType(Scaffold).last)).push(route));
    await open('/places/$placeId');
    await waitFor(tester, find.text(place['name'] as String));
    await reveal(tester, find.textContaining('Une autre personne ne l’a pas vu'));
    await shot(tester, 'f1404-avis-contraires');
    await back(tester);

    // 4. La marge : trois réponses, une proposition expliquée, jamais appliquée seule.
    await open('/bilans');
    await waitFor(tester, find.byKey(const Key('margin')));
    expect(find.text('Aucune marge appliquée'), findsOneWidget);
    await reveal(tester, find.byKey(const Key('accept-margin')));
    await shot(tester, 'f1405-marge');
    await tap('accept-margin');
    await waitFor(tester, find.text('Marge appliquée : 15 min'));
    await back(tester);

    // 5. Refaire : tout est vérifié de nouveau, rien n'est gardé sans appui.
    await tap('redo-outing');
    await waitFor(tester, find.byKey(const Key('choose-day')));
    await shot(tester, 'f1406-refaire');
    await tester.tap(find.byKey(const Key('keep-template')));
    await waitFor(tester, find.byKey(const Key('template-name')));
    await typeIn(tester, find.byKey(const Key('template-name')), 'Mon samedi');
    await hold(tester, 1);
    await tester.tap(find.text('Garder'));
    await hold(tester, 2);
    await tester.tap(find.byKey(const Key('choose-day')));
    await waitFor(tester, find.byKey(const Key('reused-from')));
    await tester.tap(find.byKey(const Key('run-check')));
    await waitGone(tester, find.byKey(const Key('run-check')));
    await hold(tester, 2);
    await reveal(tester, find.byKey(const Key('margin-applied')));
    await shot(tester, 'f1407-nouvelle-verification');
    expect(await plans(), before);

    await open('/modeles');
    await waitFor(tester, find.text('Mon samedi'));
    await shot(tester, 'f1408-modeles');
    await testApi('DELETE', '/places/reports/${report['id']}', token: token, expected: 204);
    result('F14 : bilan, signalement refusé puis publié, avis contraire, marge et modèle vérifiés');
  });
}
