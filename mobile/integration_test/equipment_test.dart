// F23 « Retrouver ses équipements et anticiper une panne » sur émulateur, avec l'API réelle : deux équipements de largeurs
// différentes, une porte devient incompatible, plan passé inchangé, prise supposée non comptée, fiche de panne.
// Équipements, prestataire et prise entièrement fictifs ; lieu de démonstration. Captures f2301 à f2308.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('changer d’équipement après aperçu, préparer la sortie, puis la panne', (tester) async {
    final email = 'equipement-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Paris', 'mobilityModes': ['manual_wheelchair'], 'transportPrefs': ['adapted_transport'], 'sensitive': {'accessNeeds': ['step_free_entrance'], 'minDoorWidthCm': 70}, 'onboardingCompleted': true});
    final place = ((await testApi('GET', '/places?q=Lucioles', token: token))['items'] as List).first as Map;
    String day(int n) => DateTime.now().add(Duration(days: n)).toIso8601String().substring(0, 10);
    void check(bool ok, String why) => ok ? null : throw TestFailure(why);

    // Un plan à venir, avec une porte de 75 cm notée par la personne, et le fauteuil léger déjà utilisé.
    final ask = {'placeId': place['id'], 'date': day(9), 'startTime': '20:00', 'door': {'leaveAt': '22:00', 'tripMinutes': 20}};
    final proposal = ((await testApi('POST', '/planner/outing-checks', token: token, body: ask))['proposals'] as List).first as Map;
    final saved = await testApi('POST', '/planner/outing-checks/save', token: token, expected: 201, body: {...ask, 'proposalId': proposal['id']});
    final planId = ((saved['plan'] ?? saved) as Map)['id'] as String;
    await testApi('POST', '/planner/plans/$planId/answers', token: token, expected: 201, body: {'topic': 'door_width', 'value': '75'});
    Future<Map<String, dynamic>> gear() => testApi('GET', '/equipment', token: token);
    Future<void> change(Map<String, Object?> op) async => testApi('POST', '/equipment/changes', token: token, body: {'version': (await gear())['version'], 'change': op});
    await change({'op': 'item', 'item': {'kind': 'manual_wheelchair', 'name': 'Léger fictif', 'widthCm': 62, 'passageCm': 70}});
    final light = ((await gear())['items'] as List).single['id'] as String;
    final seen = await testApi('GET', '/equipment/preview?id=$light', token: token);
    await testApi('POST', '/equipment/switch', token: token, body: {'version': seen['version'], 'id': light, 'token': seen['token']});

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, (token: token, pid: '', email: email));
    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 1);
    }

    // 1. Depuis le profil, un deuxième équipement plus large.
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/profile');
    await waitFor(tester, find.text('Mes équipements', skipOffstage: false));
    await tap(find.text('Mes équipements'));
    await waitFor(tester, find.byKey(Key('item-$light')));
    await shot(tester, 'f2301-mes-equipements');
    await tester.tap(find.byKey(const Key('equipment-add')));
    await waitFor(tester, find.byKey(const Key('field-name')));
    for (final (k, v) in [('name', 'Large fictif'), ('passageCm', '80'), ('rangeKm', '12'), ('pName', 'Atelier Fictif'), ('pPhone', '+33 1 99 00 00 01')]) {
      await reveal(tester, find.byKey(Key('field-$k')));
      await typeIn(tester, find.byKey(Key('field-$k')), v);
    }
    await shot(tester, 'f2302-nouvel-equipement');
    await tester.tap(find.byKey(const Key('item-save')));
    await waitGone(tester, find.byKey(const Key('item-save')));
    final large = ((await gear())['items'] as List).cast<Map>().firstWhere((i) => i['name'] == 'Large fictif')['id'] as String;

    // 2. L'aperçu : la porte ne convient plus. Rien n'est changé avant le choix.
    await waitFor(tester, find.byKey(Key('use-$large'), skipOffstage: false));
    await tap(find.byKey(Key('use-$large')));
    await waitFor(tester, find.text('80 cm, au lieu de 70 cm'));
    await shot(tester, 'f2303-apercu-criteres');
    await reveal(tester, find.byKey(Key('effect-$planId')));
    await shot(tester, 'f2304-apercu-plans');
    check(((await testApi('GET', '/me/profile', token: token))['sensitive'] as Map)['minDoorWidthCm'] == 70, 'Critère changé avant le choix');
    await tester.tap(find.byKey(const Key('equipment-use')));
    await waitGone(tester, find.byKey(const Key('equipment-use')));
    check(((await testApi('GET', '/me/profile', token: token))['sensitive'] as Map)['minDoorWidthCm'] == 80, 'Critère non changé après le choix');
    final plan = await testApi('GET', '/planner/plans/$planId', token: token);
    check((plan['content'] as Map)['feasibility'] == 'blocked', 'Plan à venir non réévalué');

    // 3. Préparer la sortie : distance manquante, prise supposée.
    GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/plans/$planId');
    await waitFor(tester, find.textContaining('Plan incomplet', skipOffstage: false));
    await tap(find.byKey(const Key('plan-equipment')));
    await waitFor(tester, find.textContaining('Distance incomplète'));
    await shot(tester, 'f2305-distance-incomplete');
    await tap(find.byKey(const Key('charge-add')));
    await waitFor(tester, find.byKey(const Key('charge-label')));
    await typeIn(tester, find.byKey(const Key('charge-label')), 'Prise du hall');
    await tap(find.text('Accepté'));
    await tap(find.text('Compatible'));
    await tap(find.byKey(const Key('sheet-save')));
    await waitGone(tester, find.byKey(const Key('sheet-save')));
    await reveal(tester, find.text('Prise du hall'));
    check(find.text('Aucune recharge documentée sur place').evaluate().isNotEmpty, 'Une prise supposée compte comme une recharge');
    await shot(tester, 'f2306-prise-supposee');

    // 4. Panne : le prestataire, et une fiche sans le lieu.
    await tap(find.text('En cas de panne'));
    await waitFor(tester, find.text('Atelier Fictif'));
    await shot(tester, 'f2307-panne-appeler');
    await reveal(tester, find.byKey(const Key('breakdown-copy')));
    await shot(tester, 'f2308-panne-fiche');
    final card = (await testApi('GET', '/equipment/breakdown?planId=$planId', token: token))['card'];
    check(!jsonEncode((card as List).where((l) => (l as Map)['on'] == true).toList()).contains('Lucioles'), 'Le lieu est coché sans choix');
    result('F23 : changement relu avant d’être appliqué, porte devenue incompatible, prise supposée écartée');
  });
}
