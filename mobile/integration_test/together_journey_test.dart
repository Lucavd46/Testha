// Parcours Freedom Together de bout en bout, contre l'API et PostgreSQL réels.
// Une personne utilise l'application (écran réel) ; Samir et Lina sont deux comptes réels pilotés par l'API.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;

import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Together : compte, profil, invitations, messages, groupe, sortie, retrait, blocage, planning', (tester) async {
    (await SharedPreferences.getInstance()).clear();
    await const FlutterSecureStorage().deleteAll();
    final email = 'camille-${DateTime.now().millisecondsSinceEpoch}@test.invalid';
    const password = 'TestUnlimited2026';

    // 1. Création de compte dans l'application.
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await shot(tester, 't01-connexion');
    await tapText(tester, 'Créer un compte');
    await waitFor(tester, find.text('Prénom ou pseudo'));
    await fill(tester, 'Prénom ou pseudo', 'Camille');
    await fill(tester, 'Adresse e-mail', email);
    await fill(tester, 'Mot de passe', password);
    for (final key in const [Key('accept-privacy'), Key('confirm-age')]) {
      await reveal(tester, find.byKey(key));
      await tester.tap(find.descendant(of: find.byKey(key), matching: find.byType(Checkbox)));
      await hold(tester, 1);
    }
    await shot(tester, 't01b-inscription');
    await tapText(tester, 'Créer mon compte');
    await waitFor(tester, find.text('Étape 1 sur 4'));
    await tapText(tester, 'Passer');
    await waitFor(tester, find.text('Planning'));
    final token = (await testApi('POST', '/auth/login', body: {'email': email, 'password': password}))['accessToken'] as String;
    Future<Map<String, dynamic>> me(String path) => testApi('GET', '/together$path', token: token);
    final samir = await Peer.create('Samir');
    final lina = await Peer.create('Lina');

    // 2. Profil Together : consentement explicite, annuaire désactivé par défaut.
    await tester.tap(find.text('Profil'));
    await hold(tester, 2);
    await reveal(tester, find.text('Freedom Together'));
    await tester.tap(find.text('Freedom Together'));
    await waitFor(tester, find.text('Créer mon profil Together'));
    await shot(tester, 't02-together-accueil');
    await tapText(tester, 'Créer mon profil Together');
    await fill(tester, 'Pseudo', 'Camille');
    await tapText(tester, 'Concerts');
    // Âge demandé une seule fois, puis règles et visibilité acceptées séparément.
    await reveal(tester, find.byType(DropdownButtonFormField<int>));
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await waitFor(tester, find.text('Juin'));
    await hold(tester, 1);
    await tester.tap(find.text('Juin').last);
    await hold(tester, 1);
    await fill(tester, 'Année de naissance', '1990');
    for (final key in const [Key('accept-rules'), Key('accept-profile')]) {
      await reveal(tester, find.byKey(key));
      await tester.tap(find.descendant(of: find.byKey(key), matching: find.byType(Checkbox)));
      await hold(tester, 1);
    }
    await shot(tester, 't02b-profil-consentement');
    await reveal(tester, find.text('Enregistrer mon profil'));
    await tester.tap(find.text('Enregistrer mon profil'));
    await waitFor(tester, find.text('Sur invitation par code uniquement'));
    await shot(tester, 't02c-profil-cree');
    final myId = ((await me(''))['me'] as Map)['id'] as String;
    expect(((await me(''))['me'] as Map)['discoverable'], isFalse);

    // 3. Invitations : Camille invite Samir depuis l'annuaire, Lina invite Camille.
    await reveal(tester, find.text('Découvrir des membres'));
    await tester.tap(find.text('Découvrir des membres'));
    await waitFor(tester, find.text('Rechercher un pseudo'));
    await fill(tester, 'Rechercher un pseudo', 'Samir');
    await tapText(tester, 'Rechercher');
    await waitFor(tester, find.text('Inviter'));
    await shot(tester, 't03-annuaire');
    await tapText(tester, 'Inviter');
    await hold(tester, 2);
    await back(tester);
    await lina.call('POST', '/invitations', body: {'profileId': myId}, expected: 204);
    final withSamir = await samir.connectionWith(myId);
    await samir.call('POST', '/connections/$withSamir/accept', expected: 204);
    await tester.tap(find.byTooltip('Actualiser'));
    await hold(tester, 2);
    await reveal(tester, find.text('Accepter'));
    await shot(tester, 't03b-invitation-recue');
    await tester.tap(find.text('Accepter'));
    await waitGone(tester, find.text('Accepter'));
    expect(((await me(''))['connections'] as List).where((c) => (c as Map)['state'] == 'FRIEND'), hasLength(2));

    // 4. Messagerie privée : envoi depuis l'écran, lecture et réponse par Samir.
    await reveal(tester, find.byKey(ValueKey('open-thread-$withSamir')));
    await tester.tap(find.byKey(ValueKey('open-thread-$withSamir')));
    await fill(tester, 'Votre message', 'Bonjour Samir, un concert ce week-end ?');
    await tapText(tester, 'Envoyer');
    await waitFor(tester, find.text('Bonjour Samir, un concert ce week-end ?'));
    final inbox = (await samir.call('GET', '/connections/$withSamir/thread'))['messages'] as List;
    expect((inbox.single as Map)['content'], 'Bonjour Samir, un concert ce week-end ?');
    await samir.call('POST', '/connections/$withSamir/messages', body: {
      'clientId': '6f1c6ad0-8a4b-4a53-9b3f-0f5f4a1d1a01', 'content': 'Avec plaisir, je propose un groupe avec Lina !',
    });
    // Une troisième personne ne peut pas lire la conversation.
    await lina.call('GET', '/connections/$withSamir/thread', expected: 404);
    await hold(tester, 5);
    await tester.tap(find.byTooltip('Actualiser'));
    await waitFor(tester, find.text('Avec plaisir, je propose un groupe avec Lina !'));
    await shot(tester, 't04-messages');
    await back(tester);

    // 5. Création d'un groupe et invitation de Lina.
    await reveal(tester, find.text('Mes groupes privés'), delta: -200);
    await tester.tap(find.text('Mes groupes privés'));
    await waitFor(tester, find.text('Créer un groupe'));
    await tapText(tester, 'Créer un groupe');
    await fill(tester, 'Nom du groupe', 'Les sorties du samedi');
    await shot(tester, 't05-creation-groupe');
    await tapText(tester, 'Créer mon groupe');
    await waitFor(tester, find.text('Les sorties du samedi'));
    await tapText(tester, 'Ouvrir le groupe');
    await waitFor(tester, find.text('Sorties collectives'));
    await tapAbove(tester, find.text('Membres'));
    await tapText(tester, 'Inviter un contact');
    await waitFor(tester, find.byType(SimpleDialog));
    await tester.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('Lina')));
    await waitGone(tester, find.byType(SimpleDialog));
    await reveal(tester, find.text('Invitation en attente'));
    await shot(tester, 't05b-groupe-invitation');
    final gid = (((await me('/groups'))['items'] as List).single as Map)['id'] as String;
    final preview = await lina.call('GET', '/groups/$gid');
    expect(preview['state'], 'INVITED');
    expect(preview['members'], isEmpty);
    await lina.call('POST', '/groups/$gid/accept', expected: 204);
    await samir.call('GET', '/groups/$gid', expected: 404);
    await back(tester);

    // 6. Acceptation d'une invitation à un groupe : Camille rejoint celui de Samir.
    final samGroup = (await samir.call('POST', '/groups', body: {'clientId': '6f1c6ad0-8a4b-4a53-9b3f-0f5f4a1d1a02', 'name': 'Concerts à Nancy'}))['id'] as String;
    await samir.call('POST', '/groups/$samGroup/invitations', body: {'profileId': myId}, expected: 204);
    await tester.tap(find.byTooltip('Actualiser les groupes'));
    await hold(tester, 2);
    await reveal(tester, find.text('Voir l’invitation'));
    await tester.tap(find.text('Voir l’invitation'));
    await waitFor(tester, find.text('Rejoindre le groupe'));
    await shot(tester, 't06-invitation-groupe');
    await tapText(tester, 'Rejoindre le groupe');
    await waitFor(tester, find.text('Sorties collectives'));
    expect((await samir.call('GET', '/groups/$samGroup'))['members'], hasLength(2));
    await back(tester);

    // 7. Création d'une sortie collective dans le groupe de Camille.
    final eventsBefore = ((await testApi('GET', '/me/export', token: token))['events'] as List).length;
    await reveal(tester, find.byKey(ValueKey('open-group-$gid')));
    await tester.tap(find.byKey(ValueKey('open-group-$gid')));
    await waitFor(tester, find.text('Proposer une sortie'));
    await tapText(tester, 'Proposer une sortie');
    await fill(tester, 'Activité', 'Concert de jazz');
    await fill(tester, 'Lieu public', 'Place Stanislas');
    await tapText(tester, 'Choisir la date');
    await tester.tap(find.byTooltip('Mois suivant'));
    await hold(tester, 1);
    await tester.tap(find.text('15').last);
    await hold(tester, 1);
    await shot(tester, 't07-choix-date');
    await tester.tap(find.text('OK'));
    await hold(tester, 1);
    await tapText(tester, 'Choisir l’heure');
    await tester.tap(find.text('OK'));
    await hold(tester, 1);
    await shot(tester, 't07b-nouvelle-sortie');
    await tapText(tester, 'Envoyer la proposition');
    await waitFor(tester, find.text('Concert de jazz'));

    // 8. Participation puis retrait, vérifiés chez Lina (totaux seulement).
    Future<Map> outing() async => ((await lina.call('GET', '/groups/$gid'))['outings'] as List).single as Map;
    await reveal(tester, find.text('Je participe'));
    await tester.tap(find.text('Je participe'));
    await waitFor(tester, find.text('Votre réponse : je participe'));
    await Scrollable.ensureVisible(tester.element(find.text('Votre réponse : je participe')), alignment: 0.5);
    await shot(tester, 't08-participation');
    expect((await outing())['going'], 1);
    expect((await outing())['myDecision'], isNull);
    expect((await outing()).containsKey('rsvps'), isFalse);
    await tapText(tester, 'Retirer ma réponse');
    await waitFor(tester, find.text('Vous n’avez pas encore répondu'));
    await Scrollable.ensureVisible(tester.element(find.text('Vous n’avez pas encore répondu')), alignment: 0.5);
    await shot(tester, 't08b-retrait');
    expect((await outing())['going'], 0);

    // 9. Blocage de Lina : elle perd immédiatement l'accès au groupe et à la relation.
    await tapAbove(tester, find.text('Membres'));
    await reveal(tester, find.byTooltip('Options pour Lina'));
    await tester.tap(find.byTooltip('Options pour Lina'));
    await waitFor(tester, find.text('Bloquer Lina'));
    await hold(tester, 1);
    await tester.tap(find.text('Bloquer Lina'));
    await waitFor(tester, find.byType(AlertDialog));
    await shot(tester, 't09-blocage-confirmation');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Confirmer')));
    await waitGone(tester, find.byTooltip('Options pour Lina'));
    await shot(tester, 't09b-membre-bloque');
    await lina.call('GET', '/groups/$gid', expected: 404);
    expect((await lina.call('GET', ''))['connections'], isEmpty);
    await back(tester);
    await back(tester);
    await reveal(tester, find.text('Comptes bloqués'));
    await shot(tester, 't09c-comptes-bloques');
    await back(tester);

    // 10. Planning inchangé par les réponses, et rien de privé dans ce que voit Samir.
    final eventsAfter = ((await testApi('GET', '/me/export', token: token))['events'] as List).length;
    expect(eventsAfter, eventsBefore, reason: 'une réponse ne modifie jamais le planning');
    final seen = '${await samir.call('GET', '')}${await samir.call('GET', '/groups/$samGroup')}';
    for (final secret in [email, 'userId', 'accessNeeds', 'mobility', 'routines', 'events']) {
      expect(seen, isNot(contains(secret)), reason: 'donnée privée visible par un contact : $secret');
    }
    await tester.tap(find.text('Planning'));
    await hold(tester, 3);
    expect(find.textContaining('Concert de jazz'), findsNothing);
    await shot(tester, 't10-planning');
    debugPrint('E2E_TOGETHER_JOURNEY ok');
    step('fin');
  });
}
