// Deux téléphones, deux comptes indépendants, une vraie API : Alice et Bruno utilisent chacun l'application.
// Aucune action n'est simulée par l'API : chaque côté attend à l'écran ce que l'autre vient de faire.
// Le rôle et l'étiquette de l'essai (« alice:1234 ») sont déposés par mobile/tool/e2e_duo.sh avant le lancement.
// Captures : a01… sur le téléphone d'Alice, b01… sur celui de Bruno.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/design/widgets/common.dart';
import 'package:unlimited/main.dart' as app;

import 'support.dart';

const _password = 'TestUnlimited2026';
const _long = Duration(minutes: 4);

/// Compte créé à l'écran, puis profil Together (majeur, règles acceptées).
Future<void> _join(WidgetTester tester, {required String alias, required String email, required bool directory, required String prefix}) async {
  await app.main();
  await waitFor(tester, find.text('Se connecter'), timeout: _long);
  await tapText(tester, 'Créer un compte');
  await waitFor(tester, find.text('Prénom ou pseudo'));
  await fill(tester, 'Prénom ou pseudo', alias);
  await fill(tester, 'Adresse e-mail', email);
  await fill(tester, 'Mot de passe', _password);
  await _check(tester, const ['accept-privacy', 'confirm-age']);
  await shot(tester, '${prefix}01-inscription');
  await tapText(tester, 'Créer mon compte');
  await waitFor(tester, find.text('Étape 1 sur 4'));
  await tapText(tester, 'Passer');
  await waitFor(tester, find.text('Planning'));
  await _openTogether(tester);
  await tapText(tester, 'Créer mon profil Together');
  await fill(tester, 'Pseudo', alias);
  await tapText(tester, 'Concerts');
  await reveal(tester, find.byType(DropdownButtonFormField<int>));
  await tester.tap(find.byType(DropdownButtonFormField<int>));
  await waitFor(tester, find.text('Juin'));
  await hold(tester, 1);
  await tester.tap(find.text('Juin').last);
  await hold(tester, 1);
  await fill(tester, 'Année de naissance', '1990');
  if (directory) await tapText(tester, 'Apparaître dans l’annuaire');
  await _check(tester, const ['accept-rules', 'accept-profile']);
  await tapText(tester, 'Enregistrer mon profil');
  await waitFor(tester, find.text(directory ? 'Visible dans l’annuaire' : 'Sur invitation par code uniquement'));
  await shot(tester, '${prefix}02-profil');
}

Future<void> _check(WidgetTester tester, List<String> keys) async {
  for (final key in keys) {
    await reveal(tester, find.byKey(Key(key)));
    await tester.tap(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Checkbox)));
    await hold(tester, 1);
  }
}

Future<void> _openTogether(WidgetTester tester) async {
  await tester.tap(find.text('Profil'));
  await hold(tester, 2);
  await reveal(tester, find.text('Freedom Together'));
  await tester.tap(find.text('Freedom Together'));
  await hold(tester, 2);
}

/// Répète [again] depuis le haut de l'écran, en faisant défiler la liste, jusqu'à ce que [f] apparaisse.
Future<void> _until(WidgetTester tester, Finder f, Future<void> Function() again) async {
  final end = DateTime.now().add(_long);
  while (DateTime.now().isBefore(end)) {
    if (f.evaluate().isNotEmpty) return;
    await again();
    await hold(tester, 2);
    // Liste paresseuse : l'élément attendu peut être plus bas.
    final list = find.byType(Scrollable).first;
    for (var i = 0; i < 8 && f.evaluate().isEmpty; i++) {
      await tester.drag(list, const Offset(0, -300), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 200));
    }
    if (f.evaluate().isNotEmpty) return;
    await tester.drag(list, const Offset(0, 4000), warnIfMissed: false);
    await hold(tester, 1);
  }
  throw TestFailure('Jamais apparu après actualisations : $f');
}

/// Attend ce que fait l'autre téléphone, en touchant « Actualiser » comme le ferait une personne.
Future<void> _refreshUntil(WidgetTester tester, String tooltip, Finder f) => _until(tester, f, () async {
      final button = find.byTooltip(tooltip);
      if (button.evaluate().isNotEmpty) await tester.tap(button.first, warnIfMissed: false);
    });

Future<void> _openThread(WidgetTester tester) async {
  final open = find.byWidgetPredicate((w) => '${w.key}'.contains('open-thread-'));
  await _refreshUntil(tester, 'Actualiser', open);
  await Scrollable.ensureVisible(tester.element(open.first), alignment: 0.5);
  await hold(tester, 1);
  await tester.tap(open.first);
  await hold(tester, 2);
}

