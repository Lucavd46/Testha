// Vague 7 : espace de modération de Together sur émulateur, contre l'API et PostgreSQL réels.
// La modératrice utilise l'application : vue d'ensemble, file, dossier, prise en charge, décision, historique, levée.
// Le compte « moderation-e2e@test.invalid » est créé par la CI (rôle attribué hors application, comme en réel). Captures y01 à y07.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/design/widgets/common.dart';
import 'package:unlimited/main.dart' as app;

import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('modération : du signalement à la levée de la mesure, dans l’application', (tester) async {
    (await SharedPreferences.getInstance()).clear();
    await const FlutterSecureStorage().deleteAll();
    final moderator = (await testApi('POST', '/auth/login', body: {'email': 'moderation-e2e@test.invalid', 'password': 'TestUnlimited2026'}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: moderator, body: {'onboardingCompleted': true});
    final alias = 'Noa ${DateTime.now().millisecondsSinceEpoch % 100000}';
    final noa = await Peer.create(alias);
    final lina = await Peer.create('Lina');
    await lina.call('POST', '/invitations', body: {'profileId': noa.profileId}, expected: 204);
    await lina.call('POST', '/reports', body: {'profileId': noa.profileId, 'reason': 'SPAM'}, expected: 204);

    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await fill(tester, 'Adresse e-mail', 'moderation-e2e@test.invalid');
    await fill(tester, 'Mot de passe', 'TestUnlimited2026');
    await tapText(tester, 'Se connecter');
    await waitFor(tester, find.text('Profil'));
    await tester.tap(find.text('Profil'));
    await hold(tester, 2);

    // 1. Vue d'ensemble.
    await tapText(tester, 'Modération');
    await waitFor(tester, find.text('Signalements de membres'));
    await shot(tester, 'y01-moderation-accueil');

    // 2. File : le dossier de la bonne personne.
    await tapText(tester, 'Signalements de membres');
    final card = find.ancestor(of: find.text('Profil signalé : $alias'), matching: find.byType(GlassCard));
    await waitFor(tester, find.byType(GlassCard));
    await reveal(tester, card);
    await shot(tester, 'y02-moderation-file');
    await tapText(tester, 'Ouvrir le dossier', within: card);
    await waitFor(tester, find.text('Dossier'));
    await waitFor(tester, find.text('Profil signalé : $alias'));

    // 3. Prise en charge, puis décision motivée.
    await tapText(tester, 'Prendre en charge');
    await waitFor(tester, find.text('Libérer'));
    await shot(tester, 'y03-moderation-dossier');
    await tapText(tester, 'Décider');
    await waitFor(tester, find.text('Votre décision'));
    await tapText(tester, 'Suspendre l’écriture');
    await fill(tester, 'Explication pour la personne', 'Plusieurs invitations répétées ont été signalées.');
    await shot(tester, 'y04-moderation-decision');
    await tapText(tester, 'Enregistrer la décision');
    await waitFor(tester, find.byType(AlertDialog));
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    await waitGone(tester, find.text('Enregistrer la décision'));
    await hold(tester, 2);
    final measure = (await noa.call('GET', ''))['sanction'];
    expect('$measure', contains('RESTRICTION'));

    // 4. Mesures en cours : levée anticipée, lue par la personne.
    await back(tester);
    await waitFor(tester, find.text('Signalements de membres'));
    await tapText(tester, 'Mesures en cours');
    final row = find.ancestor(of: find.text('Personne concernée : $alias'), matching: find.byType(GlassCard));
    await waitFor(tester, find.byType(GlassCard));
    await reveal(tester, row);
    await shot(tester, 'y05-moderation-mesures');
    await tapText(tester, 'Lever la mesure', within: row);
    await waitFor(tester, find.text('Levée'));
    await tester.enterText(find.byType(TextField).first, 'La personne a présenté ses excuses.');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    await shot(tester, 'y06-moderation-levee');
    await tapText(tester, 'Lever la mesure');
    await hold(tester, 2);
    final dialog = find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton));
    if (dialog.evaluate().isNotEmpty) await tester.tap(dialog);
    await waitGone(tester, find.text('Levée'));
    expect('${(await noa.call('GET', ''))['sanction']}', contains('La personne a présenté ses excuses.'));

    // 5. Historique.
    await back(tester);
    await waitFor(tester, find.text('Signalements de membres'));
    await tapText(tester, 'Historique des décisions');
    await waitFor(tester, find.textContaining(alias));
    await shot(tester, 'y07-moderation-historique');
    step('fin');
  });
}
