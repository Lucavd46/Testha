// Outils communs aux parcours réels sur émulateur (captures côté hôte, attentes, appels API directs).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Dossier privé de l'application, lu et écrit par les scripts hôtes (adb run-as).
const e2eDir = '/data/user/0/app.unlimited.unlimited/cache';

/// Résultat d'un parcours lancé sans l'outil flutter (deux téléphones).
void result(String text) {
  debugPrint('E2E_RESULT $text');
  try {
    File('$e2eDir/e2e_result').writeAsStringSync(text, flush: true);
  } catch (_) {}
}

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
  // Ce qui est affiché à la place : le journal est souvent la seule trace lisible.
  final seen = [for (final e in find.byType(Text).evaluate().take(40)) (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText()];
  throw TestFailure('Introuvable après ${timeout.inSeconds} s : $f\nÀ l’écran : $seen');
}

/// Fuseau où il est environ [hour] h, et son décalage : une sortie qui part bientôt garde le même jour
/// (ou finit le lendemain, le soir) quelle que soit l'heure à laquelle le parcours est lancé.
({String zone, Duration offset}) zoneAround(int hour) {
  var offset = (hour - DateTime.now().toUtc().hour) % 24;
  if (offset > 12) offset -= 24;
  // Dans « Etc/GMT », le signe est inversé : Etc/GMT-2 est en avance de deux heures.
  return (zone: offset == 0 ? 'UTC' : 'Etc/GMT${offset > 0 ? '-' : '+'}${offset.abs()}', offset: Duration(hours: offset));
}

/// Appuie sur un bouton une fois actif : pendant un enregistrement il est affiché mais grisé, et l'appui serait perdu.
Future<void> tapReady(WidgetTester tester, Key key) async {
  final button = find.descendant(of: find.byKey(key), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton && w.enabled), matchRoot: true);
  await waitFor(tester, button);
  await tester.tap(button);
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
  // L'écran peut encore charger (aucune liste affichée) : on attend qu'elle existe avant de défiler.
  await waitFor(tester, find.byType(Scrollable));
  await hold(tester, 1);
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

/// Touche un élément après l'avoir amené au centre de l'écran, puis laisse l'écran se redessiner.
Future<void> tapText(WidgetTester tester, String text, {Finder? within}) async {
  final f = within == null ? find.text(text) : find.descendant(of: within, matching: find.text(text));
  try {
    await waitFor(tester, f, timeout: const Duration(seconds: 6));
  } on TestFailure {
    // Liste paresseuse : à 200 % sur petit écran, l'élément n'existe qu'après défilement.
    await reveal(tester, f);
  }
  await Scrollable.ensureVisible(tester.element(f.first), alignment: 0.5);
  await hold(tester, 1);
  await tester.tap(f.first);
  await hold(tester, 1);
}

/// Remonte jusqu'à un élément du haut de l'écran (onglet, bouton d'en-tête), puis le touche.
Future<void> tapAbove(WidgetTester tester, Finder f) async {
  await reveal(tester, f, delta: -200);
  await tester.tap(f);
  await hold(tester, 1);
}

/// Écrit comme une personne : toucher le champ, attendre le clavier, écrire, relire. Le clavier d'Android peut rendre
/// un texte vide ou ancien s'il s'ouvre pendant l'écriture (vu en CI sur F13 et F14).
Future<void> typeIn(WidgetTester tester, Finder field, String text) async {
  await waitFor(tester, field);
  String now() => tester.widget<TextField>(field).controller!.text;
  for (var i = 0; i < 3 && now() != text; i++) {
    await tester.tap(field);
    await hold(tester, 2);
    await tester.enterText(field, text);
    await hold(tester, 1);
  }
  expect(now(), text, reason: 'texte écrit');
}

/// Remplit un champ, puis ferme le clavier (il recouvre le bas de l'écran sur l'émulateur).
Future<void> fill(WidgetTester tester, String label, String value) async {
  final f = find.widgetWithText(TextField, label);
  if (f.evaluate().isEmpty) await reveal(tester, f);
  await Scrollable.ensureVisible(tester.element(f.first), alignment: 0.3);
  await tester.enterText(f.first, value);
  FocusManager.instance.primaryFocus?.unfocus();
  await hold(tester, 1);
}

Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await hold(tester, 2);
}

/// Annonce une capture et laisse le temps au script hôte de la prendre (une image toutes les 2 s).
Future<void> shot(WidgetTester tester, String name) async {
  await hold(tester, 1);
  step(name);
  await hold(tester, 5);
  transition();
}

