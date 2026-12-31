// Together sur un petit écran (360 × 640 dp) avec la taille de texte Android à 200 %.
// Le script hôte règle l'émulateur (wm size, wm density, font_scale) avant ce test.
// Tout débordement (« RenderFlex overflowed ») fait échouer le test. Ce n'est pas un essai TalkBack.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;

import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Together à 360 dp et texte 200 %', (tester) async {
    final semantics = tester.ensureSemantics();
    (await SharedPreferences.getInstance()).clear();
    await const FlutterSecureStorage().deleteAll();

    // Données réelles préparées par l'API : une amie, un groupe, une sortie, des messages.
    final email = 'petit-${DateTime.now().millisecondsSinceEpoch}@test.invalid';
    final account = await testApi('POST', '/auth/register', expected: 201, body: {
      'email': email, 'password': 'TestUnlimited2026', 'displayName': 'Camille', 'acceptPrivacy': true, 'confirmMinAge': 15,
    });
    final token = account['accessToken'] as String;
    final myId = (await testApi('PUT', '/together/me', token: token, body: {
      'alias': 'Camille', 'interests': ['concerts', 'cinema'], 'discoverable': false, 'acceptPublicProfile': true, ...togetherConsent,
    }))['id'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'onboardingCompleted': true});
    final lina = await Peer.create('Lina');
    await lina.call('POST', '/invitations', body: {'profileId': myId}, expected: 204);
    final link = await lina.connectionWith(myId);
    await testApi('POST', '/together/connections/$link/accept', token: token, expected: 204);
    await lina.call('POST', '/connections/$link/messages', body: {'clientId': '7f1c6ad0-8a4b-4a53-9b3f-0f5f4a1d1a01', 'content': 'On se retrouve devant l’entrée principale à 19 h ?'});
    final gid = (await lina.call('POST', '/groups', body: {'clientId': '7f1c6ad0-8a4b-4a53-9b3f-0f5f4a1d1a02', 'name': 'Les sorties du samedi'}))['id'] as String;
    await lina.call('POST', '/groups/$gid/invitations', body: {'profileId': myId}, expected: 204);
    await testApi('POST', '/together/groups/$gid/accept', token: token, expected: 204);
    await lina.call('POST', '/groups/$gid/outings', body: {
      'clientId': '7f1c6ad0-8a4b-4a53-9b3f-0f5f4a1d1a03', 'title': 'Concert de jazz', 'location': 'Place Stanislas',
      'startAt': DateTime.now().add(const Duration(days: 5)).toUtc().toIso8601String(),
    });

    await lina.call('POST', '/groups/$gid/polls', body: {
      'clientId': '7f1c6ad0-8a4b-4a53-9b3f-0f5f4a1d1a04', 'kind': 'ACTIVITY', 'title': 'Et après le concert ?', 'multiple': true,
      'options': [{'label': 'Un verre en terrasse'}, {'label': 'Rentrer tôt'}],
    });
    await lina.call('POST', '/groups/$gid/messages', body: {'clientId': '7f1c6ad0-8a4b-4a53-9b3f-0f5f4a1d1a05', 'content': 'Je propose de se retrouver un peu avant, vers 18 h 30.'});

    await app.main();
    await waitFor(tester, find.text('Connexion'));
    final view = tester.view;
    final width = view.physicalSize.width / view.devicePixelRatio;
    final scale = MediaQuery.of(tester.element(find.text('Connexion'))).textScaler.scale(10) / 10;
    debugPrint('E2E_SMALL largeur=${width.round()} dp texte=${(scale * 100).round()} %');
    expect(width, lessThanOrEqualTo(361));
    // Android 14 agrandit de façon non linéaire : les petits caractères atteignent environ 200 %.
    expect(scale, greaterThanOrEqualTo(1.8));

    Future<void> check(String name) async {
      await hold(tester, 1);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline), reason: '$name : zones tactiles ≥ 48 dp');
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline), reason: '$name : éléments tactiles nommés');
      await shot(tester, name);
    }

    await fill(tester, 'Adresse e-mail', email);
    await fill(tester, 'Mot de passe', 'TestUnlimited2026');
    await tapText(tester, 'Se connecter');
    await waitFor(tester, find.text('Profil'));
    await tester.tap(find.text('Profil'));
    await hold(tester, 2);
    await reveal(tester, find.text('Freedom Together'));
    await tester.tap(find.text('Freedom Together'));
    await waitFor(tester, find.text('Camille'));
    await check('s01-together');
    await reveal(tester, find.byKey(ValueKey('open-thread-$link')));
    await check('s02-ami');
    await tester.tap(find.byKey(ValueKey('open-thread-$link')));
    await waitFor(tester, find.text('Votre message'));
    await check('s03-conversation');
    await back(tester);
    await reveal(tester, find.text('Mes groupes privés'), delta: -200);
    await tester.tap(find.text('Mes groupes privés'));
    await waitFor(tester, find.text('Créer un groupe'));
    await check('s04-groupes');
    await reveal(tester, find.byKey(ValueKey('open-group-$gid')));
    await tester.tap(find.byKey(ValueKey('open-group-$gid')));
    // L'en-tête du groupe remplit tout l'écran à 200 % : les sorties ne sont construites qu'en défilant.
    await waitFor(tester, find.textContaining('Discussion'));
    await check('s05-groupe');
    await reveal(tester, find.text('Sorties collectives'));
    await reveal(tester, find.text('Je participe'));
    await check('s06-sortie');
    await reveal(tester, find.text('Organiser et trajets'));
    await tester.tap(find.text('Organiser et trajets'));
    await waitFor(tester, find.text('Organiser la sortie'));
    await check('s07-organiser');
    await reveal(tester, find.text('Je propose des places'));
    await check('s08-trajets');
    await back(tester);
    await tapAbove(tester, find.text('Sondages (1)'));
    await reveal(tester, find.text('Un verre en terrasse'));
    await check('s09-sondage');
    await tapAbove(tester, find.text('Membres'));
    await reveal(tester, find.byTooltip('Options pour Lina'));
    await check('s10-membres');
    await tapAbove(tester, find.textContaining('Discussion'));
    await waitFor(tester, find.text('Votre message'));
    await waitFor(tester, find.textContaining('vers 18 h 30'));
    await check('s11-discussion');
    semantics.dispose();
    debugPrint('E2E_TOGETHER_SMALL ok');
    step('fin');
  });
}
