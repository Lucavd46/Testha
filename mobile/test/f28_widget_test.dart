import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/auth/auth_controller.dart';
import 'package:unlimited/core/launch/launch_bridge.dart';
import 'package:unlimited/core/launch/next_step.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/features/life/item_export.dart' show showItemExport;
import 'helpers.dart';

/// F28 « Rendre le planning utilisable depuis Android ». Le téléphone est simulé ; le vrai dessin du widget se vérifie sur émulateur.
String _token(String sub) => 'e30.${base64Url.encode(utf8.encode(jsonEncode({'sub': sub}))).replaceAll('=', '')}.x';
String _location(Harness h) => h.router.routerDelegate.currentConfiguration.matches.last.matchedLocation;
Finder _k(String key) => find.byKey(Key(key));

class _Phone {
  int widgets = 1;
  bool canPin = true;
  Object? launch;
  /// Contenus écrits, dans l'ordre. null : effacé.
  final written = <Map<String, dynamic>?>[];
  void install(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launchChannel, (call) async => switch (call.method) {
          'takeRoute' => launch,
          'nextStepWidgets' => widgets,
          'pinNextStep' => canPin,
          'setNextStep' => () {
              written.add(call.arguments == null ? null : (jsonDecode(call.arguments as String) as Map).cast());
              return null;
            }(),
          _ => null,
        });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launchChannel, null));
  }
}

final _step = (title: 'Concert fictif', location: 'Salle fictive' as String?, start: DateTime.utc(2027, 1, 9, 22, 30), end: DateTime.utc(2027, 1, 10, 1), depart: null as DateTime?, planId: 'p1' as String?);

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  test('contenu transmis : ce qui ne doit pas s’afficher n’y est pas', () {
    Map item(String d) => ((jsonDecode(nextStepPayload([_step], account: 'u1', detail: d, at: DateTime.utc(2027))) as Map)['items'] as List).single as Map;
    expect(item('discreet').keys, ['start', 'end', 'route']);
    expect([item('title')['title'], item('title').containsKey('location')], ['Concert fictif', false]);
    expect([item('place')['location'], item('place')['route']], ['Salle fictive', '/plans/p1']);
  });

  test('écran demandé : un plan seulement avec un compte, rien d’autre', () {
    expect(launchRequestOf({'route': '/plans/p1', 'account': 'u1'})?.account, 'u1');
    for (final bad in ['/plans/p1', {'route': '/plans/p1', 'account': null}, {'route': '/plans/../moderation', 'account': 'u1'}, {'route': '/plans/p1/edit', 'account': 'u1'}, {'route': '/moderation', 'account': 'u1'}, null]) {
      expect(launchRequestOf(bad), isNull, reason: '$bad');
    }
    expect(launchRequestOf({'route': '/outing', 'account': null})?.route, '/outing');
  });

  testWidgets('widget d’un autre compte : son plan ne s’ouvre pas, et l’app le dit', (tester) async {
    final phone = _Phone()..launch = {'route': '/plans/p1', 'account': 'ancien-compte'};
    phone.install(tester);
    final h = await pumpApp(tester);
    await tester.pumpAndSettle();
    expect(_location(h), '/home');
    expect(find.text('Ce raccourci venait d’un autre compte. Rien n’a été ouvert.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 6));
  });

  testWidgets('même compte : le plan s’ouvre, retour possible', (tester) async {
    final phone = _Phone();
    phone.install(tester);
    final h = await pumpApp(tester);
    await h.container.read(tokenStorageProvider).write(access: _token('u1'), refresh: 'r');
    final data = const StandardMethodCodec().encodeMethodCall(const MethodCall('route', {'route': '/plans/p1', 'account': 'u1'}));
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(launchChannel.name, data, (_) {});
    await tester.pumpAndSettle();
    expect([_location(h), h.router.canPop()], ['/plans/p1', true]);
  });

  testWidgets('quitter l’app relit les étapes ; se déconnecter efface tout', (tester) async {
    final phone = _Phone(), repo = FakeRepository()..steps = [_step];
    phone.install(tester);
    final h = await pumpApp(tester, repoOverride: repo);
    await h.container.read(tokenStorageProvider).write(access: _token('u1'), refresh: 'r');
    phone.written.clear();
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect([phone.written.single!['account'], ((phone.written.single!['items'] as List).single as Map).containsKey('title')], ['u1', false]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await h.container.read(authProvider.notifier).forget();
    await tester.pumpAndSettle();
    expect(phone.written.last, isNull);
  });

  testWidgets('aucun widget posé : rien n’est demandé ni gardé', (tester) async {
    final phone = _Phone()..widgets = 0, repo = FakeRepository()..steps = [_step];
    phone.install(tester);
    final h = await pumpApp(tester, repoOverride: repo);
    await h.container.read(nextStepWidgetProvider).sync();
    expect([repo.stepCalls, phone.written], [0, []]);
  });

  testWidgets('réglage : ancien contenu effacé avant le nouveau ; ajout sans appui long, sinon mode d’emploi', (tester) async {
    final phone = _Phone()..widgets = 0..canPin = false, repo = FakeRepository()..steps = [_step];
    phone.install(tester);
    final h = await pumpApp(tester, location: '/profile/widget', repoOverride: repo, size: const Size(412, 1600));
    await h.container.read(tokenStorageProvider).write(access: _token('u1'), refresh: 'r');
    await _tap(tester, _k('widget-pin'));
    expect(_k('widget-manual'), findsOneWidget);
    phone.widgets = 1;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(_k('widget-on'), findsOneWidget);
    phone.written.clear();
    await _tap(tester, _k('detail-place'));
    expect(h.container.read(settingsProvider).widgetDetail, 'place');
    expect(phone.written.first, isNull);
    expect(((phone.written.last!['items'] as List).single as Map)['location'], 'Salle fictive');
  });

  testWidgets('copie d’un élément : aperçu exact, choix relu, rien ne part avant l’accord', (tester) async {
    final repo = FakeRepository(), h = await pumpApp(tester, repoOverride: repo, size: const Size(412, 1400));
    showItemExport(h.router.routerDelegate.navigatorKey.currentContext!, id: 'e1', startAt: DateTime(2027, 1, 9, 23, 30));
    await tester.pumpAndSettle();
    Finder shown(String t) => find.descendant(of: _k('export-preview'), matching: find.textContaining(t));
    expect(shown('Concert fictif'), findsOneWidget);
    // Après minuit : la fin dit son jour.
    expect(shown('Samedi 9 janvier, 23 h 30 à 01 h 30, dimanche 10 janvier'), findsOneWidget);
    expect(shown('Salle fictive'), findsNothing);
    await _tap(tester, find.text('Occupé'));
    expect(shown('Concert'), findsNothing);
    repo.itemExportError = ApiException(409, 'item_changed', 'Cet élément a changé ou n’existe plus : relisez votre planning.');
    await _tap(tester, find.text('Titre et lieu'));
    expect(_k('export-preview'), findsNothing);
    expect(find.textContaining('Cet élément a changé'), findsOneWidget);
    expect(_k('sheet-save'), findsNothing);
    repo.itemExportError = null;
    await _tap(tester, find.text('Réessayer'));
    expect(shown('Salle fictive'), findsOneWidget);
    expect(repo.itemExports, [('e1', 'title'), ('e1', 'busy'), ('e1', 'place'), ('e1', 'place')]);
  });
}
