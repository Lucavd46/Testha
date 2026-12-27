import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/design/labels.dart';
import 'package:unlimited/features/help/help_screen.dart';
import 'helpers.dart';
import 'a11y_audit.dart';
import 'together_test.dart' show reveal;
import 'together_v4_test.dart' show populatedTogether;

void main() {
  HelpNeed need(FakeRepository r, bool weekly) => HelpNeed.fromJson(((r.helpFixture['list'] as Map)['items'] as List).cast<Map<String, dynamic>>().firstWhere((n) => (n['freq'] != null) == weekly));

  group('accessibilité', () {
    for (final route in ['/life/help', '/life/help/new', '/life/help/weekly', '/life/help/single', '/help/ask']) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %']) {
        testWidgets('$route, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, repoOverride: FakeRepository(), size: small ? const Size(320, 7000) : const Size(412, 4000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true});
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectAccessibleScreen(tester);
          h.dispose();
        });
      }
    }
  });

  testWidgets('vue d’ensemble : ce qui reste à couvrir d’abord, avec l’état écrit', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/life/help', repoOverride: repo);
    expect(find.textContaining('Reste à couvrir'), findsOneWidget);
    expect(find.textContaining('un autre horaire vous est proposé'), findsOneWidget);
    expect(find.textContaining('la personne ne peut pas venir'), findsOneWidget);
    await reveal(tester, find.text('Camille vous demande une aide'));
    await tester.tap(find.text('Camille vous demande une aide'));
    await tester.pumpAndSettle();
    expect(find.text('Demande d’aide'), findsOneWidget);
  });

  testWidgets('créer : rien n’est envoyé, la durée doit tenir dans la plage', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/life/help/new', repoOverride: repo);
    await tester.enterText(find.byType(TextField).first, 'Aide au coucher');
    await tester.tap(find.byKey(const Key('help-rhythm')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chaque semaine').last);
    await tester.pumpAndSettle();
    await reveal(tester, find.byTooltip('Augmenter : Durée de l’aide'));
    await tester.tap(find.byTooltip('Augmenter : Durée de l’aide'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('help-save')));
    await tester.pumpAndSettle();
    await reveal(tester, find.textContaining('ne tient pas entre'));
    expect(repo.calls.where((c) => c.startsWith('saveHelp')), isEmpty);
    await reveal(tester, find.byTooltip('Diminuer : Durée de l’aide'));
    await tester.tap(find.byTooltip('Diminuer : Durée de l’aide'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('help-save')));
    await tester.pumpAndSettle();
    final day = DateTime.now().add(const Duration(days: 1)).weekday % 7;
    expect(repo.calls, contains('saveHelp:null:ASKED:Aide au coucher:WEEKLY:$day:09:00-10:00:60:null'));
    expect(repo.calls.where((c) => c.startsWith('sendHelp')), isEmpty);
    // La fiche du besoin s'ouvre.
    expect(find.text('Prochaines dates'), findsOneWidget);
  });

  testWidgets('remplaçant pour une seule date : contact choisi, aperçu, envoi', (tester) async {
    final repo = populatedTogether();
    await pumpApp(tester, location: '/life/help/weekly', repoOverride: repo);
    final n = need(repo, true);
    final quit = n.slots.firstWhere((s) => s.gap == 'QUIT');
    expect(find.text('Trouver un remplaçant'), findsOneWidget);
    await tester.tap(find.byKey(const Key('help-ask')));
    await tester.pumpAndSettle();
    expect(find.text('À qui demander ?'), findsOneWidget);
    final friend = (await repo.together()).connections.firstWhere((c) => c.state == 'FRIEND');
    await tester.tap(find.text(friend.profile.alias).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Avant le début de l’aide'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ce que'), findsOneWidget);
    expect(repo.calls, contains('previewHelp:${friend.id}:${quit.date}'));
    expect(repo.calls.where((c) => c.startsWith('sendHelp')), isEmpty);
    await tester.tap(find.byKey(const Key('help-send')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('sendHelp:${friend.id}:${quit.date}'));
  });

  testWidgets('proposition qui dépasse le départ : la personne choisit de décaler ou non', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/life/help/single', repoOverride: repo);
    final p = need(repo, false).asks.single.proposal!;
    expect(find.textContaining('L’aide finirait 20 min après votre départ prévu à ${hm(p.departure!)}'), findsOneWidget);
    await reveal(tester, find.byKey(const Key('help-accept-shift')));
    await tester.tap(find.byKey(const Key('help-accept-shift')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('decideHelp:true'));
    // L'écran du plan montre un aperçu du nouveau départ ; rien n'est appliqué.
    expect(repo.editOps, [[{'type': 'departure', 'at': hm(p.suggested!)}]]);
    expect(repo.editCalls.where((c) => c.startsWith('apply')), isEmpty);
  });

  testWidgets('accepter sans toucher au départ, ou garder son horaire', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/life/help/single', repoOverride: repo);
    await reveal(tester, find.text('Accepter sans changer mon départ'));
    await tester.tap(find.text('Accepter sans changer mon départ'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('decideHelp:true'));
    expect(repo.editOps, isEmpty);
    await reveal(tester, find.text('Garder mon horaire et redemander'));
    await tester.tap(find.text('Garder mon horaire et redemander'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('decideHelp:false'));
  });

  testWidgets('annuler une seule date, retirer l’accès', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/life/help/weekly', repoOverride: repo);
    final n = need(repo, true);
    final s = n.slots.firstWhere((s) => s.covered);
    await reveal(tester, find.byKey(Key('slot-${s.date}')));
    await tester.tap(find.byKey(Key('slot-${s.date}')));
    await tester.pumpAndSettle();
    expect(find.text('Cette date seulement'), findsOneWidget);
    await tester.tap(find.text('Pas d’aide ce jour-là'));
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('helpDay')), isEmpty);
    await tester.tap(find.text('Annuler la date'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('helpDay:${s.date}:SKIP'));
    await reveal(tester, find.byTooltip('Retirer l’accès de Sam'));
    await tester.tap(find.byTooltip('Retirer l’accès de Sam'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Son ancien lien ne marchera plus'), findsOneWidget);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('revokeHelp:${n.asks.single.id}'));
  });

  testWidgets('reçue : accepter, ne pas venir une seule fois ; jamais la note de l’autre', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/help/ask', repoOverride: repo);
    expect(find.textContaining('Aide au coucher'), findsOneWidget);
    expect(find.textContaining('Lève-personne'), findsNothing);
    await reveal(tester, find.byKey(const Key('help-yes')));
    await tester.tap(find.byKey(const Key('help-yes')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('answerHelp:ACCEPT:null'));
    expect(find.text('Vous avez accepté. Merci.'), findsOneWidget);
    await reveal(tester, find.text('Je ne peux pas venir').first);
    await tester.tap(find.text('Je ne peux pas venir').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Je ne peux pas'));
    await tester.pumpAndSettle();
    expect(repo.calls.last, matches(r'^answerHelp:QUIT:\d{4}-\d{2}-\d{2}$'));
  });

  testWidgets('reçue : quelqu’un d’autre a accepté en premier', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/help/ask', repoOverride: repo);
    repo.helpError = ApiException(409, 'help_taken', 'Quelqu’un d’autre a déjà accepté cette aide. Merci d’avoir répondu : vous n’avez rien à faire.');
    repo.receivedPatch = {'state': 'TAKEN'};
    await reveal(tester, find.byKey(const Key('help-yes')));
    await tester.tap(find.byKey(const Key('help-yes')));
    await tester.pumpAndSettle();
    expect(find.textContaining('déjà accepté cette aide'), findsWidgets);
    expect(find.byKey(const Key('help-yes')), findsNothing);
  });

  testWidgets('ancien lien après retrait : message simple, aucun contenu', (tester) async {
    final repo = FakeRepository()..receivedGone = true;
    await pumpApp(tester, location: '/help/ask', repoOverride: repo);
    expect(find.textContaining('introuvable'), findsOneWidget);
    expect(find.textContaining('Aide au coucher'), findsNothing);
  });

  test('un créneau non couvert ne dit jamais « couvert »', () {
    final base = {'date': '2030-01-04', 'startAt': '2030-01-04T17:00:00Z', 'endAt': '2030-01-04T18:00:00Z', 'from': '2030-01-04T17:00:00Z', 'to': '2030-01-04T18:00:00Z'};
    for (final s in ['PENDING', 'PROPOSED', 'TO_COVER', 'INCONNU']) {
      expect(slotStateText(HelpSlot.fromJson({...base, 'state': s})), startsWith('À couvrir'));
    }
  });
}
