// F19 « Préparer un week-end dans une autre ville » sur émulateur, avec l'API réelle : voyage fictif Nancy–Lyon,
// arrivée décalée après l'heure des clés, billet d'origine gardé, brouillon d'arrivée tardive, dossier en mode avion.
// Gares, hôtel, numéros et références entièrement fictifs. Captures f1901 à f1910.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat, PictureRecorder;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

String _day(DateTime d) => d.toIso8601String().substring(0, 10);

/// Le mode avion est commandé par le script hôte : on attend que l'API ne réponde vraiment plus (ou réponde à nouveau).
Future<void> _network(WidgetTester tester, {required bool on}) async {
  step(on ? 'cmd-reseau' : 'cmd-avion');
  for (var i = 0; i < 60; i++) {
    await hold(tester, 1);
    var up = false;
    try {
      final c = HttpClient()..connectionTimeout = const Duration(seconds: 2);
      up = (await (await c.getUrl(Uri.parse('http://10.0.2.2:3000/health'))).close()).statusCode == 200;
      c.close(force: true);
    } catch (_) {}
    if (up == on) return;
  }
  throw TestFailure('Réseau toujours ${on ? 'coupé' : 'présent'}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('vendredi à dimanche, arrivée tardive, puis dossier en mode avion', (tester) async {
    final email = 'voyage-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Nancy', 'onboardingCompleted': true});
    final soon = DateTime.now().toUtc().add(const Duration(days: 14));
    final fri = DateTime.utc(soon.year, soon.month, soon.day + (DateTime.friday - soon.weekday) % 7);
    final f = _day(fri), s = _day(fri.add(const Duration(days: 1))), d = _day(fri.add(const Duration(days: 2)));

    // Trains et hôtel posés par l'API ; la suite se fait à l'écran.
    var trip = await testApi('POST', '/trips', token: token, expected: 201, body: {'clientId': '6f1d3c1e-2b0a-4c57-9a3e-0123456789ab', 'title': 'Week-end fictif à Lyon', 'startsOn': f, 'endsOn': d});
    Future<void> add(Map<String, Object?> op) async => trip = (await testApi('POST', '/trips/${trip['id']}/changes', token: token, body: {'version': trip['version'], 'apply': true, 'acknowledge': true, 'change': op}))['trip'] as Map<String, dynamic>;
    Map<String, Object?> leg(String date, String way, String from, String to, String start, String end, String ref) =>
        {'kind': 'leg', 'title': 'Train $from–$to', 'date': date, 'endDate': date, 'direction': way, 'from': 'Gare fictive de $from', 'to': 'Gare fictive de $to', 'mode': 'TRAIN', 'start': start, 'end': end, 'travelMinutes': 30, 'booking': {'state': 'booked', 'ref': ref}};
    await add({'op': 'add', 'item': leg(f, 'out', 'Nancy', 'Lyon', '14:00', '19:05', 'ABCD42')});
    await add({'op': 'add', 'item': {'kind': 'stay', 'title': 'Hôtel Fictif', 'date': f, 'start': '15:00', 'until': '22:00', 'endDate': d, 'end': '11:00', 'travelMinutes': 20, 'address': '1 rue Fictive', 'contact': {'name': 'Accueil fictif', 'phone': '+33 4 00 00 00 00'}, 'booking': {'state': 'booked', 'ref': 'HOTEL9917'}}});
    await add({'op': 'add', 'item': leg(d, 'back', 'Lyon', 'Nancy', '15:00', '20:10', 'RETOUR7')});
    await testApi('POST', '/trips/${trip['id']}/documents', token: token, expected: 201, body: {'name': 'Billet fictif.png', 'data': base64Encode(await _ticket()), 'itemId': ((trip['items'] as List).first as Map)['id']});

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, (token: token, pid: '', email: email));

    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 1);
    }

    Future<void> time(String key, String h, String m) async {
      await tap(find.byKey(Key(key)));
      await waitFor(tester, find.byIcon(Icons.keyboard_outlined));
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await hold(tester, 1);
      final fields = find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextField));
      await typeIn(tester, fields.at(0), h);
      await typeIn(tester, fields.at(1), m);
      await tester.tap(find.text('OK'));
      await waitGone(tester, find.byType(TimePickerDialog));
    }

    // 1. Depuis l'accueil, comme pour toute sortie.
    await tap(find.text('Préparer une sortie').first);
    await waitFor(tester, find.text('Construire mon plan'));
    await tap(find.byKey(const Key('trips')));
    await waitFor(tester, find.text('Week-end fictif à Lyon'));
    await shot(tester, 'f1901-mes-voyages');
    await tester.tap(find.text('Week-end fictif à Lyon'));
    await waitFor(tester, find.byKey(const Key('fix-home_unknown')));
    await shot(tester, 'f1902-a-completer');
    await tap(find.byKey(const Key('fix-home_unknown')));
    await waitFor(tester, find.text('30 min'));
    await tester.tap(find.text('30 min'));
    await waitFor(tester, find.byKey(const Key('trip-ok')));

    // 2. Une sortie le samedi.
    await tap(find.byKey(Key('add-$s')));
    await waitFor(tester, find.text('Activité'));
    await tester.tap(find.text('Activité'));
    await waitFor(tester, find.byKey(const Key('item-title')));
    await fill(tester, 'Nom', 'Musée Fictif');
    await time('item-start', '14', '00');
    await time('item-end', '16', '00');
    await tap(find.byKey(const Key('item-travel')));
    await waitFor(tester, find.text('20 min'));
    await tester.tap(find.text('20 min'));
    await hold(tester, 1);
    await shot(tester, 'f1903-une-sortie');
    await tester.tap(find.byKey(const Key('item-save')));
    await waitGone(tester, find.byKey(const Key('item-save')));
    await hold(tester, 5);
    await reveal(tester, find.text('Musée Fictif'));
    await shot(tester, 'f1904-trois-jours');

    // 3. Le train arrive après l'heure des clés : montré avant, puis enregistré en connaissance de cause.
    await tap(find.byKey(Key('item-${((trip['items'] as List).first as Map)['id']}')), delta: -200);
    await waitFor(tester, find.text('Modifier'));
    await tester.tap(find.text('Modifier'));
    await waitFor(tester, find.byKey(const Key('item-start')));
    await time('item-start', '17', '00');
    await time('item-end', '22', '10');
    await tester.tap(find.byKey(const Key('item-save')));
    await waitFor(tester, find.byKey(const Key('change-preview')));
    expect(find.textContaining('après la dernière heure pour les clés (22 h 00)'), findsOneWidget);
    await shot(tester, 'f1905-probleme-avant');
    expect((await testApi('GET', '/trips/${trip['id']}', token: token))['issues'], isEmpty, reason: 'rien n’est enregistré avant l’accord');
    await tester.tap(find.byKey(const Key('change-anyway')));
    await waitGone(tester, find.byKey(const Key('item-save')));
    await hold(tester, 5);
    await reveal(tester, find.byKey(const Key('fix-keys_late')), delta: -200);
    await shot(tester, 'f1906-billet-garde');
    final saved = await testApi('GET', '/trips/${trip['id']}', token: token);
    expect((((saved['items'] as List).first as Map)['booking'] as Map)['original'], {'date': f, 'start': '14:00', 'endDate': f, 'end': '19:05'});

    // 4. Brouillon, jamais envoyé.
    await tester.tap(find.byKey(const Key('fix-keys_late')));
    await waitFor(tester, find.byKey(const Key('late-text')));
    expect(tester.widget<TextField>(find.byKey(const Key('late-text'))).controller!.text, contains('arriver vers 22 h 30'));
    await shot(tester, 'f1907-brouillon');
    await back(tester);

    // 5. Dossier gardé, puis ouvert sans réseau.
    await tap(find.byKey(const Key('dossier')));
    await waitFor(tester, find.byKey(const Key('dossier-keep')));
    await tester.tap(find.byKey(const Key('dossier-keep')));
    await waitFor(tester, find.textContaining('Copie chiffrée du'));
    await hold(tester, 5);
    await shot(tester, 'f1908-dossier-garde');
    await back(tester);
    // La répétition locale n'a pas de mode avion : cette partie ne se prouve que sur Android.
    if (Platform.isAndroid) {
      await _network(tester, on: false);
      await tap(find.byKey(const Key('dossier')));
      await waitFor(tester, find.byKey(const Key('dossier-offline')), timeout: const Duration(seconds: 60));
      await shot(tester, 'f1909-mode-avion');
      await tap(find.textContaining('Billet fictif.png'));
      await waitFor(tester, find.text('Voir'));
      await tester.tap(find.text('Voir'));
      await waitFor(tester, find.byType(InteractiveViewer));
      await shot(tester, 'f1910-billet-hors-ligne');
      await _network(tester, on: true);
    }
    step('fin');
  });
}

/// Billet factice : damier noir et blanc, sans aucun code réel.
Future<List<int>> _ticket() async {
  final r = PictureRecorder();
  final c = Canvas(r)..drawColor(Colors.white, BlendMode.src);
  for (var x = 0; x < 8; x++) {
    for (var y = 0; y < 8; y++) {
      if ((x + y).isEven) c.drawRect(Rect.fromLTWH(20.0 + x * 20, 20.0 + y * 20, 20, 20), Paint()..color = Colors.black);
    }
  }
  final img = await r.endRecording().toImage(200, 200);
  return (await img.toByteData(format: ImageByteFormat.png))!.buffer.asUint8List();
}
