import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/trips.dart';
import 'package:unlimited/core/auth/auth_controller.dart';
import 'package:unlimited/core/offline/private_files.dart';
import 'package:unlimited/features/trips/trip_change.dart' show tripProvider;
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F19 « Préparer un week-end dans une autre ville ». Fixture : réponses réelles du serveur, voyage fictif Nancy–Lyon.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

final _offline = ApiException(null, 'offline', 'Impossible de joindre le serveur.');
const _tall = Size(412, 4200);

/// Choisit une heure en l'écrivant : même chemin qu'au clavier.
Future<void> _time(WidgetTester tester, String key, String h, String m) async {
  await _tap(tester, find.byKey(Key(key)));
  if (find.byIcon(Icons.keyboard_outlined).evaluate().isNotEmpty) {
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
  }
  final fields = find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextField));
  await tester.enterText(fields.at(0), h);
  await tester.enterText(fields.at(1), m);
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  test('dates dites en clair', () {
    expect(spanDays('2027-01-15', '2027-01-17'), 'Du vendredi 15 au dimanche 17 janvier');
    expect(spanDays('2027-01-30', '2027-02-01'), 'Du samedi 30 janvier au lundi 1er février');
    expect(spanDays('2027-01-15', '2027-01-15'), 'Vendredi 15 janvier');
    expect([nextDay('2027-03-27'), nextDay('2027-03-28'), nextDay('2027-01-01', -1)], ['2027-03-28', '2027-03-29', '2026-12-31']);
  });

  group('copie chiffrée sur le téléphone', () {
    late Directory dir;
    late EncryptedPrivateFiles files;
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      FlutterSecureStorage.setMockInitialValues({});
      dir = Directory.systemTemp.createTempSync('f19-');
      files = EncryptedPrivateFiles(root: () async => dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));
    List<File> onDisk() => Directory('${dir.path}/private').existsSync() ? Directory('${dir.path}/private').listSync().whereType<File>().toList() : [];

    test('illisible sur le disque, relue à l’identique, falsification détectée', () async {
      final secret = utf8.encode('Référence ABCD42 ' * 1000);
      await files.put('trip-t-doc', secret);
      expect((await files.get('trip-t-doc'))!.bytes, secret);
      expect(latin1.decode(onDisk().single.readAsBytesSync()), isNot(contains('ABCD42')));
      final bytes = onDisk().single.readAsBytesSync();
      bytes[40] ^= 1;
      onDisk().single.writeAsBytesSync(bytes);
      expect(await files.get('trip-t-doc'), isNull);
    });
    test('déconnexion : tout est effacé, et une réponse en retard n’est pas gardée', () async {
      final session = files.session;
      await files.put('trip-t-doc', [1, 2, 3], session: session);
      await files.clear();
      expect(onDisk(), isEmpty);
      await files.put('trip-t-doc', [1, 2, 3], session: session);
      expect(onDisk(), isEmpty);
      expect(await files.get('trip-t-doc'), isNull);
    });
    test('un nom ne permet pas de sortir du dossier ; un voyage s’efface d’un coup', () async {
      await files.put('../../dehors', [1]);
      await files.put('trip-a-dossier', [1]);
      await files.put('trip-a-doc-1', [1]);
      await files.put('trip-b-dossier', [1]);
      expect(onDisk(), hasLength(4));
      await files.remove('trip-a');
      expect(await files.get('trip-a-doc-1'), isNull);
      expect(await files.get('trip-b-dossier'), isNotNull);
    });
  });

  group('accessibilité', () {
    for (final (route, state) in [('/trips', 'late'), ('/trips/new', 'late'), ('/trips/t', 'ok'), ('/trips/t', 'late'), ('/trips/t', 'empty'), ('/trips/t/settings', 'ok'), ('/trips/t/item?item=aller', 'late'), ('/trips/t/item?kind=stay', 'ok'), ('/trips/t/dossier', 'late'), ('/trips/t/share', 'late'), ('/trips/t/late/h', 'late')]) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$route, $state, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          final repo = FakeRepository()..tripCase = state;
          await pumpApp(tester, location: route, repoOverride: repo, size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectAccessibleScreen(tester);
          h.dispose();
        });
      }
    }
  });

  testWidgets('recette : train décalé, problème montré avant, renoncer ne change rien, puis brouillon', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied.add((c.arguments as Map)['text'] as String);
      return null;
    });
    final repo = FakeRepository()..tripCase = 'ok';
    await pumpApp(tester, location: '/trips/t', repoOverride: repo, size: _tall);
    expect(find.byKey(const Key('trip-ok')), findsOneWidget);
    expect(find.text('Partir de chez vous à 13 h 15.'), findsOneWidget);
    expect(find.text('De retour chez vous vers 20 h 35, dimanche 17 janvier.'), findsOneWidget);

    await _tap(tester, find.byKey(const Key('item-aller')));
    await tester.tap(find.text('Modifier'));
    await tester.pumpAndSettle();
    expect(find.text('Référence gardée : •••• 42'), findsOneWidget);
    await _time(tester, 'item-start', '17', '00');
    await _time(tester, 'item-end', '22', '10');
    await _tap(tester, find.byKey(const Key('item-save')));

    expect(find.byKey(const Key('change-preview')), findsOneWidget);
    expect(find.textContaining('Arrivée à « Hôtel Fictif » vers 22 h 30, après la dernière heure pour les clés (22 h 00).'), findsOneWidget);
    expect(find.textContaining('Votre billet n’est ni échangé ni annulé'), findsOneWidget);
    expect(find.text('2 trajets recalculés, 3 inchangés. Rien n’est encore enregistré.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('change-keep')));
    await tester.pumpAndSettle();
    expect(repo.tripChanges.where((c) => c['apply'] == true), isEmpty);
    // La saisie est toujours là.
    expect(find.text('22 h 10'), findsOneWidget);

    await _tap(tester, find.byKey(const Key('item-save')));
    await tester.tap(find.byKey(const Key('change-anyway')));
    await tester.pumpAndSettle();
    final sent = repo.tripChanges.last;
    expect([sent['apply'], sent['acknowledge']], [true, true]);
    final item = (sent['change'] as Map)['item'] as Map;
    expect([item['start'], item['end'], item['endDate'], item['booking']], ['17:00', '22:10', '2027-01-15', {'state': 'booked', 'keepRef': true}]);
    expect(item.containsKey('id'), isFalse);

    expect(find.textContaining('Billet : 14 h 00 à 19 h 05'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('fix-keys_late')));
    expect(find.textContaining('Rien n’est envoyé par UNLIMITED'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('late-text')), 'Texte relu');
    await _tap(tester, find.byKey(const Key('late-copy')));
    expect(copied, ['Texte relu']);
  });

  testWidgets('dossier : rien n’est gardé sans le demander ; ensuite, lisible en mode avion', (tester) async {
    final repo = FakeRepository();
    final h = await pumpApp(tester, location: '/trips/t/dossier', repoOverride: repo, size: _tall);
    expect(h.files.data, isEmpty);
    expect(find.text('Référence : •••• 42'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('dossier-keep')));
    expect(h.files.data.keys, {'trip-t-dossier', 'trip-t-doc-billet'});
    // Laisser disparaître le message.
    await tester.pumpAndSettle(const Duration(seconds: 6));

    repo.tripsError = _offline;
    h.router.go('/trips/t');
    await tester.pumpAndSettle();
    h.container.invalidate(tripProvider('t'));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('open-dossier')));
    expect(find.byKey(const Key('dossier-offline')), findsOneWidget);
    expect(find.textContaining('Copie du '), findsOneWidget);
    expect(find.text('1 rue Fictive'), findsOneWidget);
    expect(find.textContaining('Heures du billet : 14 h 00 à 19 h 05'), findsOneWidget);
    expect(find.byKey(const Key('ticket-add')), findsNothing);
    await _tap(tester, find.byKey(const Key('show-aller')));
    expect(find.text('Référence : ABCD42'), findsOneWidget);

    await h.container.read(authProvider.notifier).forget();
    await tester.pumpAndSettle();
    expect(h.files.data, isEmpty);
  });

  testWidgets('dossier rouvert après une coupure, la page du voyage restée dessous : il se dit hors ligne', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/trips/t', repoOverride: repo, size: _tall);
    await _tap(tester, find.byKey(const Key('dossier')));
    await _tap(tester, find.byKey(const Key('dossier-keep')));
    await tester.pumpAndSettle(const Duration(seconds: 6));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    repo.tripsError = _offline;
    await _tap(tester, find.byKey(const Key('dossier')));
    expect(find.byKey(const Key('dossier-offline')), findsOneWidget);
    expect(find.byKey(const Key('dossier-keep')), findsNothing);
  });

  testWidgets('hors ligne sans copie : l’app le dit, sans dossier vide', (tester) async {
    final repo = FakeRepository()..tripsError = _offline;
    await pumpApp(tester, location: '/trips/t/dossier', repoOverride: repo);
    expect(find.text('Pas de connexion'), findsOneWidget);
    expect(find.byKey(const Key('dossier-offline')), findsNothing);
  });

  testWidgets('voyage supprimé ailleurs : la copie du téléphone disparaît', (tester) async {
    final repo = FakeRepository();
    final h = await pumpApp(tester, location: '/trips/t/dossier', repoOverride: repo, size: _tall);
    await _tap(tester, find.byKey(const Key('dossier-keep')));
    repo.tripsError = ApiException(404, 'not_found', 'Voyage introuvable');
    h.router.go('/home');
    await tester.pumpAndSettle();
    h.router.go('/trips/t/dossier');
    await tester.pumpAndSettle();
    expect(h.files.data, isEmpty);
  });

  testWidgets('billet : choisi par la personne, rattaché à une étape, refusé s’il est trop lourd', (tester) async {
    final repo = FakeRepository();
    var size = 3 * 1024 * 1024;
    await pumpApp(tester, location: '/trips/t/dossier', repoOverride: repo, size: _tall, ticketPicker: () async => (name: 'Billet fictif.png', bytes: Uint8List(size)));
    await _tap(tester, find.byKey(const Key('ticket-add')));
    expect(find.textContaining('Fichier trop lourd'), findsOneWidget);
    size = 100;
    await _tap(tester, find.byKey(const Key('ticket-add')));
    await tester.tap(find.text('Train Nancy–Lyon').last);
    await tester.pumpAndSettle();
    expect(repo.tripChanges.single, {'name': 'Billet fictif.png', 'size': 100, 'itemId': 'aller'});
  });

  testWidgets('résumé : texte exact, adresses seulement si demandées, jamais l’ancien texte après un échec', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/trips/t/share', repoOverride: repo, size: _tall);
    expect(find.textContaining('Pas dans ce texte : références de réservation, notes, billets et pièces, adresses, contacts.'), findsOneWidget);
    expect(find.textContaining('rue Fictive'), findsNothing);
    await _tap(tester, find.byKey(const Key('with-address')));
    expect(find.textContaining('rue Fictive'), findsOneWidget);
    repo.tripsError = _offline;
    await _tap(tester, find.byKey(const Key('with-address')));
    expect(find.byKey(const Key('summary-text')), findsNothing);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('summary-copy'))).onPressed, isNull);
  });

  testWidgets('nouvelle étape : ce qui manque est dit ; aucune heure n’est supposée', (tester) async {
    final repo = FakeRepository()..tripCase = 'empty';
    await pumpApp(tester, location: '/trips/t', repoOverride: repo, size: _tall);
    await _tap(tester, find.byKey(const Key('fix-no_outbound')));
    expect(find.text('À choisir'), findsNWidgets(2));
    await _tap(tester, find.byKey(const Key('item-save')));
    expect(find.text('Indiquez le départ et l’arrivée.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('item-from')), 'Nancy');
    await tester.enterText(find.byKey(const Key('item-to')), 'Lyon');
    await _tap(tester, find.byKey(const Key('item-save')));
    expect(find.text('Choisissez l’heure de début et l’heure de fin.'), findsOneWidget);
    await _time(tester, 'item-start', '22', '00');
    await _time(tester, 'item-end', '07', '00');
    // Train de nuit : l'arrivée passe au lendemain, et c'est écrit.
    expect(find.text('Samedi 16 janvier'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('item-save')));
    final item = (repo.tripChanges.last['change'] as Map)['item'] as Map;
    expect([item['title'], item['endDate'], item['travelMinutes'], item['direction'], item['booking']], ['Train Nancy à Lyon', '2027-01-16', null, 'out', null]);
  });
}