/// Réponses d'un adulte fictif à la création d'un profil Together : âge déclaré et règles acceptées.
const togetherConsent = <String, Object?>{'birth': {'year': 1990, 'month': 6}, 'acceptRules': '2026-12-25'};

/// Membre simulé : vrai compte sur la vraie API (aucune interface), pour jouer « l'autre personne ».
class Peer {
  final String alias;
  final String token;
  final String profileId;
  const Peer(this.alias, this.token, this.profileId);

  static Future<Peer> create(String alias) async {
    final r = await testApi('POST', '/auth/register', expected: 201, body: {
      'email': '${alias.toLowerCase().replaceAll(' ', '-')}-${DateTime.now().microsecondsSinceEpoch}@test.invalid',
      'password': 'TestUnlimited2026', 'displayName': alias, 'acceptPrivacy': true, 'confirmMinAge': 15,
    });
    final token = r['accessToken'] as String;
    final me = await testApi('PUT', '/together/me', token: token, body: {
      'alias': alias, 'interests': ['concerts', 'musique'], 'discoverable': true, 'acceptPublicProfile': true, ...togetherConsent,
    });
    return Peer(alias, token, me['id'] as String);
  }

  Future<Map<String, dynamic>> call(String method, String path, {Map<String, Object?>? body, int expected = 200}) =>
      testApi(method, '/together$path', token: token, body: body, expected: expected);

  /// Identifiant de la relation avec [profileId] vue par ce membre.
  Future<String> connectionWith(String otherProfileId) async =>
      ((await call('GET', ''))['connections'] as List).cast<Map>().singleWhere((c) => (c['profile'] as Map)['id'] == otherProfileId)['id'] as String;
}

const testPassword = 'TestUnlimited2026';

/// Compte fictif créé par l'API, avec un profil Together prêt.
typedef TestAccount = ({String token, String pid, String email});
Future<TestAccount> joinTogether(String alias) async {
  final email = '${alias.toLowerCase()}-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
  final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': alias, 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
  final version = (await testApi('GET', '/me/consents/needs', token: token))['version'];
  await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': version, 'city': 'Paris', 'onboardingCompleted': true});
  final me = await testApi('PUT', '/together/me', token: token, body: {'alias': alias, 'interests': <String>[], 'discoverable': false, 'acceptPublicProfile': true, ...togetherConsent});
  return (token: token, pid: me['id'] as String, email: email);
}

/// Relation acceptée des deux côtés.
Future<void> befriend(TestAccount a, TestAccount b) async {
  await testApi('POST', '/together/invitations', token: a.token, expected: 204, body: {'profileId': b.pid});
  final link = ((await testApi('GET', '/together', token: b.token))['connections'] as List).cast<Map>().firstWhere((c) => (c['profile'] as Map)['id'] == a.pid);
  await testApi('POST', '/together/connections/${link['id']}/accept', token: b.token, expected: 204);
}

/// Connexion à l'écran, comme une personne.
Future<void> loginOnScreen(WidgetTester tester, TestAccount u) async {
  await waitFor(tester, find.text('Se connecter'));
  await typeIn(tester, find.widgetWithText(TextField, 'Adresse e-mail'), u.email);
  await typeIn(tester, find.widgetWithText(TextField, 'Mot de passe'), testPassword);
  FocusManager.instance.primaryFocus?.unfocus();
  await hold(tester, 1);
  await tester.tap(find.text('Se connecter'));
  await waitFor(tester, find.text('Accueil'));
  await hold(tester, 2);
}

/// Le mode avion est commandé par le script hôte : on attend que l'API ne réponde vraiment plus (ou réponde à nouveau).
Future<void> network(WidgetTester tester, {required bool on}) async {
  step(on ? 'cmd-reseau' : 'cmd-avion');
  for (var i = 0; i < 60; i++) {
    await hold(tester, 1);
    var up = false;
    try {
      final c = HttpClient()..connectionTimeout = const Duration(seconds: 2);
      up = (await (await c.getUrl(Uri.parse('http://10.0.2.2:3000/health'))).close()).statusCode == 200;
      c.close(force: true);
    } catch (_) {}
    if (up == on) return;
  }
  throw TestFailure('Réseau toujours ${on ? 'coupé' : 'présent'}');
}

/// Position du téléphone coupée par le script hôte.
Future<void> positionOff(WidgetTester tester) async {
  step('cmd-sans-position');
  await hold(tester, 6);
}
