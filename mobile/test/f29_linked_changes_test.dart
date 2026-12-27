import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/together_models.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F29 « Plusieurs actions liées ». Fixture : réponses réelles du serveur, lieux, lignes et groupe fictifs.
FakeRepository _repo(String scenario) => FakeRepository()
  ..editFixture = 'linked_changes'
  ..editScenario = scenario
  ..groups = [const TogetherGroup(id: '00000000-0000-4000-8000-000000000029', name: 'Sorties du samedi', owner: _me, isOwner: true, state: 'ACTIVE', memberCount: 1, outings: [], members: [TogetherGroupMember(id: 'm1', profile: _me, mine: true, isOwner: true, state: 'ACTIVE')])];
const _me = TogetherProfile(id: 'p1', alias: 'Fictif', interests: []);
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _text = 'Je propose un changement pour « Table fictive » : samedi 16 janvier à 20 h 00, au lieu de 19 h 30. Est-ce que cela vous convient ?';

void main() {
  const route = '/plans/p/edit';

  group('accessibilité', () {
    for (final scenario in ['linked', 'unchecked', 'stale', 'pending']) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$scenario, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, repoOverride: _repo(scenario), size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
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

  testWidgets('trois actions liées : avant et après, retour gardé, conséquences et message à relire', (tester) async {
    await pumpApp(tester, location: route, repoOverride: _repo('linked'), size: const Size(412, 5000));
    for (final a in ['Garder le retour', 'Commencer 30 min plus tard', 'Préparer un message pour le groupe']) {
      expect(find.widgetWithText(CheckboxListTile, a), findsOneWidget);
    }
    expect(find.text('Avant : 19 h 30'), findsOneWidget);
    expect(find.text('Après : 20 h 00'), findsOneWidget);
    expect(find.textContaining('Vous gardez : retour'), findsOneWidget);
    expect(find.textContaining('Vous restez 1 h 45 sur place, au lieu de 2 h.'), findsOneWidget);
    expect(find.textContaining('reste prévue samedi 16 janvier à 19 h 30'), findsOneWidget);
    expect(find.text('« $_text »'), findsOneWidget);
    expect(find.byKey(const Key('edit-apply')), findsOneWidget);
  });

  testWidgets('décocher envoie la référence et la version ; l’issue proposée remplace le changement refusé', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: _repo('linked')..nextEdit = 'unchecked', size: const Size(412, 5000));
    await _tap(tester, find.byKey(const Key('action-0.0')));
    expect(h.repo.editCalls.last, 'set:1:0.0=false');
    expect(find.textContaining('manquer le dernier trajet publié'), findsOneWidget);
    expect(find.byKey(const Key('edit-apply')), findsNothing);
    await _tap(tester, find.byKey(const Key('repair-0')));
    expect(h.repo.editOps.single, [{'type': 'leave', 'at': '21:50'}]);
    await _tap(tester, find.text('Renoncer au changement d’heure'));
    expect(h.repo.editCalls.last, 'set:2:0.1=false');
  });

  testWidgets('un membre a changé la sortie : la différence est montrée avant de recalculer', (tester) async {
    await pumpApp(tester, location: route, repoOverride: _repo('stale'));
    expect(find.text('Ce qui a changé ailleurs'), findsOneWidget);
    expect(find.text('Après : samedi 16 janvier à 20 h 15, Table fictive'), findsOneWidget);
    expect(find.byKey(const Key('edit-apply')), findsNothing);
    expect(find.byKey(const Key('edit-rebase')), findsOneWidget);
  });

  testWidgets('sans Copilot : le même message et le même retour gardé par des boutons', (tester) async {
    final h = await pumpApp(tester, location: route, size: const Size(412, 4000));
    await _tap(tester, find.byKey(const Key('edit-message')));
    await _tap(tester, find.byKey(const Key('lock-home')));
    expect(h.repo.editOps, [[{'type': 'message', 'on': true}], [{'type': 'lock', 'field': 'home', 'on': true}]]);
  });

  testWidgets('après application : le message est relu dans la discussion, envoyé par la personne, avec son identifiant même retouché', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: _repo('linked')..editMessage = true);
    await tester.tap(find.byKey(const Key('edit-apply')));
    await tester.pumpAndSettle();
    expect(find.text('Message prêt, pas envoyé'), findsOneWidget);
    expect(h.repo.groupSent, isEmpty);
    await _tap(tester, find.byKey(const Key('message-open')));
    expect(find.widgetWithText(TextField, _text), findsOneWidget);
    expect(h.repo.groupSent, isEmpty);
    await tester.enterText(find.widgetWithText(TextField, _text), 'On dîne à 20 h ?');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await tester.pumpAndSettle();
    final id = ((fixture('linked_changes')['applied'] as Map)['message'] as Map)['clientId'];
    expect(h.repo.groupSent.single, (id, 'On dîne à 20 h ?'));
  });

  testWidgets('texte déjà commencé dans le groupe : jamais remplacé sans accord', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: _repo('pending'));
    await _tap(tester, find.byKey(const Key('message-open')));
    await tester.enterText(find.widgetWithText(TextField, _text), 'Mon texte à moi');
    await tester.pump();
    h.router.pop();
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('message-open')));
    expect(find.textContaining('« Mon texte à moi »'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prepared-message')), findsOneWidget);
  });

  testWidgets('discussion jamais chargée : on la quitte sans erreur, le message préparé reste', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: _repo('pending')..groups = []);
    await _tap(tester, find.byKey(const Key('message-open')));
    expect(find.widgetWithText(TextField, _text), findsNothing);
    h.router.pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('prepared-message')), findsOneWidget);
  });

  testWidgets('message retrouvé après une fermeture, puis écarté', (tester) async {
    final h = await pumpApp(tester, location: route, repoOverride: _repo('pending'));
    expect(find.byKey(const Key('prepared-message')), findsOneWidget);
    await _tap(tester, find.byKey(const Key('message-drop')));
    expect(h.repo.editCalls, isNot(contains('drop')));
    await tester.tap(find.text('Effacer le texte'));
    await tester.pumpAndSettle();
    expect(h.repo.editCalls, contains('drop'));
    expect(find.byKey(const Key('prepared-message')), findsNothing);
  });
}
