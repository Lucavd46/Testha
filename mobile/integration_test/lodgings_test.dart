// F20 « Vérifier une chambre avant de la réserver » sur émulateur, avec l'API réelle : hôtel de démonstration,
// deux chambres, un ascenseur commun, une seule largeur de salle d'eau, changement de chambre, mesure contradictoire.
// Hôtel, chambres et mesures entièrement fictifs. Captures f2001 à f2008.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('comparer deux chambres, en changer, garder l’ascenseur', (tester) async {
    final email = 'chambre-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {
      'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'],
      'city': 'Paris', 'mobilityModes': ['electric_wheelchair'], 'sensitive': {'minDoorWidthCm': 80, 'maxStepCm': 2}, 'onboardingCompleted': true,
    });
    final hotel = ((await testApi('GET', '/places?q=Horizon', token: token))['items'] as List).cast<Map>().firstWhere((p) => p['category'] == 'HOTEL');

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, (token: token, pid: '', email: email));

    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 1);
    }

    Future<void> addRoom(String name) async {
      await waitFor(tester, find.byKey(const Key('room-add')).hitTestable());
      await tester.tap(find.byKey(const Key('room-add')));
      await waitFor(tester, find.byKey(const Key('sheet-text')));
      await typeIn(tester, find.byKey(const Key('sheet-text')), name);
      await tester.tap(find.byKey(const Key('sheet-ok')));
      await waitGone(tester, find.byKey(const Key('sheet-text')));
      await waitFor(tester, find.text('Chambre $name'));
    }

    /// Fiche enregistrée sur le serveur : l'écran ne suffit pas à prouver l'enregistrement.
    Future<Map<String, dynamic>> saved() async {
      final id = (((await testApi('GET', '/lodgings', token: token))['items'] as List).single as Map)['id'];
      return testApi('GET', '/lodgings/$id', token: token);
    }

    Map cell(Map<String, dynamic> l, String key, [String? room]) {
      final cells = ((l['rows'] as List).cast<Map>().firstWhere((r) => r['key'] == key))['cells'] as Map;
      return cells[room == null ? 'building' : (l['rooms'] as List).cast<Map>().firstWhere((r) => r['label'] == room)['id']] as Map;
    }

    // 1. Depuis la fiche de l'hôtel.
    GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/places/${hotel['id']}');
    await waitFor(tester, find.text('Vérifier une chambre', skipOffstage: false));
    await reveal(tester, find.text('Vérifier une chambre'));
    await shot(tester, 'f2001-fiche-hotel');
    await tester.tap(find.text('Vérifier une chambre'));
    await waitFor(tester, find.byKey(const Key('lodging-new')).hitTestable());
    await tester.tap(find.byKey(const Key('lodging-new')));
    await addRoom('12');
    await addRoom('14');
    await shot(tester, 'f2002-deux-chambres');

    // La fiche Explorer de cet hôtel n'a pas de date : l'ascenseur reste inconnu tant que l'hôtel n'a pas répondu.
    await tap(find.byKey(const Key('row-lift')));
    await waitFor(tester, find.byKey(const Key('fact-add')));
    await tap(find.byKey(const Key('fact-add')));
    await waitFor(tester, find.byKey(const Key('sheet-save'), skipOffstage: false));
    await tap(find.text('Oui'));
    await tap(find.byKey(const Key('sheet-save')));
    await waitFor(tester, find.byKey(const Key('fact-add')));
    await back(tester);
    await waitGone(tester, find.byKey(const Key('fact-add')));

    // 2. Une largeur de salle d'eau, en millimètres ; d'abord avec la mauvaise unité.
    await tap(find.byKey(const Key('row-bath_width')));
    await waitFor(tester, find.byKey(const Key('fact-add')));
    await tap(find.byKey(const Key('fact-add')));
    await waitFor(tester, find.byKey(const Key('measure')));
    await typeIn(tester, find.byKey(const Key('measure')), '825');
    await tap(find.byKey(const Key('sheet-save')));
    await waitFor(tester, find.byKey(const Key('sheet-error')));
    await shot(tester, 'f2003-unite-a-verifier');
    await tap(find.text('Millimètres'), delta: -200);
    await tap(find.byKey(const Key('sheet-save')));
    await waitFor(tester, find.byKey(const Key('fact-add')));
    await shot(tester, 'f2004-mesure-et-source');
    await back(tester);
    await waitGone(tester, find.byKey(const Key('fact-add')));
    var l = await saved();
    if (cell(l, 'bath_width', '12')['state'] != 'ok' || cell(l, 'bath_width', '14')['state'] != 'unknown') throw TestFailure('Mesure mal rangée : $l');
    await reveal(tester, find.byKey(const Key('row-bath_width')));
    await shot(tester, 'f2005-ligne-par-ligne');

    // 3. Chambre 12 retenue et relue, puis l'hôtel donne la 14 : l'ascenseur reste, la salle d'eau est à revoir.
    String id(String room) => (l['rooms'] as List).cast<Map>().firstWhere((r) => r['label'] == room)['id'] as String;
    final r12 = id('12'), r14 = id('14');
    await tap(find.byKey(Key('choose-$r12')), delta: -200);
    await waitFor(tester, find.byKey(const Key('review-done'), skipOffstage: false));
    await tap(find.byKey(const Key('review-done')), delta: -200);
    await waitGone(tester, find.byKey(const Key('review-done')));
    await tap(find.byKey(Key('choose-$r14')));
    await waitFor(tester, find.byKey(const Key('review-needed'), skipOffstage: false));
    await reveal(tester, find.byKey(const Key('review-needed')), delta: -200);
    await shot(tester, 'f2006-chambre-changee');
    l = await saved();
    if (l['review'] != 'to_do' || cell(l, 'lift')['state'] != 'ok' || cell(l, 'bath_width', '14')['state'] != 'unknown' || cell(l, 'bath_width', '12')['state'] != 'ok') throw TestFailure('Changement de chambre mal pris en compte');

    // 4. Une deuxième mesure contredit la première : les deux restent.
    final sent = await testApi('POST', '/lodgings/${l['id']}/changes', token: token, body: {'version': l['version'], 'change': {'op': 'addFact', 'fact': {'key': 'bath_width', 'roomId': r12, 'value': {'value': 76, 'unit': 'cm'}, 'source': 'review'}}});
    if (cell(sent, 'bath_width', '12')['state'] != 'opposed') throw TestFailure('Contradiction non signalée');
    await back(tester);
    await waitFor(tester, find.text('Vérifier une chambre', skipOffstage: false));
    await tap(find.text('Vérifier une chambre'));
    await waitFor(tester, find.byKey(Key('lodging-${l['id']}')));
    await tester.tap(find.byKey(Key('lodging-${l['id']}')));
    await waitFor(tester, find.byKey(const Key('room-add')).hitTestable());
    await tap(find.byKey(const Key('row-bath_width')));
    await waitFor(tester, find.text('Écarter'));
    await shot(tester, 'f2007-mesures-contradictoires');
    await back(tester);
    await waitGone(tester, find.byKey(const Key('fact-add')));
    await reveal(tester, find.byKey(const Key('room-message')));
    await shot(tester, 'f2008-a-demander');
    result('F20 : deux chambres comparées, ascenseur gardé, contradiction signalée');
  });
}
