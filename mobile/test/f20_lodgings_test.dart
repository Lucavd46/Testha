import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F20 « Vérifier une chambre avant de la réserver ». Fixture : réponses réelles du serveur, hôtel fictif.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _tall = Size(412, 6500);

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('comparaison : une seule chambre a sa mesure, l’autre est dite inconnue', (tester) async {
    await pumpApp(tester, location: '/rooms/l', size: _tall);
    final row = find.byKey(const Key('row-bath_width'));
    await reveal(tester, row);
    expect(find.descendant(of: row, matching: find.textContaining('Chambre 12 : 82 cm. Juste', findRichText: true)), findsOneWidget);
    expect(find.descendant(of: row, matching: find.textContaining('Chambre 14 : Inconnu', findRichText: true)), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Votre repère : au moins 80 cm, plus 3 cm de marge')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('row-lift')), matching: find.textContaining('Oui. Convient', findRichText: true)), findsOneWidget);
    expect(find.textContaining('Ne convient pas : Passage utile de la porte.'), findsOneWidget);
  });

  testWidgets('changer de chambre : à relire, ascenseur gardé, puis relecture', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/rooms/l', size: _tall, repoOverride: repo);
    await _tap(tester, find.byKey(const Key('choose-r14')));
    expect(repo.lodgingChanges.single, {'version': 10, 'op': 'choose', 'roomId': 'r14'});
    expect(find.text('À relire pour la chambre 14'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('row-lift')), matching: find.textContaining('Convient', findRichText: true)), findsOneWidget);
    await _tap(tester, find.byKey(const Key('review-done')));
    expect(repo.lodgingChanges.last['op'], 'review');
  });

  testWidgets('ajouter une mesure en mm ; l’erreur d’unité garde la saisie', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/rooms/l', size: _tall, repoOverride: repo);
    await _tap(tester, find.byKey(const Key('row-bath_width')));
    await _tap(tester, find.byKey(const Key('fact-add')));
    await _tap(tester, find.text('Chambre 14').last);
    await tester.enterText(find.byKey(const Key('measure')), '825');
    repo.lodgingError = ApiException(422, 'check_unit', '825 cm : cette mesure semble impossible. Est-ce 825 mm ?');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(tester.widget<Text>(find.byKey(const Key('sheet-error'))).data, contains('Est-ce 825 mm ?'));
    expect(find.text('825'), findsOneWidget);
    repo.lodgingError = null;
    await _tap(tester, find.text('Millimètres'));
    await _tap(tester, find.byKey(const Key('sheet-save')));
    final fact = repo.lodgingChanges.single['fact'] as Map;
    expect(fact, containsPair('value', {'value': 825.0, 'unit': 'mm'}));
    expect([fact['key'], fact['roomId'], fact['source']], ['bath_width', 'r14', 'phone']);
    expect(find.byKey(const Key('fact-add')), findsOneWidget);
  });

  testWidgets('photo : l’app prévient avant d’enregistrer', (tester) async {
    await pumpApp(tester, location: '/rooms/l', size: _tall);
    await _tap(tester, find.byKey(const Key('row-door_width')));
    await _tap(tester, find.byKey(const Key('fact-add')));
    await _tap(tester, find.byKey(const Key('fact-source')));
    await tester.tap(find.text('Photo seule').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Une photo ne suffit pas pour une mesure'), findsOneWidget);
  });

  testWidgets('mesures contradictoires : les deux restent, on peut en écarter une', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/rooms/l', size: _tall, repoOverride: repo);
    await _tap(tester, find.byKey(const Key('row-bath_sill')));
    expect(find.textContaining('Contradictoire', findRichText: true), findsWidgets);
    expect(find.text('Écarter'), findsNWidgets(2));
    await _tap(tester, find.text('Écarter').first);
    expect(repo.lodgingChanges.single, containsPair('aside', true));
  });

  testWidgets('repère personnel, marge et critère ignoré', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/rooms/l', size: _tall, repoOverride: repo);
    await _tap(tester, find.byKey(const Key('row-bath_width')));
    await _tap(tester, find.byKey(const Key('want-edit')));
    expect(tester.widget<TextField>(find.byKey(const Key('measure'))).controller!.text, '80');
    await tester.enterText(find.byKey(const Key('measure')), '82,5');
    await _tap(tester, find.byKey(const Key('want-save')));
    expect(repo.lodgingChanges.last, containsPair('want', {'value': 82.5, 'unit': 'cm'}));
    await _tap(tester, find.byKey(const Key('row-ignore')));
    expect(repo.lodgingChanges.last, containsPair('ignored', true));
    Navigator.of(tester.element(find.byKey(const Key('row-ignore')))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lodging-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ma marge : 3 cm'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('measure')), '5');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(repo.lodgingChanges.last, containsPair('value', {'value': 5.0, 'unit': 'cm'}));
  });

  testWidgets('texte à demander : modifiable, copié, jamais envoyé', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    final repo = FakeRepository();
    await pumpApp(tester, location: '/rooms/l', size: _tall, repoOverride: repo);
    final field = find.byKey(const Key('room-message'));
    await reveal(tester, field);
    final text = tester.widget<TextField>(field).controller!.text;
    expect(text, contains('Chambre 14'));
    await tester.enterText(field, 'Bonjour, ma question.');
    await _tap(tester, find.byKey(const Key('room-copy')));
    expect(copied, 'Bonjour, ma question.');
    expect(repo.lodgingChanges, isEmpty);
  });

  testWidgets('hôtel d’Explorer et nuit de voyage mènent à la fiche', (tester) async {
    final repo = FakeRepository()..lodgingCase = 'empty';
    await pumpApp(tester, location: '/rooms?placeId=x&name=H%C3%B4tel%20Fictif', repoOverride: repo);
    await _tap(tester, find.byKey(const Key('lodging-new')));
    expect(repo.lodgingChanges.single, allOf(containsPair('placeId', 'x'), containsPair('name', 'Hôtel Fictif')));
    expect(find.text('Quelle chambre ?'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('room-add')));
    await tester.enterText(find.byKey(const Key('sheet-text')), '12');
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('sheet-ok')));
    expect(repo.lodgingChanges.last, containsPair('label', '12'));
  });

  testWidgets('une fiche commencée peut servir à une nuit de voyage', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/rooms?tripId=t&itemId=h&name=H%C3%B4tel', repoOverride: repo);
    await _tap(tester, find.byKey(const Key('lodging-l')));
    expect(repo.lodgingChanges.single, {'version': 10, 'op': 'link', 'tripId': 't', 'itemId': 'h'});
  });

  group('accessibilité', () {
    for (final (route, state, open) in [
      ('/rooms', 'compare', ''), ('/rooms', 'empty', ''), ('/rooms/l', 'empty', ''), ('/rooms/l', 'swapped', ''),
      ('/rooms/l', 'compare', 'row-bath_sill'), ('/rooms/l', 'compare', 'row-bed_side'), ('/rooms/l', 'compare', 'row-lift'), ('/rooms/l', 'compare', 'form'), ('/rooms/l', 'compare', 'criterion'),
    ]) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$route, $state, $open, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, repoOverride: FakeRepository()..lodgingCase = state, size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
          if (open == 'form') {
            await _tap(tester, find.byKey(const Key('row-bath_width')));
            await _tap(tester, find.byKey(const Key('fact-add')));
          } else if (open == 'criterion') {
            await tester.tap(find.byKey(const Key('lodging-more')));
            await tester.pumpAndSettle();
            await _tap(tester, find.text('Ajouter un critère'));
          } else if (open.isNotEmpty) {
            await _tap(tester, find.byKey(Key(open)));
          }
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          // « Fond » : voile du système derrière une feuille, fermée aussi par Retour.
          expect(unreachable(tester).where((n) => n != 'pas de focus : Fond'), isEmpty);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          h.dispose();
        });
      }
    }
  });
}
