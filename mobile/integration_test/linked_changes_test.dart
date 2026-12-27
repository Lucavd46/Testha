// F29 « Utiliser le Copilot pour plusieurs actions liées » sur émulateur : une phrase, trois actions, une limite de retour,
// une sortie changée par l'organisateur sur un autre compte, puis un message envoyé par la personne elle-même.
// Lieu de démonstration (fictif), captures f2901 à f2908.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/features/together/chat_pane.dart' show newTogetherClientId;
import 'package:unlimited/main.dart' as app;
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('trois actions liées, dernier retour, sortie changée par un membre, message envoyé à la main', (tester) async {
    final alice = await joinTogether('Alice'), bob = await joinTogether('Bob');
    await testApi('PATCH', '/me/profile', token: alice.token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: alice.token))['version'], 'mobilityModes': ['electric_wheelchair'], 'transportPrefs': ['adapted_transport'], 'sensitive': {'returnBy': '22:15'}});
    await befriend(bob, alice);
    final group = (await testApi('POST', '/together/groups', token: bob.token, body: {'clientId': newTogetherClientId(), 'name': 'Sorties du samedi'}))['id'] as String;
    final path = '/together/groups/$group';
    await testApi('PUT', '$path/settings', token: bob.token, expected: 204, body: {'membersCanPropose': true});
    await testApi('POST', '$path/invitations', token: bob.token, expected: 204, body: {'profileId': alice.pid});
    await testApi('POST', '$path/accept', token: alice.token, expected: 204);

    // Le plan d'Alice, à 19 h 30, puis la sortie du groupe née de ce plan.
    final place = ((await testApi('GET', '/places?q=Lucioles', token: alice.token))['items'] as List).first as Map;
    final d = DateTime.now().add(const Duration(days: 9));
    String two(int n) => '$n'.padLeft(2, '0');
    final ask = {'placeId': place['id'], 'date': '${d.year}-${two(d.month)}-${two(d.day)}', 'startTime': '19:30', 'door': {'leaveAt': '21:30', 'tripMinutes': 30}};
    final proposal = ((await testApi('POST', '/planner/outing-checks', token: alice.token, body: ask))['proposals'] as List).first as Map;
    final saved = await testApi('POST', '/planner/outing-checks/save', token: alice.token, expected: 201, body: {...ask, 'proposalId': proposal['id']});
    final id = ((saved['plan'] ?? saved) as Map)['id'] as String;
    final start = DateTime(d.year, d.month, d.day, 19, 30);
    Map<String, Object?> slot(int days) => {'startAt': start.add(Duration(days: days)).toUtc().toIso8601String(), 'endAt': start.add(Duration(days: days, hours: 2)).toUtc().toIso8601String(), 'placeId': place['id']};
    final meet = (await testApi('POST', '$path/meets', token: alice.token, expected: 201, body: {'clientId': newTogetherClientId(), 'title': 'Dîner du samedi', 'planId': id, 'options': [slot(0), slot(1)]}))['id'];
    final option = (((await testApi('GET', '$path/meets/$meet', token: alice.token))['options'] as List).first as Map)['id'];
    final outing = (await testApi('POST', '$path/meets/$meet/choose', token: alice.token, expected: 201, body: {'optionId': option, 'withoutAnswers': true}))['outingId'];
    Future<List> messages() async => (await testApi('GET', '$path/messages', token: bob.token))['messages'] as List;
    Future<String> planStart() async => (await testApi('GET', '/planner/plans/$id', token: alice.token))['date'] as String;
    final before = await planStart();

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, alice);
    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 2);
    }

    // 1. Une phrase, trois actions.
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/assistant?planId=$id');
    await waitFor(tester, find.byKey(const Key('about-plan')));
    await typeIn(tester, find.byType(TextField).last, 'Décale le restaurant de 30 minutes, garde mon retour et prépare un message pour le groupe');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    await tester.tap(find.byTooltip('Envoyer'));
    await waitGone(tester, find.bySemanticsLabel('Le Copilot réfléchit'));
    await hold(tester, 3);
    await shot(tester, 'f2901-phrase');
    await tap(find.text('Ouvrir l’aperçu').last);
    await waitFor(tester, find.byKey(const Key('edit-preview')));
    await reveal(tester, find.byKey(const Key('action-0.0')));
    await shot(tester, 'f2902-trois-actions');
    await reveal(tester, find.byKey(const Key('edit-group-text')));
    await shot(tester, 'f2903-consequences');

    // 2. Sans le retour gardé, l'heure limite serait dépassée : deux issues, aucune application.
    await tap(find.byKey(const Key('action-0.0')), delta: -200);
    await waitFor(tester, find.byKey(const Key('repair-0')));
    expect(find.byKey(const Key('edit-apply')), findsNothing);
    expect(find.text('Renoncer au changement d’heure'), findsOneWidget);
    await reveal(tester, find.byKey(const Key('repair-0')), delta: -200);
    await shot(tester, 'f2904-retour-manque');
    await tap(find.byKey(const Key('action-0.0')));
    await waitFor(tester, find.byKey(const Key('edit-apply')));

    // 3. L'organisateur change la sortie pendant ce temps : refus, différence, recalcul.
    final moved = start.add(const Duration(minutes: 45)).toUtc().toIso8601String();
    await testApi('PUT', '$path/outings/$outing', token: bob.token, body: {'startAt': moved});
    await tester.tap(find.byKey(const Key('edit-apply')));
    await waitFor(tester, find.byKey(const Key('edit-stale')));
    expect(find.text('Ce qui a changé ailleurs'), findsOneWidget);
    await shot(tester, 'f2905-change-ailleurs');
    expect(await planStart(), before);
    await tap(find.byKey(const Key('edit-rebase')));
    await waitFor(tester, find.byKey(const Key('edit-apply')));
    await hold(tester, 1);

    // 4. Appliqué au plan seulement ; le message attend.
    await tester.tap(find.byKey(const Key('edit-apply')));
    await waitFor(tester, find.byKey(const Key('edit-done')));
    await shot(tester, 'f2906-message-pret');
    expect(DateTime.parse(await planStart()).difference(DateTime.parse(before)), const Duration(minutes: 30));
    expect(await messages(), isEmpty);
    final out = await testApi('GET', '$path/outings/$outing', token: bob.token);
    expect(DateTime.parse(((out['outing'] ?? out) as Map)['startAt'] as String), DateTime.parse(moved));

    // 5. Relu dans la discussion, envoyé par Alice, une seule fois.
    await tap(find.byKey(const Key('message-open')));
    await waitFor(tester, find.widgetWithText(FilledButton, 'Envoyer'));
    await shot(tester, 'f2907-relire');
    expect(await messages(), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await waitFor(tester, find.text('Message envoyé'));
    await shot(tester, 'f2908-envoye');
    expect((await messages()).single['content'], contains('à 20 h 00, au lieu de 19 h 30'));
    expect((await testApi('GET', '/planner/plans/$id/edit', token: alice.token))['pendingMessage'], isNull);
    result('F29 : trois actions d’une phrase, retour gardé, dernier retour protégé, changement d’un membre montré et conservé, un seul message envoyé à la main');
    step('fin');
  });
}
