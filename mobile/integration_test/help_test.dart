// F16 « Organiser l'aide humaine » sur émulateur, avec deux comptes réels dans la même application, l'un après l'autre.
// Camille demande une aide chaque vendredi, déplace le deuxième seulement, retire l'accès ; Sam répond, puis retrouve son ancien lien fermé.
// Comptes fictifs, captures f1601 à f1609.
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/core/auth/auth_controller.dart';
import 'package:unlimited/main.dart' as app;
import 'package:unlimited/router.dart';
import 'support.dart';

const _password = 'TestUnlimited2026';
final _random = Random();

typedef _User = ({String token, String pid, String email});
Future<_User> _join(String alias) async {
  final email = '${alias.toLowerCase()}-${DateTime.now().microsecondsSinceEpoch}${_random.nextInt(99)}@test.invalid';
  final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': _password, 'displayName': alias, 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
  final version = (await testApi('GET', '/me/consents/needs', token: token))['version'];
  await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': version, 'city': 'Paris', 'onboardingCompleted': true});
  final me = await testApi('PUT', '/together/me', token: token, body: {'alias': alias, 'interests': <String>[], 'discoverable': false, 'acceptPublicProfile': true, ...togetherConsent});
  return (token: token, pid: me['id'] as String, email: email);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('aide humaine : série, exception, réponse, accès retiré', (tester) async {
    final camille = await _join('Camille'), sam = await _join('Sam');
    await testApi('POST', '/together/invitations', token: camille.token, expected: 204, body: {'profileId': sam.pid});
    final link = ((await testApi('GET', '/together', token: sam.token))['connections'] as List).first as Map;
    await testApi('POST', '/together/connections/${link['id']}/accept', token: sam.token, expected: 204);

    ProviderContainer scope() => ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
    Future<void> open(String path) async {
      scope().read(routerProvider).push(path);
      await hold(tester, 3);
    }
    Future<void> login(_User u) async {
      await waitFor(tester, find.text('Se connecter'));
      await typeIn(tester, find.widgetWithText(TextField, 'Adresse e-mail'), u.email);
      await typeIn(tester, find.widgetWithText(TextField, 'Mot de passe'), _password);
      FocusManager.instance.primaryFocus?.unfocus();
      await hold(tester, 1);
      await tester.tap(find.text('Se connecter'));
      await waitFor(tester, find.text('Accueil'));
      await hold(tester, 2);
    }
    Future<Map<String, dynamic>> need() async => ((await testApi('GET', '/life/help', token: camille.token))['items'] as List).single as Map<String, dynamic>;

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await login(camille);

    // 1. Depuis le planning : une aide chaque semaine. Enregistrer n'envoie rien.
    await tester.tap(find.text('Planning'));
    await waitFor(tester, find.text('Organiser'));
    await tester.tap(find.text('Organiser'));
    await waitFor(tester, find.text('Aide humaine'));
    await shot(tester, 'f1601-organiser');
    await tester.tap(find.text('Aide humaine'));
    await waitFor(tester, find.byKey(const Key('help-new')));
    await tester.tap(find.byKey(const Key('help-new')));
    await hold(tester, 2);
    await typeIn(tester, find.widgetWithText(TextField, 'Tâche'), 'Aide au coucher');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    await tester.tap(find.byKey(const Key('help-rhythm')));
    await hold(tester, 1);
    await tester.tap(find.text('Chaque semaine').last);
    await hold(tester, 1);
    await shot(tester, 'f1602-besoin');
    await tester.tap(find.byKey(const Key('help-save')));
    await waitFor(tester, find.text('Prochaines dates'));
    await waitFor(tester, find.textContaining('personne pour le moment'));
    await shot(tester, 'f1603-a-couvrir');
    expect((await testApi('GET', '/together/help/received', token: sam.token))['items'], isEmpty);

    // 2. Une seule personne, après aperçu.
    await tester.tap(find.byKey(const Key('help-ask')));
    await waitFor(tester, find.text('À qui demander ?'));
    await tester.tap(find.text('Sam').last);
    await waitFor(tester, find.text('Avant le début de l’aide'));
    await tester.tap(find.text('Avant le début de l’aide'));
    await waitFor(tester, find.text('Ce que Sam lira'));
    await shot(tester, 'f1604-apercu');
    expect((await testApi('GET', '/together/help/received', token: sam.token))['items'], isEmpty);
    await tester.tap(find.byKey(const Key('help-send')));
    await waitFor(tester, find.textContaining('réponse attendue'));
    final ask = (((await need())['asks'] as List).single as Map)['id'] as String;

    // 3. Sam se connecte à sa place et accepte à l'écran.
    await scope().read(authProvider.notifier).logout();
    await login(sam);
    await open('/help/$ask');
    await waitFor(tester, find.byKey(const Key('help-yes')));
    await shot(tester, 'f1605-demande-recue');
    await reveal(tester, find.byKey(const Key('help-yes')));
    await tester.tap(find.byKey(const Key('help-yes')));
    // La liste était descendue jusqu'au bouton : l'état se lit en haut de l'écran.
    await waitFor(tester, find.textContaining('le verra dans l’application'));
    await reveal(tester, find.text('Vous avez accepté. Merci.'), delta: -200);
    await shot(tester, 'f1606-accepte');

    // 4. Camille déplace la deuxième date seulement ; l'accord de Sam ne vaut pas pour la nouvelle heure.
    await scope().read(authProvider.notifier).logout();
    await login(camille);
    final n = await need();
    final dates = [for (final s in n['slots'] as List) (s as Map)['date'] as String];
    await open('/life/help/${n['id']}');
    final slot = find.byKey(Key('slot-${dates[1]}'));
    await reveal(tester, slot);
    await tester.tap(slot);
    await waitFor(tester, find.text('Changer l’horaire'));
    await tester.tap(find.text('Changer l’horaire'));
    await waitFor(tester, find.text('OK'));
    await tester.tap(find.text('OK'));
    await waitFor(tester, find.text('Heure de début'));
    await hold(tester, 1);
    await typeIn(tester, find.byType(TextField).first, '11');
    await tester.tap(find.text('OK'));
    await waitFor(tester, find.text('Déplacer'));
    await tester.tap(find.text('Déplacer'));
    await waitFor(tester, find.textContaining('nouvel horaire à confirmer'));
    await hold(tester, 4);
    await shot(tester, 'f1607-une-seule-date');
    final after = [for (final s in (await need())['slots'] as List) s as Map];
    expect([for (final s in after.take(4)) s['state']], ['COVERED', 'PENDING', 'COVERED', 'COVERED']);
    expect([for (final s in after.take(4)) s['moved']], [false, true, false, false]);
    expect(DateTime.parse(after[1]['startAt'] as String).toLocal().hour, 11);

    // 5. Accès retiré : le créneau redevient à couvrir, l'ancien lien de Sam est fermé.
    await reveal(tester, find.byTooltip('Retirer l’accès de Sam'));
    await tester.tap(find.byTooltip('Retirer l’accès de Sam'));
    await waitFor(tester, find.text('Retirer'));
    await tester.tap(find.text('Retirer'));
    await hold(tester, 4);
    expect({for (final s in (await need())['slots'] as List) (s as Map)['state']}, {'TO_COVER'});
    await reveal(tester, find.text('Prochaines dates'), delta: -200);
    await shot(tester, 'f1608-acces-retire');
    await scope().read(authProvider.notifier).logout();
    await login(sam);
    await open('/help/$ask');
    await waitFor(tester, find.textContaining('introuvable'));
    expect(find.textContaining('Aide au coucher'), findsNothing);
    await shot(tester, 'f1609-ancien-lien');
    result('F16 : aide chaque semaine, une seule date déplacée, accès retiré et ancien lien fermé, deux comptes');
  });
}
