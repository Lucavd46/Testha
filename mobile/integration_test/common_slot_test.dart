// F17 « Quand est-ce qu'on peut tous sortir ? » sur émulateur : Ana à l'écran, Ben et Cléo par de vrais appels à l'API.
// Une réponse manque, une plage passe minuit, un membre part, puis le créneau est choisi. Comptes fictifs, captures f1701 à f1707.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'package:unlimited/router.dart';
import 'support.dart';

const _secret = 'Rendez-vous que personne ne doit lire';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('créneau commun : trois comptes, une réponse absente', (tester) async {
    final ana = await joinTogether('Ana'), ben = await joinTogether('Ben'), cleo = await joinTogether('Cleo');
    final group = (await testApi('POST', '/together/groups', token: ana.token, body: {'clientId': '00000000-0000-4000-8000-${(DateTime.now().millisecondsSinceEpoch % 1000000000000).toString().padLeft(12, '0')}', 'name': 'Sorties du samedi'}))['id'] as String;
    final g = '/together/groups/$group';
    for (final m in [ben, cleo]) {
      await befriend(ana, m);
      await testApi('POST', '$g/invitations', token: ana.token, expected: 204, body: {'profileId': m.pid});
      await testApi('POST', '$g/accept', token: m.token, expected: 204);
    }
    // Demain de 14 h à 16 h, un événement privé dans le planning d'Ana.
    final now = DateTime.now(), tomorrow = DateTime(now.year, now.month, now.day + 1, 14);
    await testApi('POST', '/calendar', token: ana.token, expected: 201, body: {'title': _secret, 'category': 'PERSONAL', 'startAt': tomorrow.toUtc().toIso8601String(), 'endAt': tomorrow.add(const Duration(hours: 2)).toUtc().toIso8601String()});

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, ana);
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first)).read(routerProvider).push(g);
    await hold(tester, 3);

    // 1. Demander au groupe.
    await reveal(tester, find.byKey(const Key('new-consult')));
    await tester.tap(find.byKey(const Key('new-consult')));
    await waitFor(tester, find.text('Demander au groupe'));
    await typeIn(tester, find.widgetWithText(TextField, 'Activité'), 'Un verre ensemble');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    await shot(tester, 'f1701-demande');
    await tester.tap(find.text('Demander au groupe'));
    await waitFor(tester, find.byKey(const Key('consult-state')));
    final id = (((await testApi('GET', '$g/consults', token: ana.token))['items'] as List).single as Map)['id'] as String;
    Future<Map<String, dynamic>> read(TestAccount u) => testApi('GET', '$g/consults/$id', token: u.token);

    // 2. Mes heures libres, d'après mon planning, calculées sur l'appareil.
    await reveal(tester, find.byKey(const Key('consult-answer')));
    await tester.tap(find.byKey(const Key('consult-answer')));
    await waitFor(tester, find.byKey(const Key('from-planning')));
    await hold(tester, 1);
    await reveal(tester, find.byKey(const Key('from-planning')));
    await tester.tap(find.byKey(const Key('from-planning')));
    await waitFor(tester, find.byKey(const Key('ranges-note')));
    // Puis demain soir jusqu'à 2 h, à la main.
    final iso = '${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}';
    await reveal(tester, find.byKey(Key('add-$iso')));
    await tester.tap(find.byKey(Key('add-$iso')));
    await waitFor(tester, find.text('Soirée et nuit'));
    await tester.tap(find.text('Soirée et nuit'));
    await hold(tester, 2);
    await shot(tester, 'f1702-mes-heures');
    await tester.tap(find.text('Voir l’aperçu'));
    await waitFor(tester, find.text('Ce que voit le groupe'));
    await shot(tester, 'f1703-apercu');
    expect((await read(ana))['mine'], isNull);
    await reveal(tester, find.byKey(const Key('send-ranges')));
    await tester.tap(find.byKey(const Key('send-ranges')));
    await waitFor(tester, find.byKey(const Key('consult-state')));

    // 3. Ben n'est libre que demain, de 22 h à 2 h. Cléo ne répond pas.
    await testApi('PUT', '$g/consults/$id/answer', token: ben.token, expected: 204, body: {'ranges': [{'date': iso, 'from': '22:00', 'to': '02:00'}], 'travelMin': 15});
    await tester.tap(find.byTooltip('Actualiser les réponses'));
    await waitFor(tester, find.text('1 réponse attendue'));
    await waitFor(tester, find.textContaining('le lendemain'));
    await shot(tester, 'f1704-reponse-attendue');
    final seen = jsonEncode([await read(ben), await testApi('GET', g, token: ben.token), await testApi('GET', '/together/activity', token: ben.token)]);
    expect(seen.contains(_secret), isFalse);
    expect(jsonEncode(await read(cleo)).contains('"ranges"'), isFalse);

    // 4. Cléo quitte le groupe : le calcul suit.
    await testApi('DELETE', '$g/membership', token: cleo.token, expected: 204);
    await tester.tap(find.byTooltip('Actualiser les réponses'));
    await waitFor(tester, find.text('Tout le monde a répondu'));
    await reveal(tester, find.byKey(const Key('confirm-0')));
    await shot(tester, 'f1705-creneau-commun');

    // 5. Choisir : les réponses sont relues, puis la sortie est créée.
    await tester.tap(find.byKey(const Key('confirm-0')));
    await waitFor(tester, find.byKey(const Key('consult-place')));
    await typeIn(tester, find.byKey(const Key('consult-place')), 'Café du centre');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    await shot(tester, 'f1706-lieu');
    await reveal(tester, find.byKey(const Key('consult-create')));
    await tester.tap(find.byKey(const Key('consult-create')));
    await waitFor(tester, find.text('Café du centre'));
    await hold(tester, 3);
    await shot(tester, 'f1707-sortie');
    final end = await read(ben);
    expect([end['status'], end['mine'], end['proposals']], ['CHOSEN', null, isEmpty]);
    result('F17 : trois comptes, réponse absente, plage après minuit, départ d’un membre et créneau choisi');
  });
}