Future<void> _say(WidgetTester tester, String text) async {
  await fill(tester, 'Votre message', text);
  await tapText(tester, 'Envoyer');
  await waitFor(tester, find.text(text));
}

/// Le script hôte coupe ou rétablit le réseau du téléphone quand il lit cette étape. Sans script : rien à attendre.
Future<bool> _network(WidgetTester tester, {required bool on}) async {
  if (Platform.environment['DUO'] != null) return false;
  step(on ? 'cmd-reseau-on' : 'cmd-reseau-off');
  final end = DateTime.now().add(const Duration(minutes: 1));
  while (DateTime.now().isBefore(end)) {
    await hold(tester, 1);
    bool up;
    try {
      up = (await httpGet('http://10.0.2.2:3000/health').timeout(const Duration(seconds: 3))).status == 200;
    } catch (_) {
      up = false;
    }
    if (up == on) {
      transition();
      return true;
    }
  }
  throw TestFailure('Le réseau n’a pas été ${on ? 'rétabli' : 'coupé'} par le script');
}

Future<void> _alice(WidgetTester tester, String tag) async {
  final bruno = 'Bruno $tag';
  await _join(tester, alias: 'Alice $tag', email: 'alice-$tag@test.invalid', directory: false, prefix: 'a');

  // Annuaire : Bruno y apparaît parce qu'il l'a choisi, sur son propre téléphone.
  await reveal(tester, find.text('Découvrir des membres'));
  await tester.tap(find.text('Découvrir des membres'));
  await waitFor(tester, find.text('Rechercher un pseudo'));
  await fill(tester, 'Rechercher un pseudo', bruno);
  final person = find.ancestor(of: find.text(bruno), matching: find.byType(GlassCard));
  await _until(tester, person, () => tapText(tester, 'Rechercher'));
  await shot(tester, 'a03-annuaire');
  await tapText(tester, 'Inviter', within: person);
  await hold(tester, 2);
  await back(tester);

  // Conversation à deux écrans.
  await _openThread(tester);
  await _say(tester, 'Salut Bruno, un concert ce mois-ci ?');
  await waitFor(tester, find.text('Oui ! Crée un groupe, je te suis.'), timeout: _long);
  await shot(tester, 'a04-conversation');
  await back(tester);

  // Groupe, sondage, sortie.
  await reveal(tester, find.text('Mes groupes privés'), delta: -200);
  await tester.tap(find.text('Mes groupes privés'));
  await waitFor(tester, find.text('Créer un groupe'));
  await tapText(tester, 'Créer un groupe');
  await fill(tester, 'Nom du groupe', 'Duo $tag');
  await tapText(tester, 'Créer mon groupe');
  await waitFor(tester, find.text('Duo $tag'));
  await tapText(tester, 'Ouvrir le groupe');
  await waitFor(tester, find.text('Sorties collectives'));
  await tapAbove(tester, find.text('Membres'));
  await tapText(tester, 'Inviter un contact');
  await waitFor(tester, find.byType(SimpleDialog));
  await tester.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text(bruno)));
  await waitGone(tester, find.byType(SimpleDialog));
  await _refreshUntil(tester, 'Actualiser le groupe', find.byTooltip('Options pour $bruno'));
  await tapAbove(tester, find.textContaining('Sondages'));
  await tapText(tester, 'Créer un sondage');
  await waitFor(tester, find.text('Nouveau sondage'));
  await tapText(tester, 'Concert');
  await tapText(tester, 'Musée');
  await tapText(tester, 'Envoyer le sondage');
  await waitFor(tester, find.text('Que faisons-nous ?'));
  await tapText(tester, 'Concert');
  await _refreshUntil(tester, 'Actualiser le groupe', find.textContaining('2 participants'));
  await shot(tester, 'a05-sondage-deux-votes');
  await tapText(tester, 'Terminer le sondage');
  await tapText(tester, 'Créer la sortie : Concert');
  await waitFor(tester, find.text('Nouvelle sortie'));
  await fill(tester, 'Lieu public', 'Place Stanislas');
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
  await waitGone(tester, find.text('Nouvelle sortie'));
  await tapAbove(tester, find.text('Sorties'));
  await _refreshUntil(tester, 'Actualiser le groupe', find.textContaining('1 participation'));
  await shot(tester, 'a06-participation-de-bruno');
  await _refreshUntil(tester, 'Actualiser le groupe', find.textContaining('0 participation'));
  await shot(tester, 'a07-retrait-de-bruno');

  // Bruno bloque et signale Alice : elle ne le voit plus nulle part.
  await back(tester);
  await back(tester);
  await _refreshUntil(tester, 'Actualiser', find.text('Mes groupes privés'));
  final gone = DateTime.now().add(_long);
  final thread = find.byWidgetPredicate((w) => '${w.key}'.contains('open-thread-'));
  while (find.text(bruno).evaluate().isNotEmpty || thread.evaluate().isNotEmpty) {
    if (DateTime.now().isAfter(gone)) throw TestFailure('Bruno reste visible après son blocage');
    await tester.tap(find.byTooltip('Actualiser').first, warnIfMissed: false);
    await hold(tester, 4);
  }
  await shot(tester, 'a08-apres-blocage');

  // Le téléphone d'Alice sert ensuite à la modération : déconnexion, puis autre compte sans trace du premier.
  await back(tester);
  await reveal(tester, find.text('Se déconnecter'));
  await tester.tap(find.text('Se déconnecter'));
  await waitFor(tester, find.byType(AlertDialog));
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Se déconnecter')));
  await waitFor(tester, find.text('Se connecter'));
  await shot(tester, 'a09-deconnexion');
  await fill(tester, 'Adresse e-mail', 'moderation-e2e@test.invalid');
  await fill(tester, 'Mot de passe', _password);
  await tapText(tester, 'Se connecter');
  // Premier passage de ce compte : l'accueil de bienvenue peut apparaître.
  final welcome = DateTime.now().add(const Duration(seconds: 40));
  while (find.text('Planning').evaluate().isEmpty && DateTime.now().isBefore(welcome)) {
    await hold(tester, 1);
    if (find.text('Étape 1 sur 4').evaluate().isNotEmpty) await tapText(tester, 'Passer');
  }
  expect(find.textContaining('Alice $tag'), findsNothing, reason: 'trace du compte précédent');
  await tester.tap(find.text('Profil'));
  await hold(tester, 2);
  await tapText(tester, 'Modération');
  await waitFor(tester, find.text('Signalements de membres'));
  await tapText(tester, 'Signalements de membres');
  final card = find.text('Profil signalé : Alice $tag');
  await _refreshUntil(tester, 'Actualiser', card);
  await shot(tester, 'a10-signalement-recu');
}

