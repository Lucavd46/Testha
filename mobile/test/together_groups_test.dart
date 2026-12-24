import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/repository.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal, sam;

class _GroupRepo extends FakeRepository {
  TogetherGroup group = const TogetherGroup(id: 'g1', name: 'Les amis du concert', owner: sam, isOwner: false, state: 'INVITED');

  @override
  Future<List<TogetherGroup>> togetherGroups() async => [group];
  @override
  Future<TogetherGroup> togetherGroup(String id) async => group;
  @override
  Future<void> acceptTogetherGroup(String id) async {
    calls.add('acceptTogetherGroup:$id');
    group = TogetherGroup(id: id, name: group.name, owner: sam, isOwner: false, state: 'ACTIVE');
  }

  @override
  Future<void> rsvpTogetherGroup(String id, String outingId, String decision) async {
    calls.add('rsvpTogetherGroup:$id:$outingId:$decision');
    final o = group.outings.single;
    group = TogetherGroup(id: id, name: group.name, owner: sam, isOwner: false, state: 'ACTIVE', outings: [
      TogetherGroupOuting(id: o.id, title: o.title, location: o.location, startAt: o.startAt, status: o.status, myDecision: decision, going: 1, notGoing: 0),
    ]);
  }
}

void main() {
  testWidgets('invitation : accord volontaire avant accès aux sorties', (tester) async {
    final repo = _GroupRepo();
    await pumpApp(tester, location: '/together/groups/g1', repoOverride: repo);
    final accept = find.widgetWithText(FilledButton, 'Rejoindre le groupe');
    await reveal(tester, accept);
    expect(find.text('Sorties collectives'), findsNothing);
    expect(repo.calls, isNot(contains('acceptTogetherGroup:g1')));
    await tester.tap(accept);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('acceptTogetherGroup:g1'));
    await reveal(tester, find.text('Sorties collectives'));
    expect(find.text('Sorties collectives'), findsOneWidget);
  });

  testWidgets('participation volontaire sans création d’événement', (tester) async {
    final repo = _GroupRepo()..group = TogetherGroup(id: 'g1', name: 'Sorties', owner: sam, isOwner: false, state: 'ACTIVE', outings: [
      TogetherGroupOuting(id: 'o1', title: 'Concert', location: 'Salle publique', startAt: DateTime.now().add(const Duration(days: 1)), status: 'OPEN', going: 0, notGoing: 0),
    ]);
    await pumpApp(tester, location: '/together/groups/g1', repoOverride: repo);
    final going = find.widgetWithText(FilledButton, 'Je participe');
    await reveal(tester, going);
    await tester.tap(going);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('rsvpTogetherGroup:g1:o1:GOING'));
    expect(repo.calls.where((c) => c.startsWith('createEvent')), isEmpty);
    await reveal(tester, find.text('Votre réponse : je participe'));
    expect(find.text('Votre réponse : je participe'), findsOneWidget);
  });

  testWidgets('création de groupe à 320 dp et texte 200 %', (tester) async {
    await pumpApp(tester, location: '/together/groups/new', repoOverride: _GroupRepo(), textScale: 2, size: const Size(320, 640));
    final create = find.widgetWithText(FilledButton, 'Créer mon groupe');
    await reveal(tester, create);
    expect(tester.widget<FilledButton>(create).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });
}
