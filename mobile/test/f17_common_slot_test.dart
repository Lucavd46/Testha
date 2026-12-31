import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/design/widgets/common.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;
import 'together_v4_test.dart' show populatedTogether;

/// F17 « Trouver un créneau commun ». Fixture : réponses réelles du serveur, comptes et plages fictifs.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

FakeRepository _repo(String view) => populatedTogether()..consultView = view;
const _path = '/together/groups/g1/consults/c1';

void main() {
  group('heures libres calculées sur l’appareil', () {
    final day = DateTime(2027, 1, 8);
    DateTime at(int h, [int m = 0, int d = 8]) => DateTime(2027, 1, d, h, m);
    List<String> free(List<({DateTime start, DateTime end})> busy, {String from = '09:00', String to = '23:00', int min = 120, DateTime? now, List<DateTime>? days}) =>
        [for (final r in freeFromBusy(busy, days ?? [day], from: from, to: to, minMinutes: min, now: now)) '${r.date} ${r.from}-${r.to}'];

    test('journée vide, événements qui se touchent ou se chevauchent, plage trop courte écartée', () {
      expect(free([]), ['2027-01-08 09:00-23:00']);
      expect(free([(start: at(14), end: at(15, 30)), (start: at(10), end: at(12)), (start: at(15), end: at(17, 10))]), ['2027-01-08 12:00-14:00', '2027-01-08 17:15-23:00']);
      expect(free([(start: at(8), end: at(23, 30))]), isEmpty);
    });
    test('après minuit, et événement du lendemain matin', () {
      expect(free([(start: at(19), end: at(21))], from: '18:00', to: '02:00'), ['2027-01-08 21:00-02:00']);
      expect(free([(start: at(0, 30, 9), end: at(6, 0, 9))], from: '20:00', to: '02:00'), ['2027-01-08 20:00-00:30']);
      // Libre seulement après minuit : la plage est au jour où elle commence.
      expect(free([(start: at(19), end: at(0, 0, 9))], from: '20:00', to: '03:00'), ['2027-01-09 00:00-03:00']);
    });
    test('le téléphone est réglé ailleurs : les heures suivent le fuseau du profil', () {
      final utc = DateTime.utc(2027, 1, 8, 13);
      expect(wallIn(utc, 'Europe/Paris'), DateTime(2027, 1, 8, 14));
      expect(wallIn(utc, 'America/Montreal'), DateTime(2027, 1, 8, 8));
      // Tous les fuseaux proposés dans les réglages existent sur l'appareil, y compris ceux qui ne sont que des alias.
      for (final z in ['Europe/Brussels', 'Europe/Luxembourg', 'America/Guadeloupe', 'America/Martinique', 'America/Cayenne', 'Indian/Reunion', 'Indian/Mayotte', 'Pacific/Noumea', 'Pacific/Tahiti', 'UTC']) {
        expect(() => wallIn(utc, z), returnsNormally, reason: z);
      }
      expect(wallIn(DateTime.utc(2027, 7, 8, 13), 'Europe/Paris'), DateTime(2027, 7, 8, 15));
    });
    test('rien dans le passé, et seulement des heures en sortie', () {
      expect(free([], now: at(18, 7)), ['2027-01-08 18:15-23:00']);
      expect(jsonEncode(freeFromBusy([(start: at(10), end: at(12))], [day], from: '09:00', to: '23:00', minMinutes: 60).first.toJson()), '{"date":"2027-01-08","from":"09:00","to":"10:00"}');
    });
  });

  group('accessibilité', () {
    for (final (name, route, view) in [('formulaire', '/together/groups/g1/consult', 'fresh'), ('invité', _path, 'fresh'), ('organisateur', _path, 'waiting'), ('aucun créneau', _path, 'none'), ('prêt', _path, 'ready'), ('terminé', _path, 'chosen'), ('mes heures', '$_path/libre', 'answered')]) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %']) {
        testWidgets('$name, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, repoOverride: _repo(view), size: small ? const Size(320, 7000) : const Size(412, 4000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true});
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectAccessibleScreen(tester);
          h.dispose();
        });
      }
    }
  });

  testWidgets('depuis le groupe : demander, avec une personne facultative', (tester) async {
    final repo = populatedTogether();
    await pumpApp(tester, location: '/together/groups/g1', repoOverride: repo);
    await _tap(tester, find.byKey(const Key('new-consult')));
    await tester.enterText(find.byType(TextField).first, 'Un verre ensemble');
    await tester.pump();
    await _tap(tester, find.text('3 h'));
    await _tap(tester, find.widgetWithText(SwitchListTile, 'Sam'));
    await _tap(tester, find.text('Demander au groupe'));
    expect(repo.calls, contains('createConsult:Un verre ensemble:180:1'));
    await reveal(tester, find.text('1 réponse attendue'));
    // Rien ne se confirme tant qu'une personne indispensable n'a pas répondu.
    expect(find.byKey(const Key('confirm-0')), findsNothing);
  });

  testWidgets('mes heures : plusieurs jours, trajet, aperçu, puis envoi', (tester) async {
    final repo = _repo('fresh');
    await pumpApp(tester, location: _path, repoOverride: repo);
    expect(find.text('Les invités'), findsNothing);
    await _tap(tester, find.byKey(const Key('consult-answer')));
    await _tap(tester, find.byKey(const Key('fill-days')));
    await tester.tap(find.text('Ajouter : soirée et nuit'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('45 min'));
    await _tap(tester, find.text('Voir l’aperçu'));
    expect(find.textContaining('Pas vos plages, ni votre trajet, ni vos événements'), findsOneWidget);
    expect(find.textContaining('de 20:00 à 02:00 le lendemain'), findsWidgets);
    expect(repo.calls.where((c) => c.startsWith('answerConsult')), isEmpty);
    await _tap(tester, find.byKey(const Key('send-ranges')));
    final sent = jsonDecode(repo.calls.singleWhere((c) => c.startsWith('answerConsult')).substring('answerConsult:'.length)) as Map;
    expect(sent.keys, unorderedEquals(['ranges', 'travelMin', 'validFrom', 'validTo']));
    expect(sent['travelMin'], 45);
    expect((sent['ranges'] as List).length, 5);
    await reveal(tester, find.textContaining('Vous seul·e pouvez les relire'));
  });

  testWidgets('d’après mon planning : seules des heures partent, jamais un titre', (tester) async {
    final repo = _repo('fresh');
    await pumpApp(tester, location: '$_path/libre', repoOverride: repo);
    await _tap(tester, find.byKey(const Key('from-planning')));
    expect(repo.calls, contains('agenda'));
    expect(find.byKey(const Key('ranges-note')), findsOneWidget);
    await _tap(tester, find.text('Voir l’aperçu'));
    await _tap(tester, find.byKey(const Key('send-ranges')));
    final sent = jsonDecode(repo.calls.singleWhere((c) => c.startsWith('answerConsult')).substring('answerConsult:'.length)) as Map;
    for (final r in sent['ranges'] as List) {
      expect((r as Map).keys, unorderedEquals(['date', 'from', 'to']));
    }
  });

  testWidgets('aucun créneau commun : dit clairement, puis une présence devient facultative', (tester) async {
    final repo = _repo('none');
    await pumpApp(tester, location: _path, repoOverride: repo);
    expect(find.text('Aucun créneau commun'), findsOneWidget);
    expect(find.byKey(const Key('confirm-0')), findsNothing);
    await reveal(tester, find.text('Cleo'));
    expect(find.text('Indispensable · ne vient pas'), findsOneWidget);
    await tester.tap(find.text('Cleo'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('consultGuests:1'));
    await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.text('Tout le monde a répondu'), findsOneWidget);
  });

  testWidgets('créneau changé pendant la confirmation : rien n’est créé, on peut redemander', (tester) async {
    final repo = _repo('ready')..consultError = ApiException(409, 'slot_changed', 'Moins de personnes peuvent venir que tout à l’heure.');
    await pumpApp(tester, location: _path, repoOverride: repo);
    await _tap(tester, find.byKey(const Key('confirm-0')));
    expect(tester.widget<PrimaryAction>(find.byKey(const Key('consult-create'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('consult-place')), 'Café du centre');
    await tester.pump();
    await _tap(tester, find.byKey(const Key('consult-create')));
    // Dit tout de suite, puis gardé en haut de l'écran.
    expect(find.textContaining('Moins de personnes peuvent venir'), findsWidgets);
    await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('consult-again-changed')));
    expect(find.widgetWithText(TextField, 'Un verre ensemble'), findsOneWidget);
  });

  testWidgets('confirmer crée la sortie', (tester) async {
    final repo = _repo('ready');
    await pumpApp(tester, location: _path, repoOverride: repo);
    await _tap(tester, find.byKey(const Key('confirm-0')));
    await tester.enterText(find.byKey(const Key('consult-place')), 'Café du centre');
    await tester.pump();
    await _tap(tester, find.byKey(const Key('consult-create')));
    expect(repo.calls, contains('confirmConsult:2:Café du centre'));
  });

  testWidgets('effacer ma réponse', (tester) async {
    final repo = _repo('answered');
    await pumpApp(tester, location: _path, repoOverride: repo);
    await _tap(tester, find.byKey(const Key('consult-withdraw')));
    expect(repo.calls, contains('withdrawConsult'));
    await reveal(tester, find.text('Dire quand je suis libre'));
  });
}
