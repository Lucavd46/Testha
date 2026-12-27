import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/settings/env_config.dart';
import 'package:unlimited/features/home/return_clock.dart';
import 'package:unlimited/features/home/shortcut_finder.dart';

void main() {
  test('adresse de serveur sans données privées', () {
    const policy = EnvPolicy(isProd: false, approvedHosts: {});
    expect(policy.check('http://10.0.2.2:3000'), isNull);
    expect(policy.check('https://api.example.org/api/v1'), isNull);
    for (final url in ['https://a:b@example.org', 'https://example.org?x=1', 'https://example.org/#note']) {
      expect(policy.check(url), isNotNull);
    }
  });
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

  testWidgets('recherche et ouverture du calcul depuis une petite fenêtre', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(2)),
        child: child!,
      ),
      home: const Scaffold(body: FindButton()),
    ));
    await tester.tap(find.byType(FindButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'partir');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byType(ReturnClock), findsOneWidget);
    expect(tester.takeException(), isNull);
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
