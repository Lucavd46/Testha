import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'helpers.dart';
import 'a11y_audit.dart';
import 'together_test.dart' show reveal;

/// F30 : ce que les récits complets ont fait corriger à l'écran.
void main() {
  Map<String, dynamic> single(FakeRepository r) => ((r.helpFixture['list'] as Map)['items'] as List).cast<Map<String, dynamic>>().firstWhere((n) => n['freq'] == null);
  /// L'aide ponctuelle, acceptée par Lou, dont la sortie est annulée.
  FakeRepository gone({bool weekly = false}) {
    final r = FakeRepository();
    final n = weekly ? ((r.helpFixture['list'] as Map)['items'] as List).cast<Map<String, dynamic>>().firstWhere((n) => n['freq'] != null) : single(r);
    n['plan'] = {'id': 'p', 'title': 'Concert', 'cancelled': true};
    if (!weekly) {
      final a = (n['asks'] as List).first as Map;
      a..['state'] = 'ACCEPTED'..['proposal'] = null;
      ((n['slots'] as List).first as Map)..['state'] = 'COVERED'..['who'] = {'name': 'Lou', 'helperId': null, 'askId': a['id']};
    }
    return r;
  }

  testWidgets('annuler une sortie : l’aide qui reste est dite, avec le chemin pour décider', (tester) async {
    final repo = gone();
    final at = DateTime.now().add(const Duration(days: 1)).toUtc().toIso8601String();
    repo.helpLeft = [{'needId': 'single', 'title': 'Enfiler mon manteau', 'startAt': at, 'who': 'Lou', 'waiting': false}];
    await pumpApp(tester, location: '/plans/p', repoOverride: repo);
    await tester.tap(find.bySemanticsLabel('Annuler le plan'));
    await tester.pumpAndSettle();
    expect(find.text('Une aide reste prévue'), findsOneWidget);
    expect(find.textContaining('avec Lou'), findsOneWidget);
    expect(find.textContaining('Personne n’a été prévenu'), findsOneWidget);
    await tester.tap(find.text('Voir cette aide'));
    await tester.pumpAndSettle();
    expect(find.text('Cette sortie est annulée'), findsOneWidget);
    // Rien n'est annulé sans la personne, et elle relit qui sera prévenu.
    expect(repo.calls.where((c) => c.startsWith('changeHelpDay') || c.contains('SKIP')), isEmpty);
    await reveal(tester, find.byKey(const Key('help-cancel')));
    await tester.tap(find.byKey(const Key('help-cancel')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Lou le verra dans l’application'), findsOneWidget);
    await tester.tap(find.text('Annuler l’aide'));
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.contains('SKIP')), hasLength(1));
  });

  testWidgets('annuler une sortie sans aide : aucun dialogue', (tester) async {
    await pumpApp(tester, location: '/plans/p', repoOverride: FakeRepository());
    await tester.tap(find.bySemanticsLabel('Annuler le plan'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('une série liée à une sortie annulée continue : aucune annulation en bloc', (tester) async {
    await pumpApp(tester, location: '/life/help/weekly', repoOverride: gone(weekly: true));
    expect(find.textContaining('La série continue'), findsOneWidget);
    expect(find.byKey(const Key('help-cancel')), findsNothing);
  });

  for (final mode in ['clair', 'sombre', '320 dp et 200 %']) {
    testWidgets('accessibilité, sortie annulée, $mode', (tester) async {
      final small = mode.startsWith('320');
      final h = tester.ensureSemantics();
      await pumpApp(tester, location: '/life/help/single', repoOverride: gone(), size: small ? const Size(320, 7000) : const Size(412, 4000), textScale: small ? 2 : 1, platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light);
      expect(find.byKey(const Key('help-cancel')), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(ambiguousNames(tester), isEmpty);
      expect(unreachable(tester), isEmpty);
      await expectAccessibleScreen(tester);
      h.dispose();
    });
  }
}