Future<void> _bruno(WidgetTester tester, String tag) async {
  final alice = 'Alice $tag';
  final email = 'bruno-$tag@test.invalid';
  await _join(tester, alias: 'Bruno $tag', email: email, directory: true, prefix: 'b');

  await _refreshUntil(tester, 'Actualiser', find.text('Accepter'));
  await shot(tester, 'b03-invitation-recue');
  await tapText(tester, 'Accepter');
  await waitGone(tester, find.text('Accepter'));
  await _openThread(tester);
  await waitFor(tester, find.text('Salut Bruno, un concert ce mois-ci ?'), timeout: _long);

  // Réseau coupé pendant la conversation : le message écrit n'est pas perdu, puis il part une seule fois.
  if (await _network(tester, on: false)) {
    await fill(tester, 'Votre message', 'Oui ! Crée un groupe, je te suis.');
    await tapText(tester, 'Envoyer');
    await hold(tester, 14);
    await shot(tester, 'b04-hors-ligne');
    await _network(tester, on: true);
    await hold(tester, 3);
    final retry = find.text('Réessayer');
    if (retry.evaluate().isNotEmpty) {
      await tester.tap(retry.first);
    } else if (find.text('Oui ! Crée un groupe, je te suis.').evaluate().isNotEmpty && find.text('Envoyer').evaluate().isNotEmpty) {
      await tapText(tester, 'Envoyer');
    }
    await hold(tester, 6);
    expect(find.text('Oui ! Crée un groupe, je te suis.'), findsOneWidget, reason: 'message perdu ou envoyé deux fois');
  } else {
    await _say(tester, 'Oui ! Crée un groupe, je te suis.');
  }
  await shot(tester, 'b05-conversation');
  await back(tester);

  // Groupe d'Alice : rejoindre, voter, participer, se retirer.
  await reveal(tester, find.text('Mes groupes privés'), delta: -200);
  await tester.tap(find.text('Mes groupes privés'));
  await _refreshUntil(tester, 'Actualiser les groupes', find.text('Voir l’invitation'));
  await tapText(tester, 'Voir l’invitation');
  await waitFor(tester, find.text('Rejoindre le groupe'));
  await shot(tester, 'b06-invitation-groupe');
  await tapText(tester, 'Rejoindre le groupe');
  await waitFor(tester, find.text('Sorties collectives'));
  await tapAbove(tester, find.textContaining('Sondages'));
  await _refreshUntil(tester, 'Actualiser le groupe', find.text('Que faisons-nous ?'));
  await tapText(tester, 'Concert');
  await hold(tester, 2);
  await shot(tester, 'b07-vote');
  await tapAbove(tester, find.text('Sorties'));
  await _refreshUntil(tester, 'Actualiser le groupe', find.text('Je participe'));
  await tapText(tester, 'Je participe');
  await waitFor(tester, find.text('Votre réponse : je participe'));
  await shot(tester, 'b08-participation');
  // Laisse à l'autre téléphone le temps de voir la participation avant le retrait.
  await hold(tester, 45);
  await tapText(tester, 'Retirer ma réponse');
  await waitFor(tester, find.text('Vous n’avez pas encore répondu'));
  await shot(tester, 'b09-retrait');
  await hold(tester, 45);
  await back(tester);
  await back(tester);

  // Signaler puis bloquer Alice depuis la conversation.
  await _openThread(tester);
  await tester.tap(find.byTooltip('Options pour $alice'));
  await tapText(tester, 'Signaler ce compte');
  await tapText(tester, 'Spam');
  await hold(tester, 2);
  await tester.tap(find.byTooltip('Options pour $alice'));
  await tapText(tester, 'Bloquer ce contact');
  await waitFor(tester, find.byType(AlertDialog));
  await shot(tester, 'b10-blocage');
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
  await waitGone(tester, find.byType(AlertDialog));
  await hold(tester, 3);
  expect(find.byTooltip('Options pour $alice'), findsNothing);
  await back(tester);

  // Session fermée depuis un autre appareil : retour à la connexion, sans données à l'écran.
  final other = (await testApi('POST', '/auth/login', body: {'email': email, 'password': _password}))['accessToken'] as String;
  await testApi('POST', '/me/sessions/revoke-others', token: other);
  await tester.tap(find.text('Accueil'));
  await hold(tester, 2);
  final refresh = find.byTooltip('Actualiser');
  if (refresh.evaluate().isNotEmpty) await tester.tap(refresh.first, warnIfMissed: false);
  await waitFor(tester, find.text('Se connecter'), timeout: const Duration(minutes: 1));
  await shot(tester, 'b11-session-fermee');
  await fill(tester, 'Adresse e-mail', email);
  await fill(tester, 'Mot de passe', _password);
  await tapText(tester, 'Se connecter');
  await waitFor(tester, find.text('Planning'));

  // Suppression du compte, à l'écran : la connexion n'est plus possible.
  await tester.tap(find.text('Profil'));
  await hold(tester, 2);
  await tapText(tester, 'Confidentialité et données');
  await reveal(tester, find.text('Supprimer mon compte'));
  // Le signalement doit d'abord avoir été vu par la modération : il disparaît avec le compte de son auteur.
  await hold(tester, 100);
  await tester.tap(find.text('Supprimer mon compte'));
  await waitFor(tester, find.byType(AlertDialog));
  await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), _password);
  await shot(tester, 'b12-suppression');
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Supprimer')));
  await waitFor(tester, find.text('Se connecter'));
  await testApi('POST', '/auth/login', body: {'email': email, 'password': _password}, expected: 401);
  await shot(tester, 'b13-compte-supprime');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('deux téléphones : invitation, messages, groupe, sondage, sortie, coupure, blocage, modération, suppression', (tester) async {
    final setup = (Platform.environment['DUO'] ?? File('$e2eDir/duo').readAsStringSync()).trim().split(':');
    try {
      (await SharedPreferences.getInstance()).clear();
      await const FlutterSecureStorage().deleteAll();
      await (setup.first == 'alice' ? _alice : _bruno)(tester, setup.last);
      result('ok');
    } catch (e) {
      // Dernier écran, puis cause : lus par le script hôte, l'application tournant sans l'outil flutter.
      step('${setup.first == 'alice' ? 'a' : 'b'}99-echec');
      await hold(tester, 5);
      final texts = find.byType(Text).evaluate().map((x) => (x.widget as Text).data).whereType<String>().take(40).join(' | ');
      result('ECHEC $e\nÀ l’écran : $texts');
      rethrow;
    } finally {
      step('fin');
    }
  }, timeout: const Timeout(Duration(minutes: 30)));
}
