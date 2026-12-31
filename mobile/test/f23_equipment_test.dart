import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F23 « Retrouver ses équipements et anticiper une panne ». Fixture : réponses réelles du serveur, tout est fictif.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _tall = Size(412, 5200);
Finder _in(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: find.textContaining(text));

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('changer d’équipement : l’aperçu dit ce qui bloque, puis le choix est confirmé', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/equipment', repoOverride: repo, size: _tall);
    expect(_in('item-light', 'Utilisé en ce moment'), findsOneWidget);
    expect(find.byKey(const Key('use-light')), findsNothing);
    await _tap(tester, find.byKey(const Key('use-large')));
    expect(find.text('80 cm, au lieu de 70 cm'), findsOneWidget);
    expect(find.text('3 cm, sans changement'), findsOneWidget);
    expect(find.text('2 plans sur 2 deviennent plus difficiles.'), findsOneWidget);
    expect(_in('effect-p2', 'plan validé'), findsOneWidget);
    expect(find.textContaining('Les plans passés ne changent pas'), findsOneWidget);
    expect(repo.usedEquipment, isNull);
    await _tap(tester, find.byKey(const Key('equipment-use')));
    expect(repo.usedEquipment!.id, 'large');
    expect(find.text('Mes équipements'), findsOneWidget);
  });

  testWidgets('aperçu périmé : rien n’est appliqué, le message reste à l’écran', (tester) async {
    final repo = FakeRepository()..equipmentError = ApiException(409, 'preview_changed', 'L’aperçu a changé : relisez-le avant de confirmer');
    await pumpApp(tester, location: '/equipment/use?id=large', repoOverride: repo, size: _tall);
    await _tap(tester, find.byKey(const Key('equipment-use')));
    expect(find.byKey(const Key('equipment-error')), findsOneWidget);
    expect(find.text('Avant de changer'), findsOneWidget);
  });

  testWidgets('nouvel équipement : le nom suffit, ce qui est vide reste inconnu', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/equipment', repoOverride: repo, size: _tall);
    await _tap(tester, find.byKey(const Key('equipment-add')));
    await _tap(tester, find.byKey(const Key('item-save')));
    expect(find.text('Donnez un nom à cet équipement.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('field-name')), 'Fauteuil de ville');
    await tester.enterText(find.byKey(const Key('field-passageCm')), '72,5');
    await _tap(tester, find.byKey(const Key('item-save')));
    expect(find.text('Le passage se note en centimètres entiers.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('field-passageCm')), '73');
    await _tap(tester, find.byKey(const Key('item-save')));
    final i = repo.equipmentChanges.single['item'] as Map;
    expect([i['id'], i['kind'], i['name'], i['passageCm'], i['stepCm'], i['rangeKm'], i['provider']], [null, 'electric_wheelchair', 'Fauteuil de ville', 73, null, null, null]);
  });

  testWidgets('modifier garde ce que l’écran ne montre pas d’abord', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/equipment/item?id=large', repoOverride: repo, size: _tall);
    await tester.enterText(find.byKey(const Key('field-stepCm')), '');
    await _tap(tester, find.byKey(const Key('item-save')));
    final i = repo.equipmentChanges.single['item'] as Map;
    expect([i['stepCm'], i['weightKg'], i['charger'], i['accessories'], (i['provider'] as Map)['phone'], (i['dates'] as List).length], [null, 140, 'Chargeur fictif 24 V', ['Tablette amovible'], '+33 1 99 00 00 01', 1]);
  });

  testWidgets('critères décalés : annoncé, jamais corrigé tout seul', (tester) async {
    final repo = FakeRepository()..equipmentEdit = (j) => j['outOfSync'] = true;
    await pumpApp(tester, location: '/equipment', repoOverride: repo, size: _tall);
    expect(find.byKey(const Key('out-of-sync')), findsOneWidget);
    expect(repo.equipmentChanges, isEmpty);
  });

  testWidgets('préparer : distance manquante dite, prise supposée non comptée, case cochée', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/equipment/outings/p1', repoOverride: repo, size: _tall);
    expect(_in('distance', 'Distance incomplète'), findsOneWidget);
    expect(_in('distance', 'À renseigner'), findsNWidgets(2));
    expect(_in('charge', 'Aucune recharge documentée sur place'), findsOneWidget);
    expect(_in('charge', 'Supposée : personne ne l’a confirmée'), findsOneWidget);
    expect(find.textContaining('un pourcentage de batterie ne dit pas une distance'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('km-siteKm')));
    await tester.enterText(find.byKey(const Key('km')), '1,5');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(repo.equipmentChanges.last, {'version': 5, 'op': 'outing', 'planId': 'p1', 'siteKm': 1.5});
    await _tap(tester, find.text('Tablette amovible'));
    expect(repo.equipmentChanges.last['done'], ['Tablette amovible']);
  });

  testWidgets('noter une prise : supposée par défaut', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/equipment/outings/p1', repoOverride: repo, size: _tall);
    await _tap(tester, find.byKey(const Key('charge-add')));
    await tester.enterText(find.byKey(const Key('charge-label')), 'Accueil');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(repo.equipmentChanges.single['charge'], {'id': null, 'label': 'Accueil', 'available': null, 'compatible': null, 'source': 'guess', 'validUntil': null, 'placeId': 'x'});
  });

  testWidgets('panne : fiche minimale, ajout choisi, copie sans envoi, puis relue sans réseau', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied.add((c.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final repo = FakeRepository();
    // L'écran des équipements garde déjà la fiche.
    await pumpApp(tester, location: '/equipment', repoOverride: repo, size: _tall);
    repo.breakdownError = ApiException(null, 'offline', 'Pas de réseau');
    await _tap(tester, find.byKey(const Key('open-breakdown')));
    expect(find.byKey(const Key('breakdown-offline')), findsOneWidget);
    expect(find.text('Atelier Fictif'), findsOneWidget);
    expect(_in('breakdown-card', 'Salle Fictive'), findsNothing);
    expect(_in('breakdown-card', 'poids 140 kg'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('card-place')));
    await _tap(tester, find.byKey(const Key('breakdown-copy')));
    expect(copied.single, contains('Je suis à Salle Fictive'));
    expect(copied.single, isNot(contains('Testeur')));
  });

  group('accessibilité', () {
    for (final (route, state) in [('/equipment', 'empty'), ('/equipment', 'list'), ('/equipment/item', 'list'), ('/equipment/item?id=large', 'list'), ('/equipment/use?id=large', 'list'), ('/equipment/kit?type=trip', 'list'), ('/equipment/outings/p1', 'list'), ('/equipment/breakdown', 'list')]) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$route, $state, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, repoOverride: FakeRepository()..equipmentCase = state, size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          h.dispose();
        });
      }
    }
  });
}
