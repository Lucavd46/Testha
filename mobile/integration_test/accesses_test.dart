// F22 « Relier l'arrêt à la bonne porte » sur émulateur, avec l'API réelle : porte à marches, porte fermée à 22 h,
// porte inconnue, aucun retour à 23 h, sortie documentée ajoutée à l'écran, puis preuve expirée.
// Lieu de démonstration ; portes, arrêts et chemins entièrement fictifs. Captures f2201 à f2207.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('aucun retour à 23 h, une sortie ajoutée, puis sa preuve expire', (tester) async {
    final email = 'porte-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Paris', 'mobilityModes': ['electric_wheelchair'], 'sensitive': {'maxStepCm': 2}, 'onboardingCompleted': true});
    final place = ((await testApi('GET', '/places?q=Lucioles', token: token))['items'] as List).first as Map;
    String day(int n) => DateTime.now().toUtc().add(Duration(days: n)).toIso8601String().substring(0, 10);

    // Trois portes connues, posées par l'API ; la suite se fait à l'écran.
    var a = await testApi('GET', '/accesses/${place['id']}', token: token);
    Future<void> add(Map<String, Object?> op) async => a = await testApi('POST', '/accesses/${place['id']}/changes', token: token, body: {'version': a['version'], 'change': op});
    String door(String label) => (a['doors'] as List).cast<Map>().firstWhere((d) => d['label'] == label)['id'] as String;
    Map<String, Object?> make(String label, {int? steps, Object? hours = const []}) => {'op': 'door', 'door': {'label': label, 'use': 'both', 'hours': hours, 'steps': steps, 'source': 'phone'}};
    await add({'op': 'addStop', 'label': 'Arrêt Fictif'});
    final stop = ((a['stops'] as List).single as Map)['id'] as String;
    await add(make('Entrée A', steps: 6));
    await add(make('Entrée B', steps: 0, hours: [{'days': [1, 2, 3, 4, 5, 6, 7], 'from': '18:00', 'to': '22:00'}]));
    await add(make('Entrée C', hours: null));
    for (final d in ['Entrée A', 'Entrée B']) {
      for (final end in [stop, 'inside']) {
        await add({'op': 'leg', 'doorId': door(d), 'end': end, 'way': 'both', 'source': 'seen', 'sections': [{'text': end == stop ? 'Suivre le trottoir de droite' : 'Prendre le hall', 'minutes': 3, 'stepFree': 'yes', 'landmark': 'Kiosque fictif'}]});
      }
    }

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, (token: token, pid: '', email: email));
    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 1);
    }

    // 1. Depuis la fiche du lieu : l'aller tient, pas le retour.
    GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/places/${place['id']}');
    await waitFor(tester, find.text('Quelle porte prendre', skipOffstage: false));
    await tap(find.text('Quelle porte prendre'));
    await waitFor(tester, find.text('Aller confirmé à 20 h'));
    await waitFor(tester, find.text('Aucun retour confirmé à 23 h', skipOffstage: false));
    await shot(tester, 'f2201-aller-sans-retour');
    await tap(find.text('Voir plus : retour, porte par porte'));
    await waitFor(tester, find.textContaining('Fermée depuis 22 h', skipOffstage: false));
    await reveal(tester, find.textContaining('Fermée depuis 22 h'));
    await shot(tester, 'f2202-porte-par-porte');

    // 2. Une sortie donnée par le lieu.
    await tester.tap(find.byKey(const Key('door-add')));
    await waitFor(tester, find.byKey(const Key('door-label')));
    await typeIn(tester, find.byKey(const Key('door-label')), 'Sortie D');
    await tap(find.text('Sortie seule'));
    await tap(find.text('Aucune'));
    await tap(find.text('Toujours ouverte'));
    await shot(tester, 'f2203-nouvelle-porte');
    await tester.tap(find.byKey(const Key('door-save')));
    await waitGone(tester, find.byKey(const Key('door-save')));
    a = await testApi('GET', '/accesses/${place['id']}', token: token);
    if ((a['back'] as Map)['state'] == 'ok') throw TestFailure('Une porte sans chemin ne confirme pas un retour');

    // 3. Ses deux chemins.
    final d = door('Sortie D');
    await tap(find.byKey(Key('door-$d')));
    for (final (end, text) in [(stop, 'Longer le parc fictif'), ('inside', 'Couloir du rez-de-chaussée')]) {
      await waitFor(tester, find.byKey(Key('path-$end'), skipOffstage: false));
      await tap(find.byKey(Key('path-$end')));
      await waitFor(tester, find.byKey(const Key('part-text-0')));
      await typeIn(tester, find.byKey(const Key('part-text-0')), text);
      await tap(find.text('Sans marche'));
      await typeIn(tester, find.byKey(const Key('part-minutes-0')), '4');
      if (end == stop) await shot(tester, 'f2204-decrire-un-chemin');
      await tester.tap(find.byKey(const Key('path-save')));
      await waitGone(tester, find.byKey(const Key('path-save')));
    }
    await shot(tester, 'f2205-porte-et-chemins');
    await back(tester);
    await reveal(tester, find.text('Retour confirmé à 23 h'), delta: -200);
    await shot(tester, 'f2206-retour-confirme');

    // 4. Six mois et plus : l'information est à redemander, le retour n'est plus confirmé.
    a = await testApi('GET', '/accesses/${place['id']}?date=${day(200)}', token: token);
    if ((a['back'] as Map)['state'] == 'ok') throw TestFailure('Preuve expirée encore comptée');
    a = await testApi('GET', '/accesses/${place['id']}', token: token);
    if ((a['back'] as Map)['state'] != 'ok') throw TestFailure('Retour non enregistré');
    await add({'op': 'door', 'door': {'id': d, 'label': 'Sortie D', 'use': 'out', 'hours': const [], 'steps': 0, 'source': 'phone', 'on': day(-200)}});
    await back(tester);
    await waitFor(tester, find.text('Quelle porte prendre', skipOffstage: false));
    await tap(find.text('Quelle porte prendre'));
    await waitFor(tester, find.text('Aucun retour confirmé à 23 h', skipOffstage: false));
    await reveal(tester, find.text('Voir plus : retour, porte par porte'));
    await tester.tap(find.text('Voir plus : retour, porte par porte'));
    await waitFor(tester, find.textContaining('Information à redemander', skipOffstage: false));
    await reveal(tester, find.textContaining('Information à redemander').first);
    await shot(tester, 'f2207-preuve-expiree');
    result('F22 : aucun retour sans preuve, sortie documentée acceptée, preuve expirée refusée');
  });
}
