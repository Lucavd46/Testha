import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/features/home/return_clock.dart';
import 'package:unlimited/features/home/shortcut_finder.dart';

void main() {
  test('la recherche accepte accents, synonymes et ordre libre', () {
    expect(findActions('  HOTEL  ').single.route, '/rooms');
    expect(findActions('pmr train').single.route, '/requests');
    expect(findActions('partir retour').single.route, '/return-clock');
    expect(findActions('inexistant'), isEmpty);
    expect(destinations.map((d) => d.route).toSet().length, destinations.length);
  });

  test('le départ est daté correctement pour chaque minute de la journée', () {
    for (var m = 0; m < 1440; m++) {
      final end = TimeOfDay(hour: m ~/ 60, minute: m % 60);
      final result = departure(end, 45, 15);
      final start = result.leave.hour * 60 + result.leave.minute;
      expect(start + 60 - (result.previousDay ? 1440 : 0), m);
    }
  });

  test('refuse les durées impossibles', () {
    const end = TimeOfDay(hour: 0, minute: 30);
    expect(() => departure(end, 0, 0), throwsArgumentError);
    expect(() => departure(end, 1439, 1), throwsArgumentError);
    expect(() => departure(end, 30, -1), throwsArgumentError);
  });

  testWidgets('le résultat est effacé quand le trajet est retiré', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: ReturnClock(initial: TimeOfDay(hour: 0, minute: 30)),
    )));
    await tester.enterText(find.byType(TextField).first, '45');
    await tester.pump();
    expect(find.textContaining('la veille du retour'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump();
    expect(find.textContaining('la veille du retour'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
