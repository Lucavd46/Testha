import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F14 « Retours de terrain et sorties réutilisables ». Fixture : réponses réelles du serveur, lieux et personnes fictifs.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Finder _k(String k) => find.byKey(Key(k));

void main() {
  group('accessibilité', () {
    for (final (name, route) in [('bilan', '/plans/measured/bilan'), ('mes bilans', '/bilans'), ('refaire', '/plans/p/refaire'), ('modèles', '/modeles'), ('signaler', '/places/x/signaler?nom=Mus%C3%A9e'), ('relire', '/places/x/signaler?nom=Mus%C3%A9e')]) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$name, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          final repo = FakeRepository()..marginStep = 'on';
          await pumpApp(tester, location: route, repoOverride: repo, size: small ? const Size(320, 6000) : const Size(412, 3000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
          if (name == 'relire') {
            await _tap(tester, _k('type-WORKS'));
            await tester.enterText(_k('report-text'), 'Rampe fermée. Je viens tous les mardis.');
            await tester.tap(_k('preview-report'));
            await tester.pumpAndSettle();
            expect(_k('report-preview'), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectAccessibleScreen(tester);
          h.dispose();
        });
      }
    }
  });

  testWidgets('bilan en trois appuis : chaque réponse est gardée tout de suite, rien n’est publié', (tester) async {
    final h = await pumpApp(tester, location: '/plans/p/bilan');
    // Le bilan de la fixture : lieu, aucun obstacle, 10 min.
    await _tap(tester, _k('worked-company'));
    await _tap(tester, _k('obstacle-toilet'));
    await _tap(tester, _k('extra-0'));
    expect(h.repo.reviewBodies, hasLength(3));
    expect(h.repo.reviewBodies.last, containsPair('extraMinutes', 0));
    expect(h.repo.reviewBodies.last, containsPair('obstacle', 'toilet'));
    expect((h.repo.reviewBodies.last['worked'] as List), contains('company'));
    await reveal(tester, find.text('Gardé. Vous seul·e pouvez le lire.'));
    expect(h.repo.reportBodies, isEmpty);
  });

  testWidgets('bilan hors ligne : réponse gardée à l’écran, dit « pas encore gardé », puis réessaie', (tester) async {
    final repo = FakeRepository()..failReview = true;
    final h = await pumpApp(tester, location: '/plans/p/bilan', repoOverride: repo);
    await _tap(tester, _k('obstacle-crowd'));
    await reveal(tester, find.textContaining('Pas encore gardé'));
    h.repo.failReview = false;
    await _tap(tester, _k('save-note'));
    expect(h.repo.reviewBodies.single, containsPair('obstacle', 'crowd'));
  });

  testWidgets('écart mesuré : proposé, jamais enregistré sans appui', (tester) async {
    final h = await pumpApp(tester, location: '/plans/measured/bilan');
    expect(h.repo.reviewBodies, isEmpty);
    await _tap(tester, _k('extra-measured'));
    expect(h.repo.reviewBodies.single, containsPair('extraMinutes', 12));
  });

  testWidgets('accueil : bilan proposé, « Pas cette fois » et « Ne plus demander »', (tester) async {
    final repo = FakeRepository()..homeExtra = {'review': {'planId': 'p', 'place': 'Musée Fictif', 'day': '2026-12-20'}};
    final h = await pumpApp(tester, location: '/home', repoOverride: repo);
    expect(_k('review-card'), findsOneWidget);
    await _tap(tester, _k('skip-review'));
    expect(h.repo.calls, contains('skipReview p'));
    await _tap(tester, _k('never-review'));
    expect(h.repo.calls, contains('reviewSettings false null'));
    await _tap(tester, _k('open-review'));
    expect(find.text('Bilan de sortie'), findsOneWidget);
  });

  testWidgets('signaler : aperçu exact, ce qui est retiré est dit ; « Modifier » garde les réponses ; refuser ne publie rien', (tester) async {
    final h = await pumpApp(tester, location: '/places/x/signaler?nom=Mus%C3%A9e');
    expect(tester.widget<FilledButton>(find.descendant(of: _k('preview-report'), matching: find.byWidgetPredicate((w) => w is FilledButton))).onPressed, isNull);
    await _tap(tester, _k('type-WORKS'));
    await _tap(tester, _k('zone-ENTRANCE'));
    await reveal(tester, _k('report-text'));
    await tester.enterText(_k('report-text'), 'Rampe fermée. Je viens tous les mardis.');
    await tester.tap(_k('preview-report'));
    await tester.pumpAndSettle();
    expect(find.text('« Rampe fermée. »'), findsOneWidget);
    expect(find.textContaining('Retiré pour vous protéger'), findsOneWidget);
    expect(h.repo.reportBodies, isEmpty);
    // Le retour du téléphone ramène au formulaire, réponses comprises.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(_k('type-WORKS')).selected, isTrue);
    await tester.tap(_k('preview-report'));
    await tester.pumpAndSettle();
    await tester.tap(_k('dont-publish'));
    await tester.pumpAndSettle();
    expect(h.repo.reportBodies, isEmpty);
    expect(find.text('Rien n’a été publié.'), findsOneWidget);
  });

  testWidgets('publier envoie ce que la personne a relu, une seule fois', (tester) async {
    final h = await pumpApp(tester, location: '/places/x/signaler?nom=Mus%C3%A9e');
    await _tap(tester, _k('type-ELEVATOR_OUT_OF_ORDER'));
    await tester.tap(_k('preview-report'));
    await tester.pumpAndSettle();
    await tester.tap(_k('publish-report'));
    await tester.pumpAndSettle();
    expect(h.repo.reportBodies.single, containsPair('type', 'ELEVATOR_OUT_OF_ORDER'));
    expect(h.repo.reportBodies.single, containsPair('temporary', true));
  });

  testWidgets('fiche du lieu : témoignages contraires montrés ensemble, jamais « vérifié »', (tester) async {
    final repo = FakeRepository()..openReportRows = [for (final r in FakeRepository().fieldFixture['openReports'] as List) (r as Map).cast()];
    final h = await pumpApp(tester, location: '/places/x', repoOverride: repo);
    await reveal(tester, find.textContaining('Une autre personne ne l’a pas vu depuis'));
    expect(find.textContaining('par une seule personne. Non vérifié.'), findsOneWidget);
    await _tap(tester, find.text('Je n’ai pas vu ce problème'));
    expect(h.repo.calls, contains('deny true'));
  });

  testWidgets('marge : accord, proposition expliquée, appui pour l’accepter, remise à zéro', (tester) async {
    final h = await pumpApp(tester, location: '/bilans');
    expect(_k('accept-margin'), findsNothing);
    await _tap(tester, _k('margin-consent'));
    expect(find.textContaining('auraient suffi pour'), findsOneWidget);
    expect(find.text('Aucune marge appliquée'), findsOneWidget);
    await _tap(tester, _k('accept-margin'));
    expect(h.repo.calls, contains('margin 15'));
    expect(find.text('Marge appliquée : 15 min'), findsOneWidget);
    await _tap(tester, _k('reset-margin'));
    expect(h.repo.calls, contains('resetMargin'));
  });

  testWidgets('refaire : dit ce qui n’est jamais repris, puis vérifie avec les mêmes préférences à une nouvelle date', (tester) async {
    final h = await pumpApp(tester, location: '/plans/p/refaire');
    expect(find.text('Réservations et confirmations'), findsOneWidget);
    await tester.tap(_k('choose-day'));
    await tester.pumpAndSettle();
    expect(_k('reused-from'), findsOneWidget);
    expect(h.repo.outingBodies, isEmpty);
    await tester.tap(_k('run-check'));
    await tester.pumpAndSettle();
    final b = h.repo.outingBodies.single;
    expect(b, containsPair('startTime', '14:30'));
    expect(b, containsPair('transport', 'taxi'));
    expect((b['door'] as Map)['tripMinutes'], 20);
    expect(DateTime.parse(b['date'] as String).isAfter(DateTime.now()), isTrue);
  });

  testWidgets('lieu disparu : pas de date à choisir, une autre idée est proposée', (tester) async {
    await pumpApp(tester, location: '/plans/gone/refaire');
    expect(_k('choose-day'), findsNothing);
    await reveal(tester, find.text('Trouver une autre idée'));
  });

  testWidgets('modèles : garder, renommer, effacer avec confirmation', (tester) async {
    final h = await pumpApp(tester, location: '/plans/p/refaire');
    await tester.tap(_k('keep-template'));
    await tester.pumpAndSettle();
    await tester.enterText(_k('template-name'), 'Mon samedi');
    await tester.pump();
    await tester.tap(find.text('Garder'));
    await tester.pumpAndSettle();
    expect(h.repo.calls, contains('template p Mon samedi'));
  });

  testWidgets('modèles : liste vide après effacement', (tester) async {
    final h = await pumpApp(tester, location: '/modeles');
    await _tap(tester, find.text('Renommer, effacer'));
    await tester.tap(find.text('Effacer'));
    await tester.pumpAndSettle();
    expect(h.repo.templateRows, hasLength(1));
    await tester.tap(find.widgetWithText(FilledButton, 'Effacer'));
    await tester.pumpAndSettle();
    expect(find.text('Aucun modèle'), findsOneWidget);
  });
}
