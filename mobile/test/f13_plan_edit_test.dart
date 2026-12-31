import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/features/assistant/assistant_screen.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F13 « Modifier ce plan ». Fixture : réponses réelles du serveur, lieux, lignes et spectacles fictifs.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Map<String, dynamic> _bubble(String text, Map<String, dynamic> payload) => {
      'conversationId': 'c1',
      'reply': {'id': 'm', 'role': 'assistant', 'content': text, 'payload': payload, 'createdAt': '2027-01-14T09:00:00Z'},
      'engine': 'local',
    };

void main() {
  const route = '/plans/p/edit';

  group('accessibilité', () {
    for (final scenario in ['empty', 'chain', 'stale', 'refused', 'choice']) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$scenario, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, repoOverride: FakeRepository()..editScenario = scenario, size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectAccessibleScreen(tester);
          h.dispose();
        });
      }
    }
  });

  testWidgets('depuis le plan : ami·e·s ajouté·e·s, aperçu avant et après, application, invitation à préparer', (tester) async {
    final h = await pumpApp(tester, location: '/plans/p', repoOverride: FakeRepository()..planJson = (fixture('plan_v8')..['date'] = DateTime.now().add(const Duration(days: 2)).toUtc().toIso8601String()));
    await _tap(tester, find.byKey(const Key('plan-edit')));
    expect(find.byKey(const Key('edit-apply')), findsNothing);
    h.repo.nextEdit = 'chain';
    await _tap(tester, find.byKey(const Key('edit-friends')));
    await tester.tap(find.byTooltip('Augmenter : Nombre d’ami·e·s'));
    await tester.pump();
    await tester.tap(find.byTooltip('Augmenter : Nombre d’ami·e·s'));
    await tester.pump();
    await tester.tap(find.text('Voir l’aperçu'));
    await tester.pumpAndSettle();
    expect(h.repo.editOps.single, [{'type': 'friends', 'count': 2}]);
    expect(h.repo.editCalls.last, 'add:0');
    expect(find.text('Avant : samedi 16 janvier'), findsOneWidget);
    expect(find.text('Après : vendredi 15 janvier'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Jour. Avant : samedi 16 janvier. Après : vendredi 15 janvier.')), findsOneWidget);
    expect(find.byKey(const Key('edit-locked')), findsOneWidget);
    expect(find.textContaining('Rien n’est envoyé à personne'), findsOneWidget);
    await tester.tap(find.byKey(const Key('edit-apply')));
    await tester.pumpAndSettle();
    expect(h.repo.editCalls.last, 'apply:${(fixture('plan_edit')['chain']['edit'] as Map)['previewId']}');
    expect(find.text('Brouillon à jour'), findsOneWidget);
    expect(find.text('Rien n’a été envoyé.'), findsOneWidget);
    expect(find.byKey(const Key('edit-invite')), findsOneWidget);
    await tester.tap(find.text('Ouvrir le plan'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plan-edit'), skipOffstage: false), findsOneWidget);
  });

  testWidgets('reprise : l’aperçu commencé est retrouvé ; annuler le dernier changement envoie sa version', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: FakeRepository()..editScenario = 'chain'..nextEdit = 'move');
    await _tap(tester, find.byKey(const Key('edit-undo')));
    expect(h.repo.editCalls, ['read', 'undo:4']);
    expect(find.byKey(const Key('row-friends')), findsNothing);
  });

  testWidgets('partir plus tôt, garder le lieu : mêmes opérations que les phrases', (tester) async {
    final h = await pumpApp(tester, location: route);
    await _tap(tester, find.byKey(const Key('edit-departure')));
    await tester.tap(find.text('20 minutes plus tôt'));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('lock-place')));
    expect(h.repo.editOps, [[{'type': 'departure', 'minutes': 20}], [{'type': 'lock', 'field': 'place', 'on': true}]]);
    expect(h.repo.editCalls.last, 'add:1');
  });

  testWidgets('concert sans séance ce jour-là : une question, et « ne rien changer » ne change rien', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: FakeRepository()..editScenario = 'choice');
    expect(find.textContaining('Je ne déplace pas un événement'), findsOneWidget);
    expect(find.byKey(const Key('edit-apply')), findsNothing);
    await tester.tap(find.byKey(const Key('edit-keep')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit-choice')), findsNothing);
    expect(h.repo.editOps, isEmpty);
    // L'heure d'un événement ne se choisit pas.
    expect(find.byKey(const Key('edit-time')), findsNothing);
  });
  testWidgets('la réponse à la question envoie ses opérations telles quelles', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: FakeRepository()..editScenario = 'choice');
    await _tap(tester, find.textContaining('Même spectacle'));
    expect(h.repo.editOps.single, ((fixture('plan_edit')['choice']['choice'] as Map)['options'] as List).first['ops']);
  });

  testWidgets('soin chevauché : raison dite, aucune application possible', (tester) async {
    await pumpApp(tester, location: route, repoOverride: FakeRepository()..editScenario = 'refused');
    expect(find.text('Impossible en l’état'), findsOneWidget);
    expect(find.textContaining('n’est jamais déplacé'), findsOneWidget);
    expect(find.byKey(const Key('edit-apply')), findsNothing);
  });

  testWidgets('plan changé ailleurs pendant la lecture : refus, aperçu à recalculer, puis à relire', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: FakeRepository()..editScenario = 'chain');
    h.repo
      ..editError = ApiException(409, 'edit_stale', 'Votre plan a changé depuis cet aperçu : recalculez-le. Rien n’a été appliqué.')
      ..editScenario = 'stale';
    await tester.tap(find.byKey(const Key('edit-apply')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit-stale')), findsOneWidget);
    expect(find.byKey(const Key('edit-apply')), findsNothing);
    h.repo.nextEdit = 'chain';
    await _tap(tester, find.byKey(const Key('edit-rebase')));
    expect(h.repo.editCalls.where((c) => c.startsWith('apply')), hasLength(1));
    expect(find.byKey(const Key('edit-apply')), findsOneWidget);
  });

  testWidgets('coupure réseau : message, aperçu gardé, nouvel essai avec la même empreinte', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: FakeRepository()..editScenario = 'chain');
    h.repo.editError = ApiException(0, 'network', 'Pas de connexion');
    await tester.tap(find.byKey(const Key('edit-apply')));
    await tester.pumpAndSettle();
    expect(find.text('Pas de connexion'), findsOneWidget);
    await tester.tap(find.byKey(const Key('edit-apply')));
    await tester.pumpAndSettle();
    final applied = h.repo.editCalls.where((c) => c.startsWith('apply')).toList();
    expect(applied, hasLength(2));
    expect(applied.toSet(), hasLength(1));
    expect(find.byKey(const Key('edit-done')), findsOneWidget);
  });

  testWidgets('plan validé : un nouveau brouillon, et l’original reste au planning', (tester) async {
    await pumpApp(tester, location: route, repoOverride: FakeRepository()..editScenario = 'chain'..editReplaces = 'p');
    await tester.tap(find.byKey(const Key('edit-apply')));
    await tester.pumpAndSettle();
    expect(find.text('Nouveau brouillon prêt'), findsOneWidget);
    expect(find.textContaining('reste dans votre planning'), findsOneWidget);
  });

  testWidgets('Copilot : le plan dont on parle est affiché, envoyé une fois ; aperçu et réponses courtes', (tester) async {
    final repo = FakeRepository()
      ..nextReply = _bubble('Aperçu : rien n’est encore enregistré.', {
        'type': 'plan_edit', 'planId': 'p', 'open': true, 'verdict': 'ok',
        'rows': [{'label': 'Jour', 'before': 'samedi 16 janvier', 'after': 'vendredi 15 janvier'}], 'quickReplies': ['Applique', 'Annule ce changement'],
      });
    await pumpApp(tester, location: '/assistant?planId=p', repoOverride: repo);
    expect(find.byKey(const Key('about-plan')), findsOneWidget);
    await _tap(tester, find.text('Même sortie vendredi'));
    expect(repo.calls, containsAllInOrder(['chat:Même sortie vendredi', 'chatPlan:p']));
    expect(find.text('Après : vendredi 15 janvier'), findsOneWidget);
    repo.nextReply = _bubble('Changement annulé. Votre plan est comme avant.', {'type': 'question', 'question': '', 'quickReplies': <String>[]});
    await _tap(tester, find.text('Annule ce changement'));
    expect(repo.calls.where((c) => c.startsWith('chatPlan')), hasLength(1));
    // Les réponses courtes d'un ancien message ne sont plus proposées.
    expect(find.text('Applique'), findsNothing);
  });

  testWidgets('changement de compte : ni conversation ni plan de l’ancien compte', (tester) async {
    final h = await pumpApp(tester, location: '/assistant?planId=p');
    await _tap(tester, find.text('Garde la salle'));
    expect(find.text('Garde la salle'), findsWidgets);
    h.container.read(sessionExpiredProvider.notifier).bump();
    await tester.pumpAndSettle();
    expect(find.text('Se connecter'), findsWidgets);
    // L'écran entier est retiré, pas seulement caché : rien ne revient avec le compte suivant.
    expect(find.byType(AssistantScreen, skipOffstage: false), findsNothing);
    expect(find.text('Garde la salle', skipOffstage: false), findsNothing);
  });
}
