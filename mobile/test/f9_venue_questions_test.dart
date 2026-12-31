import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'helpers.dart';

/// F9 « Que demander au lieu ? ». Fixture : réponse réelle du serveur, lieu fictif.
Future<void> _to(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 180, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('trois questions, un texte modifiable, copié sans rien envoyer', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    final h = await pumpApp(tester, location: '/plans/p/questions');
    expect(find.textContaining('1. Y a-t-il des toilettes'), findsOneWidget);
    await expectAccessibleScreen(tester);
    await _to(tester, find.textContaining('Appeler le lieu'));
    await _to(tester, find.byKey(const Key('question-text')));
    await tester.enterText(find.byKey(const Key('question-text')), 'Mon texte');
    await _to(tester, find.byKey(const Key('copy-questions')));
    await tester.tap(find.byKey(const Key('copy-questions')));
    await tester.pumpAndSettle();
    expect(copied, 'Mon texte');
    expect(find.text('Texte copié. Rien n’a été envoyé.'), findsOneWidget);
    expect(h.repo.answerBodies, isEmpty);
  });

  testWidgets('noter une réponse : oui, pour cette sortie seulement par défaut', (tester) async {
    final h = await pumpApp(tester, location: '/plans/p/questions');
    await tester.tap(find.byKey(const Key('note-toilet')));
    await tester.pumpAndSettle();
    await expectAccessibleScreen(tester);
    await tester.tap(find.byKey(const Key('save-answer')));
    await tester.pumpAndSettle();
    expect(find.text('Choisissez la réponse obtenue.'), findsOneWidget);
    await tester.tap(find.text('Oui'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('save-answer')));
    await tester.tap(find.byKey(const Key('save-answer')));
    await tester.pumpAndSettle();
    expect(h.repo.answerBodies.single, containsPair('topic', 'toilet'));
    expect(h.repo.answerBodies.single, containsPair('value', 'yes'));
    expect(h.repo.answerBodies.single, containsPair('scope', 'OUTING'));
    expect(h.repo.answerBodies.single.containsKey('validUntil'), isFalse);
  });

  testWidgets('réponse attendue : un rappel facultatif, jamais une valeur', (tester) async {
    final h = await pumpApp(tester, location: '/plans/p/questions');
    await _to(tester, find.byKey(const Key('booking-pmr_confirmed')));
    await tester.tap(find.byKey(const Key('booking-pmr_confirmed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('answer-asked')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dans 3 jours'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-answer')));
    await tester.pumpAndSettle();
    expect(h.repo.answerBodies.single, allOf(containsPair('state', 'ASKED'), contains('remindAt')));
    expect(h.repo.answerBodies.single.containsKey('value'), isFalse);
  });

  testWidgets('une note se supprime après confirmation', (tester) async {
    final h = await pumpApp(tester, location: '/plans/p/questions');
    await _to(tester, find.byKey(const Key('answer-door_width')));
    expect(find.textContaining('72 cm'), findsOneWidget);
    await _to(tester, find.text('Supprimer'));
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer').last);
    await tester.pumpAndSettle();
    expect(h.repo.calls.where((c) => c.startsWith('deletePlanAnswer')), hasLength(1));
    expect(find.byKey(const Key('answer-door_width')), findsNothing);
  });

  testWidgets('salle sans contact, et texte agrandi à 200 %', (tester) async {
    final repo = FakeRepository();
    repo.questionsJson = {...repo.questionsJson, 'contact': null};
    await pumpApp(tester, location: '/plans/p/questions', repoOverride: repo, textScale: 2);
    await _to(tester, find.textContaining('Aucun contact officiel'));
    expect(tester.takeException(), isNull);
  });
}
