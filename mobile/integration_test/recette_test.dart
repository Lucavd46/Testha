// F15, recette : une soirée complète avec retour le lendemain, puis ce qui casse d'ordinaire une application.
// Lancé par mobile/tool/e2e_recette.sh, en deux temps séparés par un arrêt forcé de l'application :
//   1. thème sombre, notifications refusées puis rappels, réponse du lieu, vote, incident, changement approuvé, coupure ;
//   2. relance sans réseau sur un écran de 360 dp, retour du réseau, texte à 200 %, bilan, session fermée,
//      second compte sans accord, trajet inconnu, invitation révoquée, aucune trace du premier compte.
// Le script lit les étapes « cmd-… » et agit sur le téléphone ; le parcours vérifie l'effet avant de continuer.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:unlimited/main.dart' as app;

import 'support.dart';

const _password = 'TestUnlimited2026';
final _random = Random();
String _uuid() {
  String hex(int n) => List.generate(n, (_) => _random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-8${hex(3)}-${hex(12)}';
}

String _two(int n) => '$n'.padLeft(2, '0');

/// Répétition sans émulateur : les commandes au téléphone ne sont pas jouées.
final bool _local = Platform.environment['DUO'] != null;

Future<void> _command(WidgetTester tester, String name, Future<bool> Function() done) async {
  if (_local) return;
  step('cmd-$name');
  final end = DateTime.now().add(const Duration(minutes: 1));
  while (DateTime.now().isBefore(end)) {
    await hold(tester, 1);
    if (await done()) return transition();
  }
  throw TestFailure('Commande sans effet : $name');
}

Future<bool> _online() async {
  try {
    return (await httpGet('http://10.0.2.2:3000/health').timeout(const Duration(seconds: 3))).status == 200;
  } catch (_) {
    return false;
  }
}

Future<String> _register(String email, String name) async =>
    (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': name, 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
Future<String> _token(String email) async => (await testApi('POST', '/auth/login', body: {'email': email, 'password': _password}))['accessToken'] as String;

Future<void> _login(WidgetTester tester, String email) async {
  await waitFor(tester, find.text('Se connecter'));
  await fill(tester, 'Adresse e-mail', email);
  await fill(tester, 'Mot de passe', _password);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await reveal(tester, find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await hold(tester, 1);
}

void _open(WidgetTester tester, String route) => unawaited(GoRouter.of(tester.element(find.byType(Scaffold).last)).push(route));

/// Fuseau où il est environ 20 h : la soirée passe minuit à toute heure de la journée d'essai.
String _eveningZone() {
  var offset = (20 - DateTime.now().toUtc().hour) % 24;
  if (offset > 12) offset -= 24;
  return offset == 0 ? 'UTC' : 'Etc/GMT${offset > 0 ? '-' : '+'}${offset.abs()}';
}

Future<void> _avant(WidgetTester tester, String tag) async {
  // Données préparées : une amie, un groupe, une soirée qui finit après minuit.
  final email = 'alex-$tag@test.invalid', zone = _eveningZone();
  final token = await _register(email, 'Alex'), lina = await _register('lina-$tag@test.invalid', 'Lina');
  await testApi('PATCH', '/me/profile', token: token, body: {
    'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'],
    'city': 'Paris', 'timeZone': zone, 'mobilityModes': ['electric_wheelchair'], 'transportPrefs': ['taxi'],
    'sensitive': {'accessNeeds': ['step_free_entrance', 'wide_door'], 'minDoorWidthCm': 75}, 'onboardingCompleted': true,
  });
  final ids = <String, String>{};
  for (final (t, alias) in [(token, 'Alex'), (lina, 'Lina')]) {
    ids[alias] = (await testApi('PUT', '/together/me', token: t, body: {'alias': alias, 'interests': ['concerts'], 'discoverable': false, 'acceptPublicProfile': true, ...togetherConsent}))['id'] as String;
  }
  final group = (await testApi('POST', '/together/groups', token: token, body: {'clientId': _uuid(), 'name': 'Concert du soir'}))['id'] as String;
  await testApi('POST', '/together/invitations', token: token, expected: 204, body: {'profileId': ids['Lina']});
  final link = ((await testApi('GET', '/together', token: lina))['connections'] as List).first as Map;
  await testApi('POST', '/together/connections/${link['id']}/accept', token: lina, expected: 204);
  await testApi('POST', '/together/groups/$group/invitations', token: token, expected: 204, body: {'profileId': ids['Lina']});
  await testApi('POST', '/together/groups/$group/accept', token: lina, expected: 204);

  final place = ((await testApi('GET', '/places?q=Lucioles', token: token))['items'] as List).first as Map;
  final sign = zone == 'UTC' ? 0 : int.parse(zone.substring(7)) * -1;
  final start = DateTime.now().toUtc().add(const Duration(minutes: 80)), end = start.add(const Duration(hours: 4));
  DateTime there(DateTime d) => d.add(Duration(hours: sign));
  final s = there(start), e = there(end);
  expect(e.day, isNot(s.day), reason: 'la soirée doit finir le lendemain');
  final input = {
    'placeId': place['id'], 'date': '${s.year}-${_two(s.month)}-${_two(s.day)}', 'startTime': '${_two(s.hour)}:${_two(s.minute)}',
    'door': {'tripMinutes': 20, 'settleMinutes': 10, 'leaveAt': '${_two(e.hour)}:${_two(e.minute)}'},
  };
  final proposal = ((await testApi('POST', '/planner/outing-checks', token: token, body: input))['proposals'] as List).first as Map;
  final planId = (await testApi('POST', '/planner/outing-checks/save', token: token, expected: 201, body: {...input, 'proposalId': proposal['id']}))['id'] as String;
  final saved = await testApi('GET', '/planner/plans/$planId', token: token);
  final window = (saved['content'] as Map)['window'] as Map;
  expect(there(DateTime.parse(window['homeArrival'] as String).toUtc()).day, e.day, reason: 'retour le lendemain');

  await app.main();
  await _login(tester, email);
  // Clavier ouvert : le bouton reste atteignable.
  await reveal(tester, find.text('Se connecter'));
  await shot(tester, 'r101-clavier-ouvert');
  await tester.tap(find.text('Se connecter'));
  await waitFor(tester, find.text('Accueil'));
  await hold(tester, 2);
  await shot(tester, 'r102-accueil-sombre');

  // 1. Double appui : une seule envie, un seul plan.
  Future<int> plans() async => ((await testApi('GET', '/planner/plans', token: token))['items'] as List).length;
  final before = await plans();
  _open(tester, '/planner');
  await waitFor(tester, find.text('Construire mon plan'));
  await hold(tester, 2);
  await fill(tester, 'Votre envie', 'Un restaurant dans 6 jours à 19h30');
  await reveal(tester, find.text('Construire mon plan'));
  final build = tester.getCenter(find.text('Construire mon plan'));
  await tester.tapAt(build);
  await tester.tapAt(build);
  await waitFor(tester, find.text('Votre plan'));
  await hold(tester, 3);
  expect(await plans(), before + 1, reason: 'un double appui ne crée pas deux plans');
  // Retour du téléphone : on revient, l'application ne se ferme pas.
  if (!_local) await _command(tester, 'retour', () async => find.text('Votre plan').evaluate().isEmpty);
  if (_local) await back(tester);

  // 2. La réponse du lieu, dans le plan de la soirée.
  _open(tester, '/plans/$planId/questions');
  await waitFor(tester, find.text('À demander en priorité'));
  await hold(tester, 2);
  await _tap(tester, 'add-note');
  await waitFor(tester, find.text('Largeur de passage de la porte'));
  await tester.tap(find.text('Largeur de passage de la porte'));
  await waitFor(tester, find.byKey(const Key('answer-cm')));
  await typeIn(tester, find.byKey(const Key('answer-cm')), '90');
  await hold(tester, 1);
  await tester.ensureVisible(find.byKey(const Key('save-answer')));
  await tester.tap(find.byKey(const Key('save-answer')));
  await waitGone(tester, find.byKey(const Key('save-answer')));
  await reveal(tester, find.byKey(const Key('answer-door_width')), delta: -200);
  await shot(tester, 'r103-reponse-du-lieu');
  await back(tester);

  // 3. Le vote : deux créneaux, un seul convient aux deux.
  final path = '/together/groups/$group';
  Map<String, Object?> slot(int day) => {'startAt': start.add(Duration(days: day)).toIso8601String(), 'endAt': start.add(Duration(days: day, hours: 2)).toIso8601String(), 'placeId': place['id']};
  final meet = (await testApi('POST', '$path/meets', token: token, expected: 201, body: {'clientId': _uuid(), 'title': 'Prochain concert', 'options': [slot(8), slot(9)]}))['id'] as String;
  final options = [for (final o in (await testApi('GET', '$path/meets/$meet', token: token))['options'] as List) (o as Map)['id'] as String];
  await testApi('PUT', '$path/meets/$meet/answer', token: lina, expected: 204, body: {'share': false, 'choices': [{'optionId': options[0], 'ok': false}, {'optionId': options[1], 'ok': true}]});
  _open(tester, '/together/groups/$group');
  await waitFor(tester, find.text('Groupe privé'));
  await _tap(tester, 'meet-$meet');
  await _tap(tester, 'can-${options[1]}');
  await reveal(tester, find.textContaining('Tout le monde peut'));
  await shot(tester, 'r104-vote');
  await back(tester);
  await back(tester);

  // 4. La sortie commence : rappels refusés par le téléphone, dit clairement.
  await testApi('POST', '/planner/plans/$planId/confirm', token: token, body: {'acknowledgeWarnings': true});
  await waitFor(tester, find.byTooltip('Actualiser'));
  await tester.tap(find.byTooltip('Actualiser').first);
  await waitFor(tester, find.byKey(const Key('start-outing')));
  await tester.tap(find.byKey(const Key('start-outing')));
  await waitFor(tester, find.byKey(const Key('current-step')));
  if (!_local) {
    await _tap(tester, 'outing-reminders');
    await waitFor(tester, find.textContaining('Notifications refusées par le téléphone'));
    await shot(tester, 'r105-notifications-refusees');
    // Autorisées ensuite dans les réglages : le script donne la permission.
    step('cmd-notifications');
    await hold(tester, 8);
    transition();
    await _tap(tester, 'outing-reminders');
    await hold(tester, 3);
  }
  Future<List<String>> reminders() async => _local ? const [] : [for (final p in await FlutterLocalNotificationsPlugin().pendingNotificationRequests()) '${p.id}'];
  final first = await reminders();
  if (!_local) expect(first, isNotEmpty, reason: 'rappels programmés');
  expect(first.toSet(), hasLength(first.length), reason: 'aucun rappel en double');

  // 5. Un incident : rien ne change avant le choix, puis les rappels sont remplacés, pas ajoutés.
  await reveal(tester, find.byKey(const Key('step-done')), delta: -200);
  await tester.tap(find.byKey(const Key('step-done')));
  await waitFor(tester, find.textContaining('étape 2 sur'));
  await tester.tap(find.byKey(const Key('problem')));
  await waitFor(tester, find.byKey(const Key('issue-delay')));
  await tester.tap(find.byKey(const Key('issue-delay')));
  await waitFor(tester, find.byKey(const Key('delay-30')));
  await tester.tap(find.byKey(const Key('delay-30')));
  await waitFor(tester, find.text('Déroulé actuel'));
  Future<Map> current() async => (await testApi('GET', '/outing-sessions/current', token: token))['session'] as Map;
  expect((await current())['version'], 1);
  await _tap(tester, 'add-road');
  await waitFor(tester, find.byKey(const Key('road-cost')));
  await typeIn(tester, find.byKey(const Key('road-cost')), '38');
  await tester.ensureVisible(find.byKey(const Key('save-road')));
  await tester.tap(find.byKey(const Key('save-road')));
  await waitGone(tester, find.byKey(const Key('save-road')));
  await hold(tester, 2);
  await reveal(tester, find.byKey(const Key('choose-taxi')));
  await shot(tester, 'r106-comparer');
  await tester.tap(find.byKey(const Key('choose-taxi')));
  await waitFor(tester, find.byKey(const Key('current-step')));
  await hold(tester, 5);
  expect((await current())['version'], 2);
  final second = await reminders();
  expect(second.toSet(), hasLength(second.length), reason: 'aucun rappel en double après le changement');
  expect(second.length, lessThanOrEqualTo(first.length + 2), reason: 'les anciens rappels sont remplacés');
  await shot(tester, 'r107-changement-approuve');

  // 6. Plus de réseau, une étape cochée, puis l'application est arrêtée de force.
  await _command(tester, 'avion', () async => !await _online());
  if (_local) return;
  await reveal(tester, find.byKey(const Key('step-done')), delta: -200);
  await tester.tap(find.byKey(const Key('step-done')));
  await waitFor(tester, find.byKey(const Key('outing-offline')));
  await waitFor(tester, find.textContaining('étape 3 sur'));
  await shot(tester, 'r108-sans-reseau');
}

Future<void> _apres(WidgetTester tester, String tag) async {
  final email = 'alex-$tag@test.invalid';
  await app.main();
  if (!_local) {
    // 7. Relance sans réseau : l'accueil mène à la sortie, l'étape cochée est gardée.
    await waitFor(tester, find.text('Pas de connexion'), timeout: const Duration(minutes: 1));
    // Lue une fois l'écran affiché : juste après la relance, Android n'a pas encore donné de taille à la fenêtre.
    expect((tester.view.physicalSize.width / tester.view.devicePixelRatio).round(), 360);
    await waitFor(tester, find.byKey(const Key('resume-outing')));
    await shot(tester, 'r201-relance-sans-reseau');
    await tester.tap(find.byKey(const Key('resume-outing')));
    await waitFor(tester, find.textContaining('étape 3 sur'));
    await shot(tester, 'r202-sortie-gardee');
    await _command(tester, 'reseau', _online);
    await tester.tap(find.text('Réessayer').last);
    await waitGone(tester, find.byKey(const Key('outing-offline')));
  } else {
    await waitFor(tester, find.byKey(const Key('resume-outing')));
    await tester.tap(find.byKey(const Key('resume-outing')));
    await waitFor(tester, find.byKey(const Key('current-step')));
  }
  final token = await _token(email);
  final session = (await testApi('GET', '/outing-sessions/current', token: token))['session'] as Map;
  expect(session['version'], 2);
  if (!_local) expect(session['step'], 2, reason: 'l’étape cochée hors ligne est envoyée une fois');

  // 8. Texte à 200 % : la soirée se termine et le bilan se fait.
  await _command(tester, 'texte-200', () async => MediaQuery.textScalerOf(tester.element(find.byType(Scaffold).last)).scale(10) >= 18);
  await hold(tester, 1);
  expect(tester.takeException(), isNull);
  await shot(tester, 'r203-sortie-200');
  await _tap(tester, 'end-outing');
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
  await waitFor(tester, find.byKey(const Key('outing-review')));
  await tester.ensureVisible(find.byKey(const Key('outing-review')));
  await tester.tap(find.byKey(const Key('outing-review')));
  await waitFor(tester, find.text('Bilan de sortie'));
  await _tap(tester, 'worked-place');
  await _tap(tester, 'obstacle-none');
  await _tap(tester, 'extra-10');
  await hold(tester, 2);
  expect(tester.takeException(), isNull);
  await shot(tester, 'r204-bilan-200');
  expect((((await testApi('GET', '/outing-reviews', token: token))['items'] as List).single as Map)['extraMinutes'], 10);
  await _command(tester, 'texte-100', () async => MediaQuery.textScalerOf(tester.element(find.byType(Scaffold).last)).scale(10) <= 10.5);

  // 9. Session fermée depuis un autre appareil : connexion demandée, plus rien à l'écran.
  await testApi('POST', '/me/sessions/revoke-others', token: token);
  _open(tester, '/bilans');
  await waitFor(tester, find.text('Se connecter'), timeout: const Duration(minutes: 1));
  await shot(tester, 'r205-session-fermee');
  if (!_local) expect(await FlutterLocalNotificationsPlugin().pendingNotificationRequests(), isEmpty, reason: 'rappels du premier compte retirés');

  // 10. Un second compte, sans accord : trajet inconnu dit, invitation révoquée refusée, aucune trace du premier.
  final otherEmail = 'noa-$tag@test.invalid', other = await _register(otherEmail, 'Noa');
  await testApi('PATCH', '/me/profile', token: other, body: {'city': 'Paris', 'onboardingCompleted': true});
  await _login(tester, otherEmail);
  await tapText(tester, 'Se connecter');
  await waitFor(tester, find.text('Accueil'));
  await hold(tester, 3);
  expect(find.byKey(const Key('resume-outing')), findsNothing);
  expect(find.byKey(const Key('review-card')), findsNothing);
  expect(find.textContaining('Alex'), findsNothing);
  await shot(tester, 'r206-second-compte');
  for (final (path, key) in [('/planner/plans', 'items'), ('/outing-reviews', 'items'), ('/outing-templates', 'items')]) {
    expect((await testApi('GET', path, token: other))[key], isEmpty, reason: path);
  }
  _open(tester, '/bilans');
  await waitFor(tester, find.byKey(const Key('margin-consent')));
  expect(find.textContaining('10 min de plus'), findsNothing);
  await back(tester);

  final place = ((await testApi('GET', '/places?q=Lucioles', token: other))['items'] as List).first as Map;
  final day = DateTime.now().add(const Duration(days: 4));
  final check = await testApi('POST', '/planner/outing-checks', token: other, body: {'placeId': place['id'], 'date': '${day.year}-${_two(day.month)}-${_two(day.day)}', 'startTime': '20:00', 'door': {'leaveAt': '22:00'}});
  expect([for (final p in check['proposals'] as List) (p as Map)['verdict']], everyElement(isNot('ok')), reason: 'un trajet inconnu n’est jamais annoncé comme possible');
  _open(tester, '/outing-check?placeId=${place['id']}&date=${day.year}-${_two(day.month)}-${_two(day.day)}&time=20:00');
  await waitFor(tester, find.text('Vérifier ma sortie'));
  await hold(tester, 2);
  await shot(tester, 'r207-trajet-inconnu');
  await back(tester);

  final alex = await _token(email);
  final group = (((await testApi('GET', '/together/groups', token: alex))['items'] as List).first as Map)['id'] as String;
  final made = await testApi('POST', '/together/groups/$group/links', token: alex, expected: 201, body: const {});
  final id = ((await testApi('GET', '/together/groups/$group/links', token: alex))['items'] as List).single as Map;
  await testApi('DELETE', '/together/groups/$group/links/${id['id']}', token: alex, expected: 204);
  await testApi('PUT', '/together/me', token: other, body: {'alias': 'Noa', 'interests': ['concerts'], 'discoverable': false, 'acceptPublicProfile': true, ...togetherConsent});
  await testApi('POST', '/together/links/join', token: other, expected: 404, body: {'code': made['code'], 'accept': true});
  await testApi('GET', '/together/groups/$group', token: other, expected: 404);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('soirée complète, coupure, arrêt forcé, relance et second compte', (tester) async {
    final setup = (Platform.environment['DUO'] ?? File('$e2eDir/phase').readAsStringSync()).trim().split(':');
    try {
      if (_local || setup.first == '1') await _avant(tester, setup.last);
      if (_local) await tester.pumpWidget(const SizedBox());
      if (_local || setup.first == '2') await _apres(tester, setup.last);
      result('ok');
    } catch (e) {
      step('r${setup.first}99-echec');
      await hold(tester, 5);
      final texts = find.byType(Text).evaluate().map((x) => (x.widget as Text).data).whereType<String>().take(40).join(' | ');
      result('ECHEC $e\nÀ l’écran : $texts');
      rethrow;
    } finally {
      step('fin');
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
