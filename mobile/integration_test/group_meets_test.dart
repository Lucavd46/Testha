// F11 « Organiser une sortie à plusieurs » sur émulateur : l'organisatrice agit à l'écran, deux autres comptes par l'API réelle.
// Conflit → faisabilité privée → créneau commun → sortie → désistement → tâche à réattribuer → code fermé ailleurs.
// Lieu de démonstration (fictif), captures f1101 à f1108.
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _password = 'TestUnlimited2026';
final _random = Random();
String _uuid() {
  String hex(int n) => List.generate(n, (_) => _random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-8${hex(3)}-${hex(12)}';
}

typedef _User = ({String token, String pid, String email});
Future<_User> _join(String alias) async {
  final email = '${alias.toLowerCase()}-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
  final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': alias, 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
  await testApi('PATCH', '/me/profile', token: token, body: {'city': 'Paris', 'onboardingCompleted': true});
  final me = await testApi('PUT', '/together/me', token: token, body: {'alias': alias, 'interests': ['cinema'], 'discoverable': false, 'acceptPublicProfile': true, ...togetherConsent});
  return (token: token, pid: me['id'] as String, email: email);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('sortie à plusieurs : trois comptes, un seul créneau commun', (tester) async {
    final alice = await _join('Alice'), bob = await _join('Bob'), chloe = await _join('Chloe');
    final group = (await testApi('POST', '/together/groups', token: alice.token, body: {'clientId': _uuid(), 'name': 'Sorties du samedi'}))['id'] as String;
    final path = '/together/groups/$group';
    for (final u in [bob, chloe]) {
      await testApi('POST', '/together/invitations', token: alice.token, expected: 204, body: {'profileId': u.pid});
      final link = ((await testApi('GET', '/together', token: u.token))['connections'] as List).first as Map;
      await testApi('POST', '/together/connections/${link['id']}/accept', token: u.token, expected: 204);
      await testApi('POST', '$path/invitations', token: alice.token, expected: 204, body: {'profileId': u.pid});
      await testApi('POST', '$path/accept', token: u.token, expected: 204);
    }
    final place = ((await testApi('GET', '/places?q=Lucioles', token: alice.token))['items'] as List).first as Map;
    final day = DateTime.now().add(const Duration(days: 9));
    Map<String, Object?> slot(int add) {
      final start = DateTime(day.year, day.month, day.day + add, 19);
      return {'startAt': start.toUtc().toIso8601String(), 'endAt': start.add(const Duration(hours: 2)).toUtc().toIso8601String(), 'placeId': place['id']};
    }

    final meet = (await testApi('POST', '$path/meets', token: alice.token, expected: 201, body: {'clientId': _uuid(), 'title': 'Cinéma ensemble', 'options': [slot(0), slot(1)]}))['id'] as String;
    final ids = [for (final o in (await testApi('GET', '$path/meets/$meet', token: alice.token))['options'] as List) (o as Map)['id'] as String];
    Future<void> answer(_User u, bool first) => testApi('PUT', '$path/meets/$meet/answer', token: u.token, expected: 204, body: {'share': !first, 'choices': [{'optionId': ids[0], 'ok': first}, {'optionId': ids[1], 'ok': true}]});
    // Deux réponses en même temps.
    await Future.wait([answer(bob, true), answer(chloe, false)]);

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail'), alice.email);
    await tester.enterText(find.widgetWithText(TextField, 'Mot de passe'), _password);
    await tester.tap(find.text('Se connecter'));
    await waitFor(tester, find.text('Accueil'));
    await hold(tester, 2);

    // 1. Le groupe, puis le choix du créneau.
    await tester.tap(find.text('Profil'));
    await hold(tester, 2);
    await reveal(tester, find.text('Freedom Together'));
    await tester.tap(find.text('Freedom Together'));
    await hold(tester, 2);
    await tapText(tester, 'Mes groupes privés');
    await waitFor(tester, find.byKey(ValueKey('open-group-$group')));
    await tester.tap(find.byKey(ValueKey('open-group-$group')));
    await waitFor(tester, find.text('Groupe privé'));
    await reveal(tester, find.byKey(Key('meet-$meet')));
    await shot(tester, 'f1101-groupe');
    await tester.tap(find.byKey(Key('meet-$meet')));
    await waitFor(tester, find.byKey(const Key('feasibility')));
    await shot(tester, 'f1102-creneaux');

    // 2. Vérification pour soi : le serveur n'enregistre aucune réponse à ma place.
    await tester.tap(find.byKey(const Key('feasibility')));
    await waitFor(tester, find.text('Visible par vous seul·e'));
    await reveal(tester, find.byKey(Key('can-${ids[0]}')));
    await shot(tester, 'f1103-pour-moi');
    expect((await testApi('GET', '$path/meets/$meet', token: bob.token))['options'][0]['waiting'], 1);

    // 3. Répondre oui aux deux ; seul le second convient à tout le monde.
    await tester.tap(find.byKey(Key('can-${ids[0]}')));
    await hold(tester, 3);
    await reveal(tester, find.byKey(Key('can-${ids[1]}')));
    await tester.tap(find.byKey(Key('can-${ids[1]}')));
    await hold(tester, 3);
    await reveal(tester, find.textContaining('Tout le monde peut'));
    await shot(tester, 'f1104-commun');
    expect(find.byKey(Key('choose-${ids[0]}')), findsNothing);
    await reveal(tester, find.byKey(Key('choose-${ids[1]}')));
    await tester.tap(find.byKey(Key('choose-${ids[1]}')));
    await waitFor(tester, find.byKey(const Key('point-text')));
    await tester.enterText(find.byKey(const Key('point-text')), 'Devant la gare');
    await hold(tester, 1);
    await tester.ensureVisible(find.byKey(const Key('save-point')));
    await tester.tap(find.byKey(const Key('save-point')));
    await waitFor(tester, find.text('Organiser la sortie'));
    await waitFor(tester, find.text('Rendez-vous : Devant la gare'));
    await shot(tester, 'f1105-sortie');
    final outing = '$path/outings/${(await testApi('GET', '$path/meets/$meet', token: alice.token))['outingId']}';

    // 4. Chloe prend une tâche puis se retire : à réattribuer.
    final task = (await testApi('POST', '$outing/tasks', token: chloe.token, body: {'clientId': _uuid(), 'label': 'Appeler le cinéma'}))['id'];
    await testApi('PUT', '$outing/tasks/$task', token: chloe.token, expected: 204, body: {'action': 'claim'});
    await testApi('PUT', '$outing/rsvp', token: chloe.token, expected: 204, body: {'decision': 'NOT_GOING'});
    await tester.tap(find.byTooltip('Actualiser la sortie'));
    await hold(tester, 2);
    await reveal(tester, find.textContaining('À réattribuer'));
    await shot(tester, 'f1106-reattribuer');

    // 5. Un code, fermé depuis un autre appareil : il ne sert plus.
    await tester.tap(find.byTooltip('Retour'));
    await waitFor(tester, find.text('Groupe privé'));
    await waitFor(tester, find.text('Membres'));
    await reveal(tester, find.text('Membres'), delta: -200);
    await tester.tap(find.text('Membres'));
    await reveal(tester, find.byKey(const Key('group-links')));
    await tester.tap(find.byKey(const Key('group-links')));
    await waitFor(tester, find.text('Créer un code'));
    await tester.tap(find.text('Créer un code'));
    await waitFor(tester, find.byKey(const Key('link-code')));
    await reveal(tester, find.byKey(const Key('link-code')));
    await shot(tester, 'f1107-code');
    final code = tester.widget<SelectableText>(find.byKey(const Key('link-code'))).data!;
    final dana = await _join('Dana');
    expect((await testApi('POST', '/together/links/preview', token: dana.token, body: {'code': code}))['groupName'], 'Sorties du samedi');
    final link = ((await testApi('GET', '$path/links', token: alice.token))['items'] as List).single as Map;
    await testApi('DELETE', '$path/links/${link['id']}', token: alice.token, expected: 204);
    await testApi('POST', '/together/links/join', token: dana.token, expected: 404, body: {'code': code, 'accept': true});
    await reveal(tester, find.textContaining('ne peut pas être effacé à distance'));
    await shot(tester, 'f1108-limites');
    step('fin');
  });
}
