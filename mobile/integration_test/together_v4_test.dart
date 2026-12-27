// Freedom Together V4 de bout en bout, contre l'API et PostgreSQL réels : discussion de groupe, non lus,
// sondage transformé en sortie, accessibilité du lieu, tâches, trajet volontaire, partage choisi,
// notification locale et perte d'accès. Samir et Lina sont deux comptes réels pilotés par l'API.
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;

import 'support.dart';

var _n = 0;
String _clientId() => '8f1c6ad0-8a4b-4a53-9b3f-0f5f4a1d${(_n++).toString().padLeft(4, '0')}';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Together V4 : discuter, voter, organiser, partager', (tester) async {
    (await SharedPreferences.getInstance()).clear();
    await const FlutterSecureStorage().deleteAll();
    final email = 'v4-${DateTime.now().millisecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {
      'email': email, 'password': 'TestUnlimited2026', 'displayName': 'Camille', 'acceptPrivacy': true, 'confirmMinAge': 15,
    }))['accessToken'] as String;
    Future<Map<String, dynamic>> mine(String method, String path, {Map<String, Object?>? body, int expected = 200}) =>
        testApi(method, '/together$path', token: token, body: body, expected: expected);
    final myId = (await mine('PUT', '/me', body: {'alias': 'Camille', 'interests': ['concerts'], 'discoverable': false, 'acceptPublicProfile': true, ...togetherConsent}))['id'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'onboardingCompleted': true});
    final samir = await Peer.create('Samir');
    final lina = await Peer.create('Lina');
    final gid = (await mine('POST', '/groups', body: {'clientId': _clientId(), 'name': 'Les sorties du samedi'}))['id'] as String;
    for (final p in [samir, lina]) {
      await mine('POST', '/invitations', body: {'profileId': p.profileId}, expected: 204);
      await p.call('POST', '/connections/${await p.connectionWith(myId)}/accept', expected: 204);
      await mine('POST', '/groups/$gid/invitations', body: {'profileId': p.profileId}, expected: 204);
      await p.call('POST', '/groups/$gid/accept', expected: 204);
    }
    await samir.call('POST', '/groups/$gid/messages', body: {'clientId': _clientId(), 'content': 'Salut ! On fait quelque chose samedi ?'});

    // 1. Accueil : ce qui attend la personne est visible sans chercher.
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await fill(tester, 'Adresse e-mail', email);
    await fill(tester, 'Mot de passe', 'TestUnlimited2026');
    await tapText(tester, 'Se connecter');
    // La carte est sous « Des idées de sortie » : elle n'existe qu'après défilement.
    await waitFor(tester, find.textContaining('Camille'));
    await reveal(tester, find.text('Sortir à plusieurs'));
    await waitFor(tester, find.text('1 nouveau message dans Les sorties du samedi'));
    await shot(tester, 'v01-accueil');
    await tester.tap(find.text('Sortir à plusieurs'));
    await waitFor(tester, find.text('Envie de sortir ?'));
    await waitFor(tester, find.text('À voir'));
    await shot(tester, 'v02-together');

    // 2. Discussion de groupe : lecture, réponse, arrivée automatique d'un message.
    await tapText(tester, '1 nouveau message dans Les sorties du samedi');
    await waitFor(tester, find.text('Salut ! On fait quelque chose samedi ?'));
    await fill(tester, 'Votre message', 'Oui ! Votons pour l’activité.');
    await tapText(tester, 'Envoyer');
    await waitFor(tester, find.text('Message envoyé'));
    final read = (await samir.call('GET', '/groups/$gid/messages'))['messages'] as List;
    expect((read.first as Map)['content'], 'Oui ! Votons pour l’activité.');
    await lina.call('POST', '/groups/$gid/messages', body: {'clientId': _clientId(), 'content': 'Bonne idée, je suis partante.'});
    await waitFor(tester, find.text('Bonne idée, je suis partante.'));
    await hold(tester, 2);
    await shot(tester, 'v03-discussion');
    expect((await mine('GET', '/activity'))['unreadMessages'], 0, reason: 'les messages affichés sont lus');
    await back(tester);

    // 3. Sondage créé dans l'application, votes des trois membres, puis sortie créée depuis le résultat.
    await tapText(tester, 'Mes groupes privés');
    await waitFor(tester, find.byKey(ValueKey('open-group-$gid')));
    await tester.tap(find.byKey(ValueKey('open-group-$gid')));
    await waitFor(tester, find.text('Sorties collectives'));
    await shot(tester, 'v04-groupe');
    await tapText(tester, 'Sondages');
    await tapText(tester, 'Créer un sondage');
    await waitFor(tester, find.text('Nouveau sondage'));
    await tapText(tester, 'Concert');
    await tapText(tester, 'Musée');
    await shot(tester, 'v05-nouveau-sondage');
    await tapText(tester, 'Envoyer le sondage');
    await waitFor(tester, find.text('Que faisons-nous ?'));
    await tapText(tester, 'Concert');
    final poll = ((await samir.call('GET', '/groups/$gid/polls'))['items'] as List).single as Map;
    final concert = (poll['options'] as List).cast<Map>().singleWhere((o) => o['label'] == 'Concert');
    expect(concert['votes'], 1);
    for (final p in [samir, lina]) {
      await p.call('PUT', '/groups/$gid/polls/${poll['id']}/vote', body: {'optionIds': [concert['id']]}, expected: 204);
    }
    await tester.tap(find.byTooltip('Actualiser le groupe'));
    await waitFor(tester, find.textContaining('3 participants'));
    await reveal(tester, find.textContaining('3 participants'));
    await shot(tester, 'v06-votes');
    await tapText(tester, 'Terminer le sondage');
    await waitFor(tester, find.text('Créer la sortie : Concert'));
    await tapText(tester, 'Créer la sortie : Concert');
    await waitFor(tester, find.text('Nouvelle sortie'));
    await tapText(tester, 'Chercher un lieu et son accessibilité');
    await waitFor(tester, find.text('Choisir un lieu'));
    await tapText(tester, 'Lieux fictifs de démonstration');
    await fill(tester, 'Nom du lieu ou ville', 'Station');
    await tapText(tester, 'Rechercher');
    await waitFor(tester, find.text('La Station Lumière'));
    await reveal(tester, find.text('La Station Lumière'));
    await shot(tester, 'v07-choix-lieu');
    await tester.tap(find.text('La Station Lumière'));
    await waitFor(tester, find.text('Changer de lieu'));
    await tapText(tester, 'Choisir la date');
    await tester.tap(find.byTooltip('Mois suivant'));
    await hold(tester, 1);
    await tester.tap(find.text('15').last);
    await hold(tester, 1);
    await tester.tap(find.text('OK'));
    await hold(tester, 1);
    await tapText(tester, 'Choisir l’heure');
    await tester.tap(find.text('OK'));
    await hold(tester, 1);
    await tapText(tester, 'Envoyer la proposition');
    await tapAbove(tester, find.text('Sorties'));
    await waitFor(tester, find.text('Organiser et trajets'));

    // 4. Organisation : accessibilité connue du lieu, tâche volontaire, trajet accepté des deux côtés.
    final outing = (((await samir.call('GET', '/groups/$gid'))['outings'] as List).single as Map);
    final oid = outing['id'] as String;
    expect((outing['place'] as Map)['isDemo'], isTrue);
    await lina.call('POST', '/groups/$gid/outings/$oid/tasks', body: {'clientId': _clientId(), 'label': 'Réserver les places'});
    await samir.call('PUT', '/groups/$gid/outings/$oid/ride', body: {'kind': 'OFFER', 'seats': 2, 'location': 'Gare de Nancy', 'note': 'Voiture bleue'}, expected: 204);
    await tapText(tester, 'Organiser et trajets');
    await waitFor(tester, find.text('Accessibilité du lieu'));
    await reveal(tester, find.text('Accessibilité du lieu'));
    await shot(tester, 'v08-accessibilite');
    await tapText(tester, 'Je m’en occupe');
    await reveal(tester, find.text('Vous vous en occupez'));
    await shot(tester, 'v09-taches');
    await tapText(tester, 'Demander une place');
    await waitFor(tester, find.text('Votre demande attend une réponse.'));
    expect(find.text('Voiture bleue'), findsNothing, reason: 'précisions cachées avant accord');
    final ride = ((await samir.call('GET', '/groups/$gid/outings/$oid'))['rides'] as List).single as Map;
    final request = (ride['requests'] as List).single as Map;
    await samir.call('PUT', '/groups/$gid/outings/$oid/rides/${ride['id']}/requests/${request['id']}', body: {'accept': true}, expected: 204);
    await tester.tap(find.byTooltip('Actualiser la sortie'));
    await waitFor(tester, find.text('Voiture bleue'));
    await reveal(tester, find.text('Accord donné par Samir.'));
    await shot(tester, 'v10-trajet');
    await back(tester);

    // 5. Partage choisi : seul le texte validé est visible, et par ce groupe seulement.
    await tapAbove(tester, find.text('Membres'));
    await tapText(tester, 'Choisir ce que ce groupe voit');
    await fill(tester, 'Mes disponibilités', 'Plutôt le samedi soir');
    await reveal(tester, find.byType(CheckboxListTile));
    await tester.tap(find.byType(Checkbox));
    await hold(tester, 1);
    await shot(tester, 'v11-partage');
    await tapText(tester, 'Partager avec ce groupe');
    await waitFor(tester, find.text('Groupe privé'));
    final seen = await samir.call('GET', '/groups/$gid');
    final me = (seen['members'] as List).cast<Map>().singleWhere((m) => (m['profile'] as Map)['alias'] == 'Camille');
    expect(me['shared'], [{'key': 'AVAILABILITY', 'content': 'Plutôt le samedi soir'}]);
    for (final secret in [email, 'accessNeeds', 'routines', 'mobility']) {
      expect('$seen', isNot(contains(secret)));
    }
    await reveal(tester, find.textContaining('Plutôt le samedi soir'));
    await shot(tester, 'v12-membres');
    await back(tester);
    await back(tester);

    // 6. Notification locale, texte générique par défaut.
    await tapText(tester, 'Notifications Together');
    await waitFor(tester, find.text('Alertes sur ce téléphone'));
    await tapText(tester, 'Alertes sur ce téléphone');
    await hold(tester, 2);
    await shot(tester, 'v13-notifications');
    await samir.call('POST', '/groups/$gid/messages', body: {'clientId': _clientId(), 'content': 'Texte confidentiel'});
    final plugin = FlutterLocalNotificationsPlugin();
    var active = <ActiveNotification>[];
    for (var i = 0; i < 45 && active.isEmpty; i++) {
      await hold(tester, 2);
      active = [for (final n in await plugin.getActiveNotifications()) if (n.channelId == 'together') n];
    }
    expect(active, hasLength(1), reason: 'la nouveauté est signalée en moins de 90 s, application ouverte');
    expect(active.single.body, 'Du nouveau dans Together');
    await back(tester);

    // 7. Membre retiré : l'accès à la discussion, aux sondages et à la sortie cesse aussitôt.
    final samMember = ((await mine('GET', '/groups/$gid'))['members'] as List).cast<Map>().singleWhere((m) => (m['profile'] as Map)['alias'] == 'Samir')['id'];
    await mine('DELETE', '/groups/$gid/members/$samMember', expected: 204);
    for (final path in ['/messages', '/polls', '/outings/$oid', '']) {
      await samir.call('GET', '/groups/$gid$path', expected: 404);
    }
    expect(((await mine('GET', '/groups/$gid/messages'))['messages'] as List).cast<Map>().where((m) => m['author'] == 'Samir'), isEmpty);
    expect((await mine('GET', '/groups/$gid/outings/$oid'))['rides'], isEmpty);
    debugPrint('E2E_TOGETHER_V4 ok');
    step('fin');
  });
}
