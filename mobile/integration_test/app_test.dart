// Parcours réel sur émulateur Android, contre l'API locale (données de démo).
// Lancé par la CI : flutter test integration_test --dart-define=API_URL=http://10.0.2.2:3000
// Les captures sont prises côté hôte (adb screencap), y compris la carte MapLibre (vue native).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/design/widgets/common.dart';
import 'package:unlimited/features/night/night_screens.dart';
import 'package:unlimited/main.dart' as app;

typedef EventCardForTest = EventCard;
typedef PlaceCardForTest = PlaceCard;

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

Future<void> waitGone(WidgetTester tester, Finder f, {Duration timeout = const Duration(seconds: 30)}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (f.evaluate().isEmpty) return;
  }
  throw TestFailure('Toujours présent après ${timeout.inSeconds} s : $f');
}

/// Marque la fin d'un écran : les captures prises ensuite (pendant l'action suivante) sont ignorées.
void transition() => step('transition');

Future<void> hold(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds * 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// Fait défiler jusqu'à l'élément puis le centre à l'écran (scrollUntilVisible le laisse au bord, sous la barre système).
Future<void> reveal(WidgetTester tester, Finder f, {double delta = 200}) async {
  await tester.scrollUntilVisible(f, delta, scrollable: find.byType(Scrollable).first);
  await Scrollable.ensureVisible(tester.element(f), alignment: 0.5);
  await hold(tester, 1);
}

/// Requête HTTP directe depuis l'appareil (lien public du Freedom Pass).
Future<({int status, String body})> httpGet(String url) async {
  final client = HttpClient();
  try {
    final res = await (await client.getUrl(Uri.parse(url))).close();
    return (status: res.statusCode, body: await res.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

// Appels de préparation exclusivement vers la base éphémère de la CI Android.
// Le pair distant est simulé par de vrais appels API, sans faux Repository Flutter.
Future<Map<String, dynamic>> testApi(String method, String path, {String? token, Map<String, Object?>? body, int expected = 200}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse('http://10.0.2.2:3000/api/v1$path'));
    if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    final payload = await res.transform(utf8.decoder).join();
    expect(res.statusCode, expected, reason: '$method $path');
    return payload.isEmpty ? <String, dynamic>{} : (jsonDecode(payload) as Map).cast<String, dynamic>();
  } finally {
    client.close(force: true);
  }
}

/// Test de la V3 via l'interface Android et une seconde identité indépendante sur la vraie API.
Future<void> togetherGroupsJourney(WidgetTester tester) async {
  final login = await testApi('POST', '/auth/login', body: {
    'email': 'demo@unlimited.app', 'password': 'DemoUnlimited2026',
  });
  final demoToken = login['accessToken'] as String;
  final partner = await testApi('POST', '/auth/register', expected: 201, body: {
    'email': 'ami-e2e-${DateTime.now().millisecondsSinceEpoch}@test.invalid',
    'password': 'TestUnlimited2026', 'displayName': 'Ami E2E',
    'acceptPrivacy': true,
  });
  final peerToken = partner['accessToken'] as String;
  final demo = await testApi('PUT', '/together/me', token: demoToken, body: {
    'alias': 'Camille E2E', 'interests': ['concerts'], 'discoverable': false, 'acceptPublicProfile': true,
  });
  final peer = await testApi('PUT', '/together/me', token: peerToken, body: {
    'alias': 'Ami E2E', 'interests': ['concerts'], 'discoverable': false, 'acceptPublicProfile': true,
  });
  await testApi('POST', '/together/invitations', token: demoToken, body: {'profileId': peer['id']}, expected: 204);
  final dashboard = await testApi('GET', '/together', token: peerToken);
  final link = (dashboard['connections'] as List).singleWhere((c) => (c as Map)['profile']['id'] == demo['id']) as Map;
  await testApi('POST', '/together/connections/${link['id']}/accept', token: peerToken, expected: 204);

  // L'organisateur crée un groupe dans l'application, puis invite son contact.
  await reveal(tester, find.text('Freedom Together'));
  await tester.tap(find.text('Freedom Together'));
  await waitFor(tester, find.text('Camille E2E'));
  await reveal(tester, find.text('Mes groupes privés'));
  await tester.tap(find.text('Mes groupes privés'));
  await waitFor(tester, find.text('Créer un groupe'));
  await tester.tap(find.text('Créer un groupe'));
  await waitFor(tester, find.text('Nouveau groupe'));
  await tester.enterText(find.widgetWithText(TextField, 'Nom du groupe'), 'Concert entre amis E2E');
  FocusManager.instance.primaryFocus?.unfocus();
  await hold(tester, 1);
  await reveal(tester, find.text('Créer mon groupe'));
  await tester.tap(find.text('Créer mon groupe'));
  await waitFor(tester, find.text('Créer un groupe'));
  await reveal(tester, find.text('Concert entre amis E2E'));
  step('07g-together-groupes');
  await hold(tester, 4);
  transition();
  await reveal(tester, find.text('Ouvrir le groupe'));
  await tester.tap(find.text('Ouvrir le groupe'));
  await waitFor(tester, find.text('Sorties collectives'));
  await reveal(tester, find.text('Inviter un contact'));
  await tester.tap(find.text('Inviter un contact'));
  await waitFor(tester, find.descendant(of: find.byType(SimpleDialog), matching: find.text('Ami E2E')));
  await tester.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('Ami E2E')));
  await waitGone(tester, find.byType(SimpleDialog));
  await hold(tester, 2);
  await waitFor(tester, find.byType(ListView));
  await reveal(tester, find.text('Invitation en attente'));
  step('07h-together-invitation');
  await hold(tester, 4);
  transition();
  final owned = await testApi('GET', '/together/groups', token: demoToken);
  final ownGroup = (owned['items'] as List).singleWhere((g) => (g as Map)['name'] == 'Concert entre amis E2E') as Map;
  final ownId = ownGroup['id'] as String;
  final invitation = await testApi('GET', '/together/groups/$ownId', token: peerToken);
  expect(invitation['state'], 'INVITED');
  expect(invitation['members'], isEmpty);
  expect(invitation['outings'], isEmpty);
  await testApi('POST', '/together/groups/$ownId/accept', token: peerToken, expected: 204);
  await tester.tap(find.byTooltip('Actualiser le groupe'));
  await hold(tester, 2);
  await waitFor(tester, find.byType(ListView));
  await reveal(tester, find.text('Membre accepté'));
  step('07i-together-membres');
  await hold(tester, 4);

  // Le contact organise une autre sortie. Sur l'émulateur, Camille doit
  // accepter l'invitation avant de voir la sortie, puis répondre volontairement.
  transition();
  final otherGroup = await testApi('POST', '/together/groups', token: peerToken, body: {
    'clientId': '59850872-a7ec-42d2-b83c-89456791f5ca', 'name': 'Sortie du week-end E2E',
  });
  final otherId = otherGroup['id'] as String;
  await testApi('POST', '/together/groups/$otherId/invitations', token: peerToken, body: {'profileId': demo['id']}, expected: 204);
  final outing = await testApi('POST', '/together/groups/$otherId/outings', token: peerToken, body: {
    'clientId': '1b32251e-30a1-4946-9298-c0bd8aab1ebe',
    'title': 'Concert E2E', 'location': 'Salle publique E2E',
    'startAt': DateTime.now().add(const Duration(days: 3)).toUtc().toIso8601String(),
  });
  await tester.binding.handlePopRoute();
  await waitFor(tester, find.text('Créer un groupe'));
  await reveal(tester, find.text('Voir l’invitation'));
  await tester.tap(find.text('Voir l’invitation'));
  await waitFor(tester, find.text('Rejoindre le groupe'));
  expect(find.text('Concert E2E'), findsNothing);
  expect(find.text('Sorties collectives'), findsNothing);
  step('07j-together-consentement');
  await hold(tester, 4);
  transition();
  final calendarBefore = (await testApi('GET', '/me/export', token: demoToken))['events'] as List;
  await tester.tap(find.text('Rejoindre le groupe'));
  await waitFor(tester, find.text('Sorties collectives'));
  await reveal(tester, find.text('Je participe'));
  await tester.tap(find.text('Je participe'));
  await hold(tester, 2);
  await waitFor(tester, find.byType(ListView));
  await reveal(tester, find.text('Votre réponse : je participe'));
  step('07k-together-rsvp');
  await hold(tester, 4);
  transition();
  final peerDetail = await testApi('GET', '/together/groups/$otherId', token: peerToken);
  final persisted = (peerDetail['outings'] as List).singleWhere((o) => (o as Map)['id'] == outing['id']) as Map;
  expect(persisted['going'], 1);
  expect(persisted['myDecision'], isNull);
  // Aucun autre membre n'a accès à la réponse individuelle de Camille.
  expect(persisted.containsKey('rsvps'), isFalse);
  final calendarAfter = (await testApi('GET', '/me/export', token: demoToken))['events'] as List;
  expect(calendarAfter.length, calendarBefore.length, reason: 'RSVP sans ajout au planning');
  await reveal(tester, find.text('Retirer ma réponse'));
  await tester.tap(find.text('Retirer ma réponse'));
  await hold(tester, 2);
  await waitFor(tester, find.byType(ListView));
  await reveal(tester, find.text('Vous n’avez pas encore répondu'));
  final reread = await testApi('GET', '/together/groups/$otherId', token: peerToken);
  expect((reread['outings'] as List).single['going'], 0);
  debugPrint('E2E_TOGETHER_V3 groupes, invitations et réponses validés');
  await tester.binding.handlePopRoute();
  await hold(tester, 2);
  await tester.binding.handlePopRoute();
  await hold(tester, 2);
  await tester.binding.handlePopRoute();
  await hold(tester, 2);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('parcours : connexion → accueil → plan (checklist, validation, annulation) → Explorer (réel, carte, fiche) → planning → profil → mode sombre', (tester) async {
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
    await tester.scrollUntilVisible(find.text('Les 8 étapes'), 200, scrollable: find.byType(Scrollable).first);
    step('03b-plan-etapes');
    await hold(tester, 4);

    // Checklist persistante : on coche une case, l'API l'enregistre (le compteur se met à jour après relecture du plan).
    transition();
    // Défilement manuel : scrollUntilVisible exige un seul résultat, or plusieurs cases apparaissent ensemble.
    for (var i = 0; i < 40 && find.byType(CheckboxListTile).evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -120));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.ensureVisible(find.byType(CheckboxListTile).first);
    await hold(tester, 1);
    await tester.tap(find.byType(CheckboxListTile).first);
    await waitFor(tester, find.byWidgetPredicate((w) => w is CheckboxListTile && w.value == true));
    await hold(tester, 2);
    step('03c-plan-checklist');
    await hold(tester, 4);

    // Validation : plan « à confirmer » → dialogue de lecture des points ouverts → validé.
    transition();
    await tester.tap(find.text('Valider et ajouter au planning'));
    await waitFor(tester, find.text('Avant de valider'));
    step('03d-validation-dialogue');
    await hold(tester, 4);
    transition();
    await tester.tap(find.text('J’ai compris, valider'));
    // Plan validé : le bouton « Valider » disparaît ; le statut « Validé » est en haut de la liste (paresseuse).
    await waitGone(tester, find.text('Valider et ajouter au planning'));
    for (var i = 0; i < 30 && find.text('Validé').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 400));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await waitFor(tester, find.text('Validé'));
    step('03e-plan-valide');
    await hold(tester, 4);

    // Annulation du plan validé : statut « Annulé », barre d'actions retirée.
    transition();
    // (Le lecteur d'écran l'annonce « Annuler le plan » ; l'arbre sémantique n'est pas actif dans ce test.)
    await tester.tap(find.text('Annuler'));
    await waitFor(tester, find.text('Annulé'));
    await waitFor(tester, find.text('Plan annulé'));
    expect(find.text('Annuler'), findsNothing);
    step('03f-plan-annule');
    await hold(tester, 4);
    transition();
    // Retour système Android (comme le bouton retour du téléphone).
    await tester.binding.handlePopRoute();
    await hold(tester, 1);

    await tester.tap(find.text('Explorer'));
    await waitFor(tester, find.text('Liste'));
    // Données réelles par défaut (Nancy / Vandœuvre importées en CI depuis l'instantané Acceslibre + OSM).
    await waitFor(tester, find.textContaining('réels'));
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
    await tester.tap(find.text('Légende'));
    await hold(tester, 2);
    step('05b-explorer-legende');
    await hold(tester, 4);

    // Fiche d'un lieu réel avec photo (Théâtre de la Manufacture, photo Commons créditée).
    transition();
    await tester.tap(find.text('Liste'));
    await hold(tester, 1);
    await tester.enterText(find.widgetWithText(TextField, 'Rechercher un lieu'), 'Manufacture');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await waitFor(tester, find.descendant(of: find.byType(PlaceCardForTest), matching: find.textContaining('Manufacture')));
    // Ferme le clavier (il masquait la carte du lieu) puis touche la carte réellement visible.
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    final card = find.ancestor(of: find.textContaining('Manufacture'), matching: find.byType(PlaceCardForTest)).first;
    await tester.ensureVisible(card);
    await hold(tester, 1);
    await tester.tap(card);
    await waitFor(tester, find.text('Freedom Score'));
    await hold(tester, 6); // chargement de la photo
    step('05c-fiche-reelle');
    await hold(tester, 4);
    transition();
    await tester.scrollUntilVisible(find.text('D’où viennent ces informations ?'), 200, scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -250));
    await hold(tester, 2);
    step('05d-fiche-provenance');
    await hold(tester, 4);
    transition();
    await tester.binding.handlePopRoute();
    await hold(tester, 1);

    // Freedom Night : sorties réelles (instantané DATAtourisme importé en CI), fiche, « Organiser ma sortie ».
    transition();
    await tester.tap(find.byKey(const Key('tab-sorties')));
    await waitFor(tester, find.byType(EventCardForTest));
    await hold(tester, 2);
    step('05e-sorties');
    await hold(tester, 4);
    transition();
    await tester.tap(find.byType(EventCardForTest).first);
    await waitFor(tester, find.byKey(const Key('organise-outing')));
    await hold(tester, 2);
    step('05f-fiche-sortie');
    await hold(tester, 4);
    transition();
    await tester.scrollUntilVisible(find.byKey(const Key('organise-outing')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('organise-outing')));
    await waitFor(tester, find.text('Votre plan'));
    await hold(tester, 2);
    step('05g-plan-sortie');
    await hold(tester, 4);
    transition();
    await tester.scrollUntilVisible(find.text('Trajet'), 200, scrollable: find.byType(Scrollable).first);
    await hold(tester, 1);
    step('05h-plan-sortie-trajet');
    await hold(tester, 4);
    transition();
    await tester.binding.handlePopRoute();
    await hold(tester, 1);
    await tester.binding.handlePopRoute();
    await hold(tester, 1);
    await tester.tap(find.text('Lieux'));
    await hold(tester, 1);
    // Retire la recherche « Manufacture » : la carte sombre montrera tous les lieux (regroupés).
    await tester.enterText(find.widgetWithText(TextField, 'Rechercher un lieu'), '');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await hold(tester, 2);

    // Copilot : recherche de sorties réelles puis question de clarification avec réponses rapides.
    transition();
    await tester.tap(find.text('Copilot'));
    await waitFor(tester, find.text('Quels concerts à Nancy prochainement ?'));
    step('05i-copilot');
    await hold(tester, 3);
    transition();
    await tester.tap(find.text('Quels concerts à Nancy prochainement ?'));
    await waitFor(tester, find.textContaining('événement(s) trouvé(s)'), timeout: const Duration(seconds: 45));
    await hold(tester, 2);
    step('05j-copilot-sorties');
    await hold(tester, 4);
    transition();
    await tester.enterText(find.widgetWithText(TextField, 'Écrire un message'), 'Organise-moi une sortie');
    await tester.tap(find.byTooltip('Envoyer'));
    await waitFor(tester, find.text('Un concert'));
    await hold(tester, 2);
    step('05k-copilot-question');
    await hold(tester, 4);

    // Freedom Move : préférences de déplacement (horaires STAN réels).
    transition();
    await tester.tap(find.text('Profil'));
    await hold(tester, 2);
    await tester.tap(find.text('Déplacements'));
    await waitFor(tester, find.byKey(const Key('home-stop')));
    await hold(tester, 2);
    step('05l-deplacements');
    await hold(tester, 4);
    transition();
    await tester.scrollUntilVisible(find.text('Source des horaires'), 200, scrollable: find.byType(Scrollable).first);
    await hold(tester, 2);
    step('05m-deplacements-source');
    await hold(tester, 4);
    transition();
    await tester.binding.handlePopRoute();
    await hold(tester, 1);

    transition();
    await tester.tap(find.text('Planning'));
    await hold(tester, 3);
    step('06-planning');
    await hold(tester, 4);

    // Freedom Life : ajout d'un élément demain à 10:00, puis vérification des rappels réellement programmés sur l'appareil.
    transition();
    await tester.tap(find.text('Jour'));
    await hold(tester, 1);
    await tester.tap(find.byTooltip('Période suivante'));
    await hold(tester, 2);
    await tester.tap(find.text('Ajouter'));
    await waitFor(tester, find.text('Nouvel élément'));
    await tester.enterText(find.widgetWithText(TextField, 'Titre'), 'Atelier E2E');
    // Le clavier recouvre le bas de la feuille : on le ferme avant d'enregistrer.
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 2);
    await tester.ensureVisible(find.text('Enregistrer'));
    await hold(tester, 1);
    await tester.tap(find.text('Enregistrer'));
    await waitGone(tester, find.text('Nouvel élément'));
    await waitFor(tester, find.textContaining('Atelier E2E'));
    step('06b-planning-jour');
    await hold(tester, 4);
    final notifications = FlutterLocalNotificationsPlugin();
    await notifications.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
    List<PendingNotificationRequest> pending = const [];
    for (var i = 0; i < 40; i++) {
      pending = await notifications.pendingNotificationRequests();
      if (pending.any((n) => (n.body ?? '').contains('Atelier E2E'))) break;
      await tester.pump(const Duration(milliseconds: 500));
    }
    debugPrint('E2E_REMINDERS ${pending.length}');
    expect(pending.where((n) => (n.body ?? '').contains('Atelier E2E')), isNotEmpty, reason: 'rappel local programmé pour le nouvel élément');
    // Écran verrouillé : titre générique, jamais le titre de l'activité (réglage par défaut).
    for (final n in pending) {
      expect(n.title, startsWith('Rappel UNLIMITED'));
      expect(n.title, isNot(contains('Atelier E2E')));
    }
    transition();
    await tester.tap(find.text('Mois'));
    await hold(tester, 3);
    step('06c-planning-mois');
    await hold(tester, 4);
    transition();
    await tester.tap(find.text('Semaine'));
    await hold(tester, 1);
    await tester.tap(find.text('Revenir à aujourd’hui'));
    await hold(tester, 3);
    step('06d-planning-semaine');
    await hold(tester, 4);

    transition();
    await tester.tap(find.text('Profil'));
    await hold(tester, 3);
    step('07-profil');
    await hold(tester, 4);

    // Freedom Pass : création, aperçu exact, QR temporaire, lien public vérifié puis révoqué.
    transition();
    await reveal(tester, find.text('Freedom Pass'));
    await tester.tap(find.text('Freedom Pass'));
    await waitFor(tester, find.text('Créer ma carte'));
    await tester.tap(find.text('Créer ma carte'));
    await waitFor(tester, find.text('Modifier ma carte'));
    await tester.enterText(find.widgetWithText(TextField, 'Prénom affiché (facultatif)'), 'Camille');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 2);
    await reveal(tester, find.text('Une entrée sans marche'));
    await tester.tap(find.text('Une entrée sans marche'));
    await hold(tester, 1);
    step('07b-pass-edition');
    await hold(tester, 4);
    transition();
    await reveal(tester, find.text('Enregistrer ma carte'));
    await tester.tap(find.text('Enregistrer ma carte'));
    await waitFor(tester, find.text('Partager par QR code'));
    await hold(tester, 2);
    step('07c-pass-carte');
    await hold(tester, 4);
    transition();
    await tester.tap(find.text('Partager par QR code'));
    await waitFor(tester, find.text('Partager ma carte'));
    // Chaque toucher doit être suivi d'un rendu : sinon « Voir l'aperçu » est encore désactivé.
    await tester.tap(find.text('Prénom'));
    await hold(tester, 1);
    await tester.tap(find.text('Accessibilité des lieux : j’ai besoin de'));
    await hold(tester, 1);
    await reveal(tester, find.text('Voir l’aperçu'));
    await tester.tap(find.text('Voir l’aperçu'));
    await waitFor(tester, find.text('Aperçu exact'));
    await hold(tester, 2);
    step('07d-pass-apercu');
    await hold(tester, 4);
    transition();
    await reveal(tester, find.text('Créer le QR code'));
    await tester.tap(find.text('Créer le QR code'));
    await waitFor(tester, find.text('Révoquer maintenant'));
    await hold(tester, 2);
    step('07e-pass-qr');
    await hold(tester, 4);
    await tester.tap(find.text('Copier le lien'));
    await hold(tester, 1);
    final url = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    expect(url, contains('/p/'));
    final before = await httpGet(url);
    expect(before.status, 200, reason: 'lien actif');
    expect(before.body, contains('Camille'));
    expect(before.body, contains('Une entrée sans marche'));
    transition();
    await tester.tap(find.text('Révoquer maintenant'));
    await waitFor(tester, find.text('QR code révoqué'));
    final after = await httpGet(url);
    debugPrint('E2E_PASS_HTTP ${before.status} -> ${after.status}');
    expect(after.status, 410, reason: 'lien révoqué immédiatement');
    expect(after.body, isNot(contains('Camille')));
    step('07f-pass-revoque');
    await hold(tester, 4);
    transition();
    await tester.binding.handlePopRoute();
    await hold(tester, 1);
    await tester.binding.handlePopRoute();
    await hold(tester, 2);

    // Freedom Together V3 : création, invitation, consentement et RSVP persisté.
    transition();
    await togetherGroupsJourney(tester);

    // Mode sombre : réglage Affichage, puis retour sur l'accueil et Explorer.
    transition();
    await reveal(tester, find.text('Affichage et accessibilité'));
    await tester.tap(find.text('Affichage et accessibilité'));
    await waitFor(tester, find.text('Sombre'));
    await tester.tap(find.text('Sombre'));
    await hold(tester, 2);
    step('08-reglages-sombre');
    await hold(tester, 4);
    transition();
    await tester.binding.handlePopRoute();
    await hold(tester, 1);
    await tester.tap(find.text('Accueil'));
    await hold(tester, 3);
    step('09-accueil-sombre');
    await hold(tester, 4);
    transition();
    await tester.tap(find.text('Explorer'));
    await hold(tester, 3);
    step('10-explorer-sombre');
    await hold(tester, 4);
    // Carte sombre (style OpenFreeMap « dark ») et marqueurs regroupés.
    transition();
    await tester.tap(find.text('Carte'));
    await hold(tester, 2);
    if (find.text('Masquer').evaluate().isNotEmpty) {
      await tester.tap(find.text('Masquer'));
      await hold(tester, 1);
    }
    step('10b-carte-sombre');
    await hold(tester, 12);
    transition();
    step('fin');
  });
}
