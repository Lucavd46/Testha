// Modération Together de bout en bout, contre l'API et PostgreSQL réels :
// signalement, mesure motivée, lecture des règles, demande de réexamen, réponse et levée de la mesure.
// La personne concernée utilise l'application ; l'autre membre et la modération passent par l'API.
// Le compte « moderation-e2e@test.invalid » est créé par la CI (rôle attribué hors application, comme en réel).
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;

import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Together : mesure expliquée, réexamen demandé dans l’app, mesure annulée', (tester) async {
    (await SharedPreferences.getInstance()).clear();
    await const FlutterSecureStorage().deleteAll();
    final email = 'mesure-${DateTime.now().millisecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {
      'email': email, 'password': 'TestUnlimited2026', 'displayName': 'Camille', 'acceptPrivacy': true, 'confirmMinAge': 15,
    }))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'onboardingCompleted': true});
    final alias = 'Camille ${DateTime.now().millisecondsSinceEpoch % 100000}';
    final myId = (await testApi('PUT', '/together/me', token: token, body: {
      'alias': alias, 'interests': ['concerts'], 'discoverable': false, 'acceptPublicProfile': true, ...togetherConsent,
    }))['id'] as String;
    final lina = await Peer.create('Lina');
    await lina.call('POST', '/invitations', body: {'profileId': myId}, expected: 204);
    await lina.call('POST', '/reports', body: {'profileId': myId, 'reason': 'SPAM'}, expected: 204);

    final moderator = (await testApi('POST', '/auth/login', body: {
      'email': 'moderation-e2e@test.invalid', 'password': 'TestUnlimited2026',
    }))['accessToken'] as String;
    Future<Map> mine(String list, bool Function(Map) test) async =>
        ((await testApi('GET', '/moderation/$list', token: moderator))['items'] as List).cast<Map>().singleWhere(test);
    final report = await mine('together', (r) => r['currentAlias'] == alias);
    await testApi('POST', '/moderation/together/${report['id']}/decision', token: moderator, expected: 204, body: {
      'decision': 'suspend', 'days': 7, 'explanation': 'Plusieurs invitations répétées ont été signalées.',
    });

    // 1. La mesure est annoncée clairement, sans accès au reste de Together.
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await fill(tester, 'Adresse e-mail', email);
    await fill(tester, 'Mot de passe', 'TestUnlimited2026');
    await tapText(tester, 'Se connecter');
    await waitFor(tester, find.text('Profil'));
    await tester.tap(find.text('Profil'));
    await hold(tester, 2);
    await reveal(tester, find.text('Freedom Together'));
    await tester.tap(find.text('Freedom Together'));
    await waitFor(tester, find.text('Accès suspendu'));
    expect(find.text('Plusieurs invitations répétées ont été signalées.'), findsOneWidget);
    expect(find.text('Mes groupes privés'), findsNothing);
    await shot(tester, 's01-mesure');

    // 2. Les règles restent lisibles.
    await tapText(tester, 'Règles de la communauté');
    await waitFor(tester, find.text('Règles'));
    await hold(tester, 2);
    await shot(tester, 's02-regles');
    await back(tester);

    // 3. Réexamen demandé depuis l'application.
    await tapText(tester, 'Demander un réexamen');
    await waitFor(tester, find.text('Expliquez votre point de vue'));
    await fill(tester, 'Votre message', 'J’ai invité deux fois par erreur, je ne recommencerai pas.');
    await shot(tester, 's03-reexamen');
    await tester.tap(find.text('Envoyer la demande'));
    await waitFor(tester, find.text('Réexamen demandé. Une personne de la modération va vous répondre ici.'));
    await shot(tester, 's04-demande-envoyee');

    // 4. La modération répond : la mesure est annulée et l'accès revient.
    final appeal = await mine('appeals', (a) => (a['message'] as String).startsWith('J’ai invité deux fois'));
    await testApi('POST', '/moderation/appeals/${appeal['id']}/decision', token: moderator, expected: 204, body: {
      'decision': 'overturn', 'reply': 'Merci pour vos explications, la mesure est annulée.',
    });
    await tapText(tester, 'Décisions me concernant');
    await waitFor(tester, find.text('Accès suspendu : annulé'));
    expect(find.text('Réponse : Merci pour vos explications, la mesure est annulée.'), findsOneWidget);
    await shot(tester, 's05-mesure-annulee');
    step('fin');
  });
}
