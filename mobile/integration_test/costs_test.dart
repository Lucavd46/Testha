// F27 « Partager les frais d'une sortie équitablement » sur émulateur : Ana à l'écran, Ben et Cléo par de vrais appels à l'API.
// 10 € à trois, accompagnateur exonéré, remboursement confirmé, requête rejouée, soldes à zéro, plafond d'une autre personne invisible.
// Comptes et montants fictifs, captures f2701 à f2708.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/features/together/chat_pane.dart' show newTogetherClientId;
import 'package:unlimited/main.dart' as app;
import 'package:unlimited/router.dart';
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('frais d’une sortie : parts exactes, exonération, remboursement et plafond privé', (tester) async {
    void check(bool ok, String why) {
      if (!ok) throw TestFailure(why);
    }

    final ana = await joinTogether('Ana'), ben = await joinTogether('Ben'), cleo = await joinTogether('Cleo');
    final group = (await testApi('POST', '/together/groups', token: ana.token, body: {'clientId': newTogetherClientId(), 'name': 'Sorties du samedi'}))['id'] as String;
    final g = '/together/groups/$group';
    for (final m in [ben, cleo]) {
      await befriend(ana, m);
      await testApi('POST', '$g/invitations', token: ana.token, expected: 204, body: {'profileId': m.pid});
      await testApi('POST', '$g/accept', token: m.token, expected: 204);
    }
    final outing = (await testApi('POST', '$g/outings', token: ana.token, body: {'clientId': newTogetherClientId(), 'title': 'Concert fictif', 'location': 'Salle fictive', 'startAt': DateTime.now().add(const Duration(days: 3)).toUtc().toIso8601String()}))['id'] as String;
    for (final m in [ana, ben, cleo]) {
      await testApi('PUT', '$g/outings/$outing/rsvp', token: m.token, expected: 204, body: {'decision': 'GOING'});
    }
    final costs = '$g/outings/$outing/costs';
    Future<Map<String, dynamic>> read(TestAccount u) => testApi('GET', costs, token: u.token);
    Map<String, dynamic> person(Map<String, dynamic> v, String name) => (v['people'] as List).cast<Map<String, dynamic>>().firstWhere((p) => p['name'] == name);

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, ana);
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first)).read(routerProvider).push('$g/outings/$outing');
    Future<void> tap(Finder f) async {
      await waitFor(tester, find.byType(Scrollable));
      await reveal(tester, f);
      await tester.tap(f);
      await hold(tester, 1);
    }

    // 1. Ouvrir les comptes avec les personnes qui ont dit venir.
    await waitFor(tester, find.text('Concert fictif'));
    await tap(find.byKey(const Key('open-costs')));
    await waitFor(tester, find.byKey(const Key('costs-start')));
    await shot(tester, 'f2701-ouvrir');
    await tester.tap(find.byKey(const Key('costs-start')));
    await waitFor(tester, find.byKey(const Key('cost-add')));

    // 2. Une personne m'accompagne.
    await tap(find.byKey(const Key('guest-add')));
    await waitFor(tester, find.byKey(const Key('sheet-text')));
    await typeIn(tester, find.byKey(const Key('sheet-text')), 'Mon aidante');
    await tester.tap(find.byKey(const Key('sheet-ok')));
    await waitFor(tester, find.byKey(const Key('person-Mon aidante'), skipOffstage: false));

    // 3. 10 € payés par Ana, l'accompagnatrice exonérée : les parts et les lecteurs, avant d'enregistrer.
    await tester.tap(find.byKey(const Key('cost-add')));
    await waitFor(tester, find.byKey(const Key('cost-label')));
    await typeIn(tester, find.byKey(const Key('cost-label')), 'Billets fictifs');
    await typeIn(tester, find.descendant(of: find.byKey(const Key('cost-amount')), matching: find.byType(TextField)), '10');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    await tap(find.byKey(const Key('part-Mon aidante')));
    await waitFor(tester, find.text('Exonérer'));
    await tester.tap(find.text('Exonérer'));
    await waitGone(tester, find.text('Exonérer'));
    await shot(tester, 'f2702-repartition');
    await tap(find.byKey(const Key('cost-check')));
    await waitFor(tester, find.text('3,34 €'));
    check(find.text('3,33 €').evaluate().length == 2 && find.text('exonéré·e').evaluate().length == 1, 'Parts inattendues');
    check(((await read(ana))['expenses'] as List).isEmpty, 'Rien ne doit être enregistré avant la validation');
    await shot(tester, 'f2703-parts-avant-validation');
    await tester.tap(find.byKey(const Key('sheet-save')));
    await waitFor(tester, find.byKey(const Key('cost-add')));
    await waitFor(tester, find.byKey(const Key('expense-Billets fictifs'), skipOffstage: false));
    // La page garde sa place : remonter jusqu'au solde.
    await reveal(tester, find.byKey(const Key('my-balance')), delta: -200);
    check(tester.widget<Text>(find.byKey(const Key('my-balance'))).data == 'On vous doit 6,66 €', 'Solde inattendu');
    await shot(tester, 'f2704-comptes');

    // 4. Ben note son remboursement, deux fois la même requête ; Cléo fixe un plafond que personne d'autre ne lit.
    final v = await read(ben);
    final pay = {'change': {'op': 'payment', 'id': newTogetherClientId(), 'fromId': person(v, 'Ben')['id'], 'toId': person(v, 'Ana')['id'], 'cents': 333, 'currency': 'EUR', 'on': DateTime.now().toIso8601String().substring(0, 10)}};
    await testApi('POST', '$costs/changes', token: ben.token, body: pay);
    final again = await testApi('POST', '$costs/changes', token: ben.token, body: pay);
    check((again['payments'] as List).length == 1, 'Le remboursement rejoué ne doit compter qu’une fois');
    await testApi('PUT', '$costs/private', token: cleo.token, body: {'capCents': 317, 'items': []});
    for (final u in [ana, ben]) {
      check(!jsonEncode(await read(u)).contains('317'), 'Le plafond de Cléo est lisible par une autre personne');
    }
    await tester.tap(find.byTooltip('Actualiser les frais'));
    await waitFor(tester, find.textContaining('Oui, bien reçu', skipOffstage: false));
    await reveal(tester, find.textContaining('Oui, bien reçu'));
    await shot(tester, 'f2705-a-confirmer');
    await tester.tap(find.textContaining('Oui, bien reçu'));
    await waitGone(tester, find.textContaining('Oui, bien reçu', skipOffstage: false));
    await reveal(tester, find.byKey(const Key('my-balance')), delta: -200);
    await waitFor(tester, find.descendant(of: find.byKey(const Key('my-balance')), matching: find.text('On vous doit 3,33 €'), matchRoot: true));
    final after = await read(ana);
    final sum = [for (final p in after['people'] as List) for (final b in (p as Map)['balances'] as List) (b as Map)['cents'] as int].fold(0, (a, b) => a + b);
    check(sum == 0 && person(after, 'Ben')['balanceText'] == 'à jour', 'Soldes inattendus : $sum');

    // 5. Approuver, puis corriger : l'ancienne version reste lisible et l'accord est à redonner.
    await tap(find.byKey(const Key('approve')));
    await waitFor(tester, find.byKey(const Key('approval-now')));
    await tap(find.byKey(const Key('expense-Billets fictifs')));
    await waitFor(tester, find.text('Payée par Ana.'));
    await tap(find.byKey(const Key('expense-edit')));
    await waitFor(tester, find.byKey(const Key('cost-amount')));
    await typeIn(tester, find.descendant(of: find.byKey(const Key('cost-amount')), matching: find.byType(TextField)), '13');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    await tap(find.byKey(const Key('cost-check')));
    await waitFor(tester, find.text('4,34 €'));
    await typeIn(tester, find.byKey(const Key('cost-reason')), 'Frais de vestiaire oubliés');
    await tester.tap(find.byKey(const Key('sheet-save')));
    await waitFor(tester, find.textContaining('Version 1', skipOffstage: false));
    await reveal(tester, find.textContaining('Version 1'));
    await shot(tester, 'f2706-correction-lisible');
    await back(tester);
    await reveal(tester, find.byKey(const Key('approval-before')), delta: -200);
    await shot(tester, 'f2707-accord-a-redonner');

    // 6. Mon plafond, pour moi seul.
    await tap(find.byKey(const Key('cap-edit')));
    await waitFor(tester, find.byKey(const Key('amount')));
    await typeIn(tester, find.descendant(of: find.byKey(const Key('amount')), matching: find.byType(TextField)), '20');
    await tester.tap(find.byKey(const Key('sheet-save')));
    await waitFor(tester, find.byKey(const Key('cap-text'), skipOffstage: false));
    await reveal(tester, find.byKey(const Key('cap-text')));
    check(tester.widget<Text>(find.byKey(const Key('cap-text'))).data == 'Il vous reste 15,66 € sur 20,00 €.', 'Plafond inattendu');
    await shot(tester, 'f2708-mon-plafond');
    result('F27 : 10 € à trois au centime près, aidante exonérée, remboursement confirmé, soldes à zéro, plafond d’une autre personne invisible');
    step('fin');
  });
}
