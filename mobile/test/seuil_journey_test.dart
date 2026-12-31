import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/core/api/outing_session.dart';
import 'package:unlimited/design/theme.dart';
import 'package:unlimited/features/autonomy/autonomy.dart';
import 'package:unlimited/features/explore/place_detail_screen.dart';
import 'package:unlimited/features/outing/outing_screen.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));
  test('Un ancien statut vérifié ne masque pas un doute', () {
    AccessAttribute fact(Map<String, dynamic> patch) => AccessAttribute.fromJson({
      'key': 'door', 'label': 'Entrée', 'value': 'yes', 'source': 'Observation',
      'verifiedAt': DateTime.now().toUtc().subtract(const Duration(days: 1)).toIso8601String(),
      'expiresAt': DateTime.now().toUtc().add(const Duration(days: 1)).toIso8601String(),
      'confidence': 'VERIFIED', 'status': 'VERIFIED', ...patch,
    });
    final ok = fact({});
    expect(doubtful(ok), isFalse);
    for (final patch in <Map<String, dynamic>>[
      {'stale': true}, {'contested': true}, {'unknownReason': 'information manquante'},
      {'verifiedAt': null}, {'expiresAt': null}, {'confidence': null}, {'value': null}, {'status': 'UNKNOWN'}, {'source': ''},
    ]) {
      final item = fact(patch);
      expect(doubtful(item), isTrue);
      expect(priorityAttributes([ok, item]).first, same(item));
    }
  });

  test('Les quatre actions à la voix ; le reste n’est pas deviné', () {
    for (final (said, i) in const [('je suis bloqué', 0), ('Aidez-moi', 0), ('plan B', 1), ('appeler', 2), ('rentrer maintenant', 3), ('je veux rentrer chez moi', 3)]) {
      expect(parseOutingCommand(said), i, reason: said);
    }
    expect(parseOutingCommand('il fait beau'), isNull);
    expect(parseOutingCommand(''), isNull);
  });

  testWidgets('Départ limite connu : affiché en très grand, avec le départ prévu', (tester) async {
    final data = (jsonDecode(File('test/fixtures/outing_session.json').readAsStringSync()) as Map)['session'] as Map<String, dynamic>;
    data['exitBy'] = '2027-01-16T23:50:00+01:00';
    Future<void> show() => tester.pumpWidget(MaterialApp(
      theme: buildTheme(brightness: Brightness.light, highContrast: false, reduceMotion: true, seuil: true),
      home: Scaffold(body: SingleChildScrollView(child: LiveActions(session: OutingSession.fromJson(data), offline: true, busy: false))),
    ));
    await show();
    expect(find.text('Départ limite du lieu'), findsOneWidget);
    expect(tester.widget<Text>(find.text('23 h 50')).style!.fontSize, 64);
    expect(find.text('Départ prévu à 23 h 45'), findsOneWidget);
    debugVoiceListener = () async => 'appeler';
    addTearDown(() => debugVoiceListener = null);
    await tester.ensureVisible(find.byKey(const Key('live-voice')));
    await tester.tap(find.byKey(const Key('live-voice')));
    await tester.pumpAndSettle();
    expect(find.text('Qui appeler ?'), findsOneWidget);
    Navigator.pop(tester.element(find.text('Qui appeler ?')));
    data['exitBy'] = '2026-01-16T23:50:00+01:00';
    await show();
    await tester.pumpAndSettle();
    expect(find.text('Départ limite dépassé'), findsOneWidget);
  });

  for (final missing in [true, false]) {
    testWidgets('Sortie à 200 % • trajet manquant = $missing', (tester) async {
      final data = (jsonDecode(File('test/fixtures/outing_session.json').readAsStringSync()) as Map)['session'] as Map<String, dynamic>;
      if (missing) {
        (data['steps'] as List).removeWhere((s) => (s as Map)['way'] == 'inbound');
        data['home'] = null;
        data['marginMinutes'] = null;
      }
      final session = OutingSession.fromJson(data);
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(brightness: Brightness.dark, highContrast: false, reduceMotion: true, seuil: true),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(body: SingleChildScrollView(child: LiveActions(session: session, offline: true, busy: false))),
        ),
      ));
      expect(find.text(missing ? 'Horaire inconnu' : '23 h 45'), findsOneWidget);
      expect(find.text('Départ limite inconnu'), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        final action = find.byKey(Key('live-$i'));
        expect(tester.widget<FilledButton>(action).onPressed != null, i == 0 || i == 2);
        expect(tester.getSize(action).height, greaterThanOrEqualTo(80));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
