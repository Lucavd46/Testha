// Régression : `setState(() => _future = charger())` renvoie un Future et déclenche une assertion Flutter.
// Dans les écrans Together, l'erreur était avalée par le `catch` des actions ; elle n'apparaissait que sur
// l'émulateur, au retour de la création d'un groupe. Ces tests passent par les chemins qui ne l'avalent pas.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/repository.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal, sam;

class _Repo extends FakeRepository {
  final created = <TogetherGroup>[];
  int groupLoads = 0;

  @override
  Future<List<TogetherGroup>> togetherGroups() async {
    groupLoads++;
    return [...created];
  }

  @override
  Future<TogetherGroup> togetherGroup(String id) async {
    groupLoads++;
    return const TogetherGroup(id: 'g1', name: 'Sorties', owner: sam, isOwner: false, state: 'ACTIVE');
  }

  @override
  Future<String> createTogetherGroup(String clientId, String name) async {
    created.add(TogetherGroup(id: 'g1', name: name, owner: sam, isOwner: true, state: 'ACTIVE'));
    return 'g1';
  }
}

void main() {
  testWidgets('retour de création : la liste des groupes se recharge sans exception', (tester) async {
    final repo = _Repo();
    await pumpApp(tester, location: '/together/groups', repoOverride: repo);
    await tester.tap(find.text('Créer un groupe'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Amis des concerts');
    await tester.pump();
    final create = find.widgetWithText(FilledButton, 'Créer mon groupe');
    await reveal(tester, create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Amis des concerts'), findsOneWidget);
  });

  testWidgets('bouton Actualiser d’un groupe : rechargement sans exception', (tester) async {
    final repo = _Repo();
    await pumpApp(tester, location: '/together/groups/g1', repoOverride: repo);
    final before = repo.groupLoads;
    await tester.tap(find.byTooltip('Actualiser le groupe'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(repo.groupLoads, before + 1);
  });

  test('aucun setState ne renvoie le Future qu’il affecte', () {
    final arrow = RegExp(r'setState\(\(\) => _\w+ = (?:_fetch\(|_load\(|ref\.read\(repositoryProvider\)\.)');
    final faulty = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')))
        if (arrow.hasMatch(f.readAsStringSync())) f.path,
    ];
    expect(faulty, isEmpty, reason: 'Utiliser un corps de bloc : setState(() { _future = …; });');
  });
}
