// F26 « Comparer des logements pendant une visite » sur émulateur, avec l'API réelle : une annonce collée, trois visites
// (un ascenseur non mesuré, une marche bloquante), une visite notée réseau coupé et reprise, filtre, largeur modifiée,
// questions du logement choisi sans les notes. Adresses, prix et mesures fictifs. Captures f2601 à f2609.
// Le choix de la photo est simulé. Le script hôte coupe le réseau.
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/features/homes/home_store.dart' show scriptedPhoto;
import 'package:unlimited/main.dart' as app;
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('trois logements visités, comparés, filtrés, puis les questions du logement choisi', (tester) async {
    final email = 'logement-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {
      'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Paris', 'onboardingCompleted': true,
      'sensitive': {'minDoorWidthCm': 80, 'maxStepCm': 2, 'accessNeeds': ['step_free_entrance', 'elevator']},
    });
    await testApi('POST', '/homes/search/changes', token: token, body: {'version': 0, 'change': {'op': 'criterion', 'key': 'lift_depth', 'level': 'must', 'want': {'value': 120, 'unit': 'cm'}}});
    final random = Random.secure();
    String uuid() => '00000000-0000-4000-8000-${[for (var i = 0; i < 12; i++) random.nextInt(16).toRadixString(16)].join()}';
    const easy = <String, Object>{'street_path': 'yes', 'entrance_width': 95, 'entrance_sill': 0, 'lift': 'yes', 'lift_door': 85, 'lift_depth': 130, 'door_width': 84, 'door_sill': 1, 'inner_door': 82, 'bath_width': 83, 'bath_sill': 0, 'shower': 'yes'};
    final today = DateTime.now().toIso8601String().substring(0, 10);
    Future<String> home(String name, int rent, int? charges, Map<String, Object> seen) async {
      final id = (await testApi('POST', '/homes', token: token, expected: 201, body: {'clientId': uuid(), 'name': name, 'info': {'rentCents': rent * 100, 'chargesCents': charges == null ? null : charges * 100, 'depositCents': null, 'availableFrom': null, 'floor': 2, 'area': null}}))['id'] as String;
      if (seen.isNotEmpty) {
        await testApi('POST', '/homes/$id/visits', token: token, body: {'visitId': uuid(), 'on': today, 'answers': [for (final e in seen.entries) {'key': e.key, 'label': e.key, 'value': e.value is int ? {'value': e.value, 'unit': 'cm'} : e.value}]});
      }
      return id;
    }

    final good = await home('Rue fictive des Lilas', 720, 60, easy);
    await home('Rue fictive Haute', 480, 20, {...easy, 'entrance_sill': 15});
    void check(bool ok, String why) => ok ? null : throw TestFailure(why);
    scriptedPhoto = () async => img.encodeJpg(img.fill(img.Image(width: 320, height: 240), color: img.ColorRgb8(90, 140, 160)));
    addTearDown(() => scriptedPhoto = null);

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, (token: token, pid: '', email: email));
    void go(String path) => GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 1);
    }

    // 1. Annonce collée : chaque information lue est confirmée d'un appui.
    go('/homes');
    await waitFor(tester, find.byKey(const Key('home-new')));
    await tap(find.byKey(const Key('home-new')));
    await waitFor(tester, find.byKey(const Key('home-ad')));
    await typeIn(tester, find.byKey(const Key('home-ad')), 'Annonce fictive. Loyer 650 €. 2e étage avec ascenseur. https://exemple.invalid/annonce');
    await tap(find.byKey(const Key('ad-read')));
    await waitFor(tester, find.byKey(const Key('found-rent'), skipOffstage: false));
    for (final f in ['rent', 'floor', 'lift']) {
      await tap(find.byKey(Key('found-$f')));
    }
    await shot(tester, 'f2601-annonce-lue');
    await reveal(tester, find.byKey(const Key('home-name')));
    await typeIn(tester, find.byKey(const Key('home-name')), 'Rue fictive du Port');
    await tap(find.byKey(const Key('home-save')));
    await waitFor(tester, find.byKey(const Key('home-verdict')));
    check(find.textContaining('Ascenseur utilisable').evaluate().isNotEmpty, 'L’ascenseur dit par l’annonce doit rester à vérifier');
    await shot(tester, 'f2602-fiche-a-verifier');

    // 2. Visite réseau coupé (Android), écran quitté au milieu d'un nombre puis repris.
    final port = (((await testApi('GET', '/homes', token: token))['items'] as List).firstWhere((h) => (h as Map)['name'] == 'Rue fictive du Port') as Map)['id'] as String;
    if (Platform.isAndroid) await network(tester, on: false);
    await tap(find.byKey(const Key('home-visit')));
    await waitFor(tester, find.byKey(const Key('visit-start')));
    await tap(find.byKey(const Key('visit-start')));
    await waitFor(tester, find.byKey(const Key('visit-yes')));
    await tap(find.byKey(const Key('visit-yes')));
    await shot(tester, 'f2603-une-question');
    await tap(find.byKey(const Key('visit-next')));
    await typeIn(tester, find.byKey(const Key('visit-measure')), '9');
    await typeIn(tester, find.byKey(const Key('visit-note')), 'Note privee fictive');
    await hold(tester, 1);
    go('/profile');
    await hold(tester, 1);
    go('/homes/$port/visit');
    await waitFor(tester, find.byKey(const Key('visit-measure')));
    check(tester.widget<TextField>(find.byKey(const Key('visit-measure'))).controller!.text == '9', 'Le nombre commencé doit être repris');
    await shot(tester, 'f2604-reprise-exacte');
    await typeIn(tester, find.byKey(const Key('visit-measure')), '95');
    await tap(find.byKey(const Key('visit-photo')));
    await waitFor(tester, find.text('Ajouter une photo (1)', skipOffstage: false));
    await tap(find.byKey(const Key('visit-next')));
    const said = <String, Object>{'entrance_sill': 0, 'lift': 'yes', 'lift_door': 85, 'door_width': 84, 'door_sill': 1, 'inner_door': 82, 'bath_width': 83, 'bath_sill': 0, 'shower': 'yes'};
    const order = ['entrance_sill', 'lift', 'lift_door', 'lift_depth', 'door_width', 'door_sill', 'inner_door', 'turning', 'kitchen_space', 'bath_width', 'bath_sill', 'shower'];
    for (final k in order) {
      final v = said[k];
      if (v is int) await typeIn(tester, find.byKey(const Key('visit-measure')), '$v');
      if (v == 'yes') await tap(find.byKey(const Key('visit-yes')));
      // Ascenseur jamais mesuré : la question est passée.
      await tap(find.byKey(const Key('visit-next')));
    }
    await waitFor(tester, find.byKey(const Key('visit-save')));
    await shot(tester, 'f2605-recapitulatif');
    await tap(find.byKey(const Key('visit-save')));
    if (Platform.isAndroid) {
      await waitFor(tester, find.textContaining('gardée sur ce téléphone'), timeout: const Duration(seconds: 60));
      await shot(tester, 'f2606-gardee-sans-reseau');
      await network(tester, on: true);
      go('/homes');
      await hold(tester, 1);
      go('/homes/$port');
    }
    await waitFor(tester, find.text('Commencer une visite'), timeout: const Duration(seconds: 60));
    final seen = await testApi('GET', '/homes/$port', token: token);
    check((seen['visits'] as List).length == 1, 'La visite doit être enregistrée une seule fois');
    check('${seen['toCheck']}' == '[Profondeur de l’ascenseur]', 'À vérifier : ${seen['toCheck']}');

    // 3. Comparer, filtrer : la marche reste bloquante même si c'est le moins cher.
    go('/homes');
    await waitFor(tester, find.text('Rue fictive Haute', skipOffstage: false));
    await tap(find.byKey(const Key('home-filter')));
    await waitFor(tester, find.byKey(const Key('amount')));
    await typeIn(tester, find.descendant(of: find.byKey(const Key('amount')), matching: find.byType(TextField)), '700');
    await tap(find.byKey(const Key('sheet-save')));
    await waitFor(tester, find.textContaining('1 logement masqué', skipOffstage: false));
    await reveal(tester, find.textContaining('13 cm de trop'));
    await shot(tester, 'f2607-filtre-et-raison');

    // 4. Largeur requise modifiée : le premier logement devient bloqué.
    go('/homes/search');
    await waitFor(tester, find.text('Mes critères'));
    await tap(find.byKey(const Key('criterion-door_width')));
    await waitFor(tester, find.byKey(const Key('measure')));
    await typeIn(tester, find.byKey(const Key('measure')), '86');
    await tap(find.byKey(const Key('sheet-save')));
    await waitGone(tester, find.byKey(const Key('sheet-save')));
    go('/homes/$good');
    await waitFor(tester, find.textContaining('Il manque 2 cm', skipOffstage: false));
    await shot(tester, 'f2608-largeur-modifiee');

    // 5. Questions du logement choisi, sans la note de visite.
    go('/homes/$port');
    await waitFor(tester, find.text('Rue fictive du Port'));
    await reveal(tester, find.byKey(const Key('home-message')));
    final text = tester.widget<TextField>(find.byKey(const Key('home-message'))).controller!.text;
    check(text.contains('profondeur intérieure de l’ascenseur') && !text.contains('fictive') && !text.contains('86'), 'Texte exporté inattendu : $text');
    await shot(tester, 'f2609-questions-sans-notes');
    result('F26 réussi');
  });
}
