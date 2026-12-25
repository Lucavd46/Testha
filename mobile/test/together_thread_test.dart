import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/repository.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal, sam;

final _received = TogetherMessage(id: 'm1', mine: false, content: 'Salut, on sort ?', createdAt: DateTime(2026, 12, 21, 12));
const _route = '/together/thread/friend-1';

void main() {
  testWidgets('message privé : brouillon préservé et même clé après une panne', (tester) async {
    final repo = FakeRepository()
      ..threadData = TogetherThread(peer: sam, messages: [_received])
      ..failNextTogetherMessage = true;
    await pumpApp(tester, location: _route, repoOverride: repo);
    final send = find.widgetWithText(FilledButton, 'Envoyer');
    await reveal(tester, send);
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await reveal(tester, find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Avec plaisir !');
    await reveal(tester, send);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(repo.togetherMessageKeys, hasLength(1));
    expect(find.text('Avec plaisir !'), findsOneWidget);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(repo.togetherMessageKeys, hasLength(2));
    expect(repo.togetherMessageKeys[0], repo.togetherMessageKeys[1]);
    expect(repo.threadData!.messages.first.content, 'Avec plaisir !');
  });

  testWidgets('signalement : accord de transmission explicite avant appel API', (tester) async {
    final repo = FakeRepository()..threadData = TogetherThread(peer: sam, messages: [_received]);
    await pumpApp(tester, location: _route, repoOverride: repo);
    await tester.tap(find.byTooltip(RegExp('^Options du message de Sam : ')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Signaler ce message'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Harcèlement'));
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('reportTogetherMessage')), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Confirmer'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('reportTogetherMessage:friend-1:m1:HARASSMENT'));
  });

  testWidgets('proposition reçue : accepter ne touche pas au planning', (tester) async {
    final repo = FakeRepository()..threadData = TogetherThread(peer: sam, outings: [
      TogetherOuting(id: 'outing-1', mine: false, title: 'Concert', location: 'Salle de concert', startAt: DateTime.now().add(const Duration(days: 1)), status: 'PENDING'),
    ]);
    await pumpApp(tester, location: _route, repoOverride: repo);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sorties'));
    await tester.pumpAndSettle();
    final accept = find.widgetWithText(FilledButton, 'Accepter la sortie');
    await reveal(tester, accept);
    await tester.tap(accept);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('decideTogetherOuting:friend-1:outing-1:accept'));
    expect(repo.threadData!.outings.single.status, 'ACCEPTED');
    expect(repo.calls.where((c) => c.startsWith('createEvent')), isEmpty);
  });

  testWidgets('formulaire sortie : date et heure obligatoires, écran étroit 200 %', (tester) async {
    final repo = FakeRepository()..threadData = const TogetherThread(peer: sam);
    await pumpApp(tester, location: '$_route/outing', repoOverride: repo, textScale: 2, size: const Size(320, 640));
    final submit = find.widgetWithText(FilledButton, 'Envoyer la proposition');
    await reveal(tester, submit);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('conversation : 320 dp, 200 % et contenu long', (tester) async {
    final repo = FakeRepository()..threadData = TogetherThread(peer: sam, messages: [
      TogetherMessage(id: 'long', mine: false, content: List.filled(24, 'Bonjour !').join(' '), createdAt: DateTime.now()),
    ]);
    await pumpApp(tester, location: _route, repoOverride: repo, textScale: 2, size: const Size(320, 640));
    for (var i = 0; i < 10; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -250));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });
}
