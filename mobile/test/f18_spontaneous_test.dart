import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/ideas.dart';
import 'package:unlimited/core/api/spontaneous.dart';
import 'package:unlimited/features/planner/outing_check_screen.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F18 « J'ai 2 heures ». Fixture : réponses réelles du serveur, ville et lieux fictifs.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

String _byAnswers(Map<String, dynamic> b) => b['tripMinutes'] == null ? 'ask' : b['tripBackMinutes'] == null && b.containsKey('tripBackMinutes') ? 'unknownBack' : b['minStayMinutes'] == 40 ? 'found' : 'none';

void main() {
  test('durées dites en toutes lettres', () {
    expect([spanText(30), spanText(60), spanText(90), spanText(120), spanText(135)], ['30 minutes', '1 heure', '1 h 30', '2 heures', '2 h 15']);
  });

  group('accessibilité', () {
    for (final state in ['ask', 'found', 'none', 'unknownBack']) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$state, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          final repo = FakeRepository()..timeCase = (_) => state;
          await pumpApp(tester, location: '/ideas/time?minutes=120', repoOverride: repo, size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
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

  testWidgets('de l’accueil : seul l’aller est demandé, puis un changement dit ce qu’il débloque, et s’annule', (tester) async {
    final repo = FakeRepository()..timeCase = _byAnswers;
    await pumpApp(tester, location: '/home', repoOverride: repo);
    await _tap(tester, find.text('J’ai 2 heures'));
    expect(repo.timeBodies.single, {'minutes': 120});
    expect(find.text('Il manque une durée'), findsOneWidget);
    expect(find.byKey(const Key('time-count')), findsNothing);

    await _tap(tester, find.byKey(const Key('ask-tripMinutes')));
    await tester.tap(find.text('20 min'));
    await tester.pumpAndSettle();
    expect(find.text('Aucune sortie ne tient dans ce temps'), findsOneWidget);
    expect(find.text('40 min sur place'), findsOneWidget);
    expect(find.text('Repartir à 17 h 25 au plus tard.'), findsOneWidget);
    expect(find.text('Retour prévu à 17 h 50.'), findsOneWidget);

    await _tap(tester, find.byKey(const Key('unlock-minStayMinutes')));
    expect(repo.timeBodies.last, {'minutes': 120, 'tripMinutes': 20, 'minStayMinutes': 40});
    await reveal(tester, find.byKey(const Key('effect')));
    expect(find.textContaining('En plus : '), findsOneWidget);
    expect(find.textContaining('Musée Fictif'), findsWidgets);
    await _tap(tester, find.byKey(const Key('undo')));
    expect(repo.timeBodies.last, {'minutes': 120, 'tripMinutes': 20});
    expect(find.text('Aucune sortie ne tient dans ce temps'), findsOneWidget);
  });

  testWidgets('retour inconnu : section à part, jamais « faisable », et bouton pour le retour', (tester) async {
    final repo = FakeRepository()..timeCase = (_) => 'unknownBack';
    await pumpApp(tester, location: '/ideas/time', repoOverride: repo, size: const Size(412, 4000));
    expect(find.byKey(const Key('time-count')), findsNothing);
    expect(find.byKey(const Key('to-check')), findsOneWidget);
    expect(find.text('Faisable'), findsNothing);
    expect(find.text('Heure de retour inconnue'), findsWidgets);
    expect(find.byKey(const Key('ask-tripBackMinutes')), findsOneWidget);
  });

  testWidgets('le choix ouvre « Vérifier ma sortie » avec la même demande, sans ressaisie', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/ideas/time', repoOverride: repo, size: const Size(412, 4000));
    await tester.tap(find.text('Préparer cette sortie').first);
    await tester.pumpAndSettle();
    final w = tester.widget<OutingCheckScreen>(find.byType(OutingCheckScreen));
    expect(w.start!.door, containsPair('tripBackMinutes', 25));
    expect(w.start!.door, containsPair('prepMinutes', 10));
    expect(w.start!.transport, 'taxi');
    expect(w.subject.time, '16:45');
    expect(find.byKey(const Key('reused-start')), findsOneWidget);
  });

  testWidgets('point de retour écrit à la main, sans adresse ; changer de transport oublie les durées du précédent', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/ideas/time', repoOverride: repo, size: const Size(412, 5000));
    await tester.tap(find.byKey(const Key('row-back')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Écrire un nom'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('point-name')), 'Chez une amie');
    await tester.pump();
    await tester.tap(find.byKey(const Key('point-ok')));
    await tester.pumpAndSettle();
    expect(repo.timeBodies.last, {'minutes': 120, 'returnElsewhere': true, 'returnLabel': 'Chez une amie'});
    await tester.tap(find.byKey(const Key('row-tripMinutes')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 min'));
    await tester.pumpAndSettle();
    expect(repo.timeBodies.last['tripMinutes'], 30);
    await tester.tap(find.byKey(const Key('row-transport')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voiture'));
    await tester.pumpAndSettle();
    expect(repo.timeBodies.last, {'minutes': 120, 'returnElsewhere': true, 'returnLabel': 'Chez une amie', 'transport': 'car'});
    // Annuler revient à la demande d'avant, durée comprise.
    await tester.tap(find.byKey(const Key('undo')));
    await tester.pumpAndSettle();
    expect(repo.timeBodies.last['tripMinutes'], 30);
  });

  testWidgets('raccourci masqué', (tester) async {
    final hidden = FakeRepository()..savedIdeaSettings = const IdeaSettings(quickMinutes: null);
    await pumpApp(tester, location: '/home', repoOverride: hidden);
    await reveal(tester, find.byKey(const Key('ideas-now')));
    expect(find.byKey(const Key('ideas-time')), findsNothing);
  });

  testWidgets('raccourci réglable', (tester) async {
    final repo = FakeRepository()..savedIdeaSettings = const IdeaSettings(quickMinutes: 90);
    await pumpApp(tester, location: '/ideas/settings', repoOverride: repo, size: const Size(412, 3000));
    expect(find.text('1 h 30'), findsOneWidget);
    await tester.tap(find.byTooltip('Augmenter : Durée du raccourci'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-idea-settings')));
    await tester.pumpAndSettle();
    expect(repo.savedIdeaSettings!.quickMinutes, 105);
  });

  testWidgets('erreur dite, avec un moyen de réessayer', (tester) async {
    final off = FakeRepository()..ideasError = ApiException(0, 'network', 'Pas de connexion');
    await pumpApp(tester, location: '/ideas/time', repoOverride: off);
    expect(find.byKey(const Key('time-error')), findsOneWidget);
    expect(find.text('Réessayer'), findsOneWidget);
  });
}
