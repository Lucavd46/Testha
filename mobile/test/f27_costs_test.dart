import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/features/costs/costs_store.dart' show centsField, centsOf;
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F27 « Partager les frais d'une sortie équitablement ». Réponses réelles du serveur, tout est fictif.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _tall = Size(412, 4200), _path = '/together/groups/g1/outings/o1/costs';
Finder _in(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: find.textContaining(text));
Finder _k(String key) => find.byKey(Key(key));

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  test('montant écrit : lu au centime, jamais arrondi en silence', () {
    expect([for (final t in ['10', '10,5', '10.05', '0', ' 12,50 ', '7,']) centsOf(t)], [1000, 1050, 1005, 0, 1250, 700]);
    expect([for (final t in ['', '1,005', 'a', '1,2,3', '-5']) centsOf(t)], [null, null, null, null, null]);
    expect([centsField(1005), centsField(700), centsField(null)], ['10,05', '7', '']);
  });

  testWidgets('comptes : mon solde d’abord, qui rembourse qui, qui lit les montants', (tester) async {
    final repo = FakeRepository()..costsKey = 'mine';
    await pumpApp(tester, location: _path, repoOverride: repo, size: _tall);
    expect(tester.widget<Text>(_k('my-balance')).data, 'Vous devez 3,33 €');
    expect(find.text('Déjà payé par le groupe : 10,00 €.'), findsOneWidget);
    expect(find.text('Vous devez 3,33 € à Alba'), findsOneWidget);
    expect(_in('person-Alba', 'Doit recevoir 3,33 €'), findsOneWidget);
    expect(_in('person-Accompagnateur fictif', 'À la charge de Bilal'), findsOneWidget);
    expect(find.text('Visible par Alba, Bilal et Cléo.'), findsOneWidget);
    expect(find.textContaining('Plafond de 3,00 € dépassé de 12,67 €'), findsOneWidget);
    // Noter un remboursement : le bon sens, la date du jour, aucun envoi d'argent.
    await _tap(tester, _k('pay-Cléo-Alba'));
    expect(find.textContaining('UNLIMITED n’envoie pas d’argent. Alba devra confirmer'), findsOneWidget);
    await _tap(tester, _k('sheet-save'));
    final (what, body) = repo.costCalls.single;
    final settle = (repo.costsJson()['settle'] as List).single as Map;
    expect([what, body['op'], body['cents'], body['fromId'], body['toId']], ['change', 'payment', 333, settle['fromId'], settle['toId']]);
  });

  testWidgets('dépense : parts et lecteurs montrés avant, un seul identifiant même après une coupure', (tester) async {
    final repo = FakeRepository()..costsKey = 'mine';
    await pumpApp(tester, location: _path, repoOverride: repo, size: _tall);
    await _tap(tester, _k('cost-add'));
    await _tap(tester, _k('cost-check'));
    expect(find.text('Écrivez de quoi il s’agit.'), findsOneWidget);
    await tester.enterText(_k('cost-label'), 'Billets fictifs');
    await tester.enterText(_k('cost-amount'), '10');
    await _tap(tester, _k('part-Accompagnateur fictif'));
    await _tap(tester, find.text('Exonérer'));
    await _tap(tester, _k('cost-check'));
    expect(find.text('3,34 €'), findsOneWidget);
    expect(find.text('exonéré·e'), findsOneWidget);
    expect(_k('preview-audience'), findsOneWidget);
    expect(find.textContaining('Accord à redonner : Cléo'), findsOneWidget);
    expect(repo.costCalls.map((c) => c.$1), ['preview']);

    repo.costsError = ApiException(null, 'offline', 'Pas de connexion');
    await _tap(tester, _k('sheet-save'));
    expect(tester.widget<Text>(_k('sheet-error')).data, 'Pas de connexion');
    repo.costsError = null;
    // Fermer, revérifier, réessayer : le même identifiant repart.
    await _tap(tester, _k('sheet-save'));
    final sent = repo.costCalls.last.$2, e = sent['expense'] as Map;
    expect([sent['op'], e['cents'], e['mode'], e['kind'], e['payerId']], ['expense', 1000, 'equal', 'actual', repo.costsJson()['meId']]);
    expect([for (final s in e['shares'] as List) (s as Map)['exempt']], [false, false, false, true]);
    expect(find.text('Frais de la sortie'), findsOneWidget);
  });

  testWidgets('montants choisis : une part oubliée est nommée ; refus du serveur, la saisie reste', (tester) async {
    final repo = FakeRepository()..costsKey = 'mine';
    await pumpApp(tester, location: '$_path/new', repoOverride: repo, size: _tall);
    await tester.enterText(_k('cost-label'), 'Repas fictif');
    await tester.enterText(_k('cost-amount'), '10');
    await _tap(tester, find.text('Montants choisis'));
    await _tap(tester, _k('part-Accompagnateur fictif'));
    await _tap(tester, find.text('Pas concerné par cette dépense'));
    await tester.enterText(_k('share-Alba'), '7');
    await tester.enterText(_k('share-Cléo'), '0');
    await _tap(tester, _k('cost-check'));
    expect(find.text('Écrivez la part de Bilal. Zéro est possible.'), findsOneWidget);
    await tester.enterText(_k('share-Bilal'), '2,99');
    repo.costsError = ApiException(422, 'shares_gap', 'Il manque 0,01 € dans les parts');
    await _tap(tester, _k('cost-check'));
    expect(find.text('Il manque 0,01 € dans les parts'), findsOneWidget);
    expect(tester.widget<TextField>(find.descendant(of: _k('share-Bilal'), matching: find.byType(TextField))).controller!.text, '2,99');
    repo.costsError = null;
    await tester.enterText(_k('share-Bilal'), '3');
    await _tap(tester, _k('cost-check'));
    expect([for (final s in ((repo.costCalls.last.$2['expense'] as Map)['shares'] as List)) (s as Map)['cents']], [700, 300, 0]);
  });

  testWidgets('correction : raison, ancienne version lisible, version lue envoyée', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '$_path/depense', repoOverride: repo, size: _tall);
    expect(find.textContaining('Version 1 : Billets fictifs, 10,00 €'), findsOneWidget);
    expect(find.textContaining('Raison : Accompagnateur gratuit'), findsOneWidget);
    await _tap(tester, _k('expense-edit'));
    expect(_in('part-Accompagnateur fictif', 'Exonéré·e'), findsOneWidget);
    await tester.enterText(_k('cost-amount'), '12');
    await _tap(tester, _k('cost-check'));
    await tester.enterText(_k('cost-reason'), 'Ticket relu');
    await _tap(tester, _k('sheet-save'));
    final c = repo.costCalls.last.$2;
    expect([c['op'], c['id'], c['n'], c['reason'], (c['expense'] as Map)['cents']], ['correct', 'depense', 2, 'Ticket relu', 1200]);
    await _tap(tester, _k('expense-cancel'));
    await tester.enterText(_k('sheet-text'), 'Doublon');
    await _tap(tester, _k('sheet-ok'));
    expect(repo.costCalls.last.$2, {'op': 'cancel', 'id': 'depense', 'n': 2, 'reason': 'Doublon'});
  });

  testWidgets('comptes changés après mon accord : l’ancien solde et le nouveau sont dits', (tester) async {
    final repo = FakeRepository()..costsKey = 'before';
    await pumpApp(tester, location: _path, repoOverride: repo, size: _tall);
    expect(_in('approval-before', 'Au moment de votre accord : vous devez 5,00 €. Maintenant : vous devez 6,00 €.'), findsOneWidget);
    await _tap(tester, _k('approve'));
    expect(repo.costCalls.single.$2, {'op': 'approve', 'rev': repo.costsJson()['rev']});
  });

  testWidgets('devises : soldes séparés, dit clairement', (tester) async {
    await pumpApp(tester, location: _path, repoOverride: FakeRepository()..costsKey = 'currencies', size: _tall);
    expect(find.textContaining('elles ne sont jamais additionnées'), findsOneWidget);
    expect(find.textContaining('20,00 CHF'), findsWidgets);
  });

  testWidgets('ouverture : personnes choisies, lecteurs annoncés ; hors des comptes, aucun montant', (tester) async {
    final repo = FakeRepository()..costsKey = 'empty';
    await pumpApp(tester, location: _path, repoOverride: repo, size: _tall);
    expect(find.textContaining('Seules les personnes choisies et l’organisateur, Karl, verront les montants'), findsOneWidget);
    await _tap(tester, _k('member-Moïse'));
    await _tap(tester, _k('costs-start'));
    final members = (repo.costsJson()['members'] as List).cast<Map>();
    final wanted = {for (final m in members) if (m['me'] == true || m['going'] == true || m['name'] == 'Moïse') m['id']};
    expect((repo.costCalls.single.$2['memberIds'] as List).toSet(), wanted);
  });

  testWidgets('hors des comptes : existence seule, mon budget reste possible', (tester) async {
    final repo = FakeRepository()..costsKey = 'outside';
    await pumpApp(tester, location: _path, repoOverride: repo, size: _tall);
    expect(_in('costs-outside', 'Leurs montants ne vous sont pas montrés'), findsOneWidget);
    expect([_k('cost-add'), _k('approve')].every((f) => f.evaluate().isEmpty), isTrue);
    await _tap(tester, _k('cap-edit'));
    await tester.enterText(_k('amount'), '25');
    await _tap(tester, _k('sheet-save'));
    expect(repo.costCalls.single.$1, 'private');
    expect(repo.costCalls.single.$2, {'capCents': 2500, 'items': []});
  });

  testWidgets('frais personnels : ajoutés et supprimés sans toucher aux comptes', (tester) async {
    final repo = FakeRepository()..costsKey = 'mine';
    await pumpApp(tester, location: _path, repoOverride: repo, size: _tall);
    await _tap(tester, _k('item-add'));
    await tester.enterText(_k('item-label'), 'Repas à part');
    await tester.enterText(_k('amount'), '8,20');
    await _tap(tester, _k('sheet-save'));
    final body = repo.costCalls.single.$2;
    expect([body['capCents'], for (final i in body['items'] as List) (i as Map)['cents']], [300, 1234, 820]);
    await _tap(tester, find.byTooltip('Supprimer Taxi privé fictif'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Supprimer'));
    expect(repo.costCalls.last.$2, {'capCents': 300, 'items': []});
  });

  testWidgets('remboursement reçu : je confirme ; me retirer ne réécrit pas le passé', (tester) async {
    final repo = FakeRepository()
      ..costsEdit = (j) => ((j['payments'] as List).single as Map<String, dynamic>).addAll({'confirmed': false, 'canConfirm': true, 'canCancel': true});
    await pumpApp(tester, location: _path, repoOverride: repo, size: _tall);
    expect(find.textContaining('Bilal dit avoir remboursé 3,33 € à Alba'), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilledButton, 'Oui, bien reçu'));
    expect(repo.costCalls.last.$2['op'], 'confirmPayment');
    await _tap(tester, _k('person-Alba'));
    expect(find.text('Les dépenses déjà notées et leur solde ne changent pas.'), findsOneWidget);
    await _tap(tester, find.text('Me retirer des prochaines dépenses'));
    expect(repo.costCalls.last.$2['op'], 'leave');
  });
}
