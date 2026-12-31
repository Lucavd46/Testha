import 'package:unlimited/design/appearance.dart';
import 'package:unlimited/core/api/outing_session.dart';
import 'package:unlimited/features/outing/outing_controller.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/app.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/core/auth/token_storage.dart';
import 'package:unlimited/core/demo/demo_server.dart';
import 'package:unlimited/core/notifications/reminders.dart';
import 'package:unlimited/core/notifications/together_alerts.dart';
import 'package:unlimited/core/offline/offline_cache.dart';
import 'package:unlimited/core/offline/private_files.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/router.dart';
import 'package:unlimited/seuil.dart';
import 'package:unlimited/core/launch/launch_bridge.dart';
import 'a11y_audit.dart';

final _raw = File('assets/demo/snapshot.json').readAsStringSync();
final _snapshot = jsonDecode(_raw) as Map<String, dynamic>;
final _monday = DateTime.parse(_snapshot['monday'] as String);

/// Application réelle (vrai dépôt, vrai client Dio) : seule la couche réseau est celle du mode essai.
ProviderContainer _container(SharedPreferences sp, {DateTime? now, MemoryTokenStorage? tokens, bool beta = false, bool simulate = false}) => ProviderContainer(retry: (_, _) => null, overrides: [
      seuilProvider.overrideWithValue(beta),
      if (simulate) outingProvider.overrideWith(_Session.new),
      sharedPrefsProvider.overrideWithValue(sp),
      tokenStorageProvider.overrideWithValue(tokens ?? MemoryTokenStorage()),
      offlineCacheProvider.overrideWithValue(MemoryOfflineCache()),
      privateFilesProvider.overrideWithValue(MemoryPrivateFiles()),
      reminderSchedulerProvider.overrideWithValue(RecordingReminderScheduler()),
      togetherAlertsProvider.overrideWithValue(RecordingTogetherAlerts()),
      serverWarmupProvider.overrideWith((ref) async => false),
      demoServerProvider.overrideWithValue(DemoServer(load: () async => _raw, now: now == null ? null : () => now)),
    ]);

Future<Repository> _repo({DateTime? now}) async {
  SharedPreferences.setMockInitialValues({'demo': true});
  final c = _container(await SharedPreferences.getInstance(), now: now);
  addTearDown(c.dispose);
  return c.read(repositoryProvider);
}

Future<ProviderContainer> _pump(WidgetTester tester, {bool demo = true, bool beta = false}) async {
  SharedPreferences.setMockInitialValues({'demo': demo});
  final tokens = MemoryTokenStorage();
  if (demo) await tokens.write(access: 'essai', refresh: 'essai');
  final c = _container(await SharedPreferences.getInstance(), tokens: tokens, beta: beta);
  addTearDown(c.dispose);
  tester.view.physicalSize = const Size(824, 1830);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const UnlimitedApp()));
  await tester.pumpAndSettle();
  return c;
}

class _Session extends OutingController {
  @override
  Future<OutingView> build() async => (session: null, cachedAt: null);

  void change(bool active) {
    final json = jsonDecode(File('test/fixtures/outing_session.json').readAsStringSync()) as Map;
    state = AsyncData((
      session: active ? OutingSession.fromJson(json['session'] as Map<String, dynamic>) : null,
      cachedAt: null,
    ));
  }
}

void main() {
  test('SEUIL • séparation du compte et de l’essai sur le même téléphone', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      seuilProvider.overrideWithValue(true),
    ]);
    addTearDown(c.dispose);
    final settings = c.read(settingsProvider.notifier);
    expect(c.read(dioProvider).options.headers['X-Seuil-Catalogue'], 'nancy-v1');
    await settings.update(c.read(settingsProvider).copyWith(demo: true));
    expect(prefs.getBool('demo'), false);
    expect(c.read(tokenStorageProvider), isA<MemoryTokenStorage>());
    expect(c.read(offlineCacheProvider), isA<MemoryOfflineCache>());
    expect(c.read(privateFilesProvider), isA<MemoryPrivateFiles>());
    expect(c.read(reminderSchedulerProvider), isA<RecordingReminderScheduler>());
    expect(c.read(dioProvider).httpClientAdapter, isA<DemoServer>());
    await c.read(tokenStorageProvider).write(access: 'essai', refresh: 'essai');
    await settings.update(c.read(settingsProvider).copyWith(demo: false));
    expect(c.read(tokenStorageProvider), isA<SecureTokenStorage>());
    expect(c.read(offlineCacheProvider), isA<SecureOfflineCache>());
    expect(c.read(privateFilesProvider), isA<EncryptedPrivateFiles>());
    expect(c.read(dioProvider).options.headers['X-Seuil-Catalogue'], 'nancy-v1');
    expect(containsDemo({'items': [{'isDemo': true}]}), isTrue);
    expect(containsDemo({'items': [{'isDemo': false}]}), isFalse);
    await settings.update(c.read(settingsProvider).copyWith(demo: true));
    expect((await c.read(tokenStorageProvider).read()).access, isNull);
  });

  test('SEUIL • horaires locaux, modes manuels et changement de date', () {
    expect(scheduledLight(DateTime(2026, 12, 31, 6, 59)), Brightness.dark);
    expect(scheduledLight(DateTime(2026, 12, 31, 7)), Brightness.light);
    expect(scheduledLight(DateTime(2026, 12, 31, 19, 59)), Brightness.light);
    expect(scheduledLight(DateTime(2026, 12, 31, 20)), Brightness.dark);
    expect(nextBoundary(DateTime(2026, 12, 31, 20)), DateTime(2027, 1, 1, 7));
    expect(nextBoundary(DateTime(2026, 12, 31, 7)), DateTime(2026, 12, 31, 20));
    expect(resolveLight('light', DateTime(2026), null), Brightness.light);
    expect(resolveLight('dark', DateTime(2026, 1, 1, 10), null), Brightness.dark);
  });

  testWidgets('SEUIL • premier lancement, choix persistant sans toucher à la motricité', (tester) async {
    SharedPreferences.setMockInitialValues({'touchSize': 80, 'reduceMotion': true});
    final sp = await SharedPreferences.getInstance();
    final c = _container(sp, beta: true);
    addTearDown(c.dispose);
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const SeuilRoot()));
    await tester.pumpAndSettle();
    expect(find.text('Aperçu d’Horizon Libre'), findsOneWidget);
    await tester.tap(find.byKey(const Key('choose-calm')));
    await tester.pumpAndSettle();
    expect(find.text('Aperçu de Calme Essentiel'), findsOneWidget);
    await tester.tap(find.byKey(const Key('save-day')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('save-day')), findsNothing);
    final restored = _container(sp, beta: true);
    addTearDown(restored.dispose);
    final settings = restored.read(settingsProvider);
    expect(settings.calmDay, isTrue);
    expect(settings.autonomy, isFalse);
    expect(settings.touchSize, 80);
    expect(settings.reduceMotion, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('SEUIL • la bascule attend la fin de la sortie et reprend à 7 h', (tester) async {
    SharedPreferences.setMockInitialValues({'demo': true, 'seuil.calmDay': false});
    final sp = await SharedPreferences.getInstance();
    final tokens = MemoryTokenStorage();
    await tokens.write(access: 'essai', refresh: 'essai');
    final c = _container(sp, beta: true, tokens: tokens, simulate: true);
    addTearDown(c.dispose);
    var now = DateTime(2026, 12, 30, 19, 59);
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: SeuilRoot(clock: () => now)));
    await tester.pumpAndSettle();
    Brightness shown() => tester.widget<UnlimitedApp>(find.byType(UnlimitedApp)).appearance!;
    final session = c.read(outingProvider.notifier) as _Session;
    session.change(true);
    await tester.pumpAndSettle();
    expect(sp.getBool('seuil.heldNight'), isFalse);
    now = DateTime(2026, 12, 30, 20);
    await tester.pump(const Duration(minutes: 1));
    expect(shown(), Brightness.light);
    session.change(false);
    await tester.pumpAndSettle();
    expect(shown(), Brightness.dark);
    expect(sp.containsKey('seuil.heldNight'), isFalse);
    now = DateTime(2026, 12, 31, 7);
    await tester.pump(const Duration(hours: 11));
    await tester.pumpAndSettle();
    expect(shown(), Brightness.light);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('SEUIL filtre aussi les anciens raccourcis Android', () {
    final chosen = ['admin', 'together', 'planning', 'pass'];
    expect(systemShortcuts(chosen, beta: true).map((s) => s['route']), ['/pass']);
    expect(systemShortcuts(['admin'], beta: true).first['route'], '/planner');
    expect(frozenPath('/pass/share'), isFalse);
    expect(frozenPath('/profile/privacy'), isFalse);
    expect(frozenPath('/%61dmin/pieces'), isTrue);
  });

  testWidgets('SEUIL à 200 % sur 360 dp • les trois affichages restent utilisables', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final c = await _pump(tester, beta: true);
    tester.view.physicalSize = const Size(720, 1440);
    final initial = c.read(settingsProvider);
    for (final mode in ['light', 'dark', 'calme']) {
      final calm = mode == 'calme';
      await c.read(settingsProvider.notifier).update(initial.copyWith(
        theme: calm ? 'light' : mode, autonomy: calm, simpleView: calm,
      ));
      await tester.pumpAndSettle();
      final button = find.text('Préparer une sortie');
      await tester.scrollUntilVisible(button, 160, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      expect(MediaQuery.textScalerOf(tester.element(button)).scale(16), 32);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('SEUIL limite la navigation et protège les liens directs', (tester) async {
    final c = await _pump(tester, beta: true);
    final router = c.read(routerProvider);
    expect(find.byType(NavigationDestination), findsNWidgets(3));
    expect(find.text('Préparer une sortie'), findsOneWidget);
    for (final path in ['/admin/pieces', '/together/groups', '/calendar', '/life/routines', '/homes']) {
      router.go('/sorties');
      await tester.pumpAndSettle();
      expect(find.text('Mes sorties'), findsOneWidget);
      router.go(path);
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/home');
    }
    await tester.tap(find.text('Moi'));
    await tester.pumpAndSettle();
    expect(find.text('Mon profil'), findsOneWidget);
    expect(find.text('Freedom Together'), findsNothing);
  });

  test('les données embarquées sont toutes fictives', () {
    final places = ((_snapshot['get'] as Map)['/places'] as Map)['items'] as List;
    expect(places, isNotEmpty);
    expect(places.every((p) => (p as Map)['isDemo'] == true), isTrue);
    expect(_raw, isNot(contains('@gmail')));
  });

  group('dates', () {
    test('dix semaines plus tard : même jour de semaine, même heure, faits officiels inchangés', () async {
      final now = DateTime(_monday.year, _monday.month, _monday.day + 70, 10); // un lundi
      final repo = await _repo(now: now);
      final agenda = await repo.agendaJson(DateTime(now.year, now.month, now.day), DateTime(now.year, now.month, now.day + 1));
      final kine = (agenda['items'] as List).cast<Map>().singleWhere((i) => i['title'] == 'Kiné');
      final at = DateTime.parse(kine['startAt'] as String).toLocal();
      final recorded = ((_snapshot['agenda'] as Map)['items'] as List).cast<Map>().firstWhere((i) => i['title'] == 'Kiné')['startAt'] as String;
      expect((at.weekday, at.hour, at.day), (DateTime.monday, DateTime.parse(recorded).toLocal().hour, now.day));
      final day = await repo.dayJson();
      expect((day['lines'] as List).first, startsWith('Lundi ${now.day == 1 ? '1er' : now.day} '));
      final guide = (_snapshot['get'] as Map)['/admin/guide'];
      expect((await repo.api.get('/admin/guide')), guide);
      expect((await repo.home()).greeting, startsWith('Bonjour'));
    });

    test('rappels : seulement dans l’intervalle demandé', () async {
      final now = DateTime(_monday.year, _monday.month, _monday.day, 6);
      final repo = await _repo(now: now);
      final r = await repo.reminders(now, now.add(const Duration(days: 7)));
      expect(r.items, isNotEmpty);
      expect(r.items.every((i) => i.at.isAfter(now) && i.at.isBefore(now.add(const Duration(days: 7)))), isTrue);
    });
  });

  group('actions en mémoire', () {
    test('rendez-vous créé, visible, rappelé, puis supprimé', () async {
      final repo = await _repo();
      final start = DateTime.now().add(const Duration(days: 2));
      await repo.createEvent({'title': 'Dentiste', 'category': 'APPOINTMENT', 'startAt': start.toUtc().toIso8601String(), 'endAt': start.add(const Duration(hours: 1)).toUtc().toIso8601String(), 'reminderMinutes': [30]});
      Future<List<Map>> find() async => ((await repo.agendaJson(start, start.add(const Duration(hours: 1))))['items'] as List).cast<Map>().where((i) => i['title'] == 'Dentiste').toList();
      final created = (await find()).single;
      final reminders = (await repo.reminders(DateTime.now(), DateTime.now().add(const Duration(days: 7)))).items;
      expect(reminders.where((r) => r.title.contains('Dentiste')), hasLength(1));
      await repo.deleteEvent(created['id'] as String);
      expect(await find(), isEmpty);
    });

    test('favori, plan, message, vote, invitation, démarche', () async {
      final repo = await _repo();
      final place = (await repo.places(const PlaceQuery(dataset: 'demo'))).first;
      await repo.setFavorite(place.id, true);
      expect((await repo.place(place.id)).isFavorite, isTrue);
      expect((await repo.favorites()).single.id, place.id);
      await repo.setFavorite(place.id, false);
      expect(await repo.favorites(), isEmpty);
      expect(await repo.places(const PlaceQuery()), isEmpty, reason: 'aucun lieu fictif sous l’étiquette « Réels »');

      final plan = (await repo.plans()).single;
      expect((await repo.confirmPlan(plan.id, acknowledgeWarnings: true)).status, 'CONFIRMED');
      expect((await repo.plan(plan.id)).status, 'CONFIRMED');

      final me = await repo.together();
      final friend = me.connections.singleWhere((c) => c.state == 'FRIEND');
      await repo.sendTogetherMessage(friend.id, 'x', 'Bonjour');
      expect((await repo.threadTogether(friend.id)).messages.first.content, 'Bonjour');
      final invited = me.connections.singleWhere((c) => c.state == 'INCOMING');
      await repo.acceptTogether(invited.id);
      expect((await repo.threadTogether(invited.id)).messages, isEmpty);

      final group = (await repo.togetherGroups()).single;
      final poll = (await repo.togetherPolls(group.id)).single;
      await repo.voteTogetherPoll(group.id, poll.id, [poll.options.first.id]);
      await repo.voteTogetherPoll(group.id, poll.id, [poll.options.last.id]);
      final voted = (await repo.togetherPolls(group.id)).single;
      expect(voted.options.map((o) => o.votes), [0, 1]);

      final c = (await repo.adminCases()).single;
      final key = (await repo.adminCase(c.id)).checklist.first.key;
      expect((await repo.setAdminChecklist(c.id, key, true)).checklist.first.done, isTrue);
    });

    test('retrait du lundi : retirer aussi la préparation du résumé sans supprimer la lecture', () async {
      final repo = await _repo(now: DateTime(2026, 12, 28, 12));
      expect((await repo.dayJson()).toString(), contains('Préparation : Kiné'));
      await repo.withdrawNeedsConsent();
      final day = await repo.dayJson();
      expect(day.toString(), isNot(contains('Kiné')));
      expect(day.toString(), contains('Lecture au calme'));
    });

    test('besoins : le retrait de l’accord efface, comme sur le serveur', () async {
      final repo = await _repo();
      expect((await repo.profile()).needsConsent, isTrue);
      final p = await repo.withdrawNeedsConsent();
      expect(p.needsConsent, isFalse);
      expect([...p.accessNeeds, ...p.mobilityModes, ...p.routines], isEmpty);
      expect((await repo.pass()).updatedAt, isNull);
      expect([...await repo.adminCases(), ...await repo.helpers()], isEmpty);
      final now = DateTime.now();
      final from = DateTime(now.year, now.month, now.day - now.weekday + 1);
      final left = Agenda.fromJson(await repo.agendaJson(from, from.add(const Duration(days: 7)))).items;
      expect(left, isNotEmpty);
      expect(left.where((i) => i.prescribed || i.category == 'CARE' || i.category == 'HUMAN_AID' || i.helperId != null), isEmpty);
      expect((await repo.reminders(from, from.add(const Duration(days: 7)))).items.where((r) => r.title.contains('Kiné') || r.title.contains('Aide au lever')), isEmpty);
      expect((await repo.dayJson()).toString(), isNot(contains('Kiné')));
      final text = await repo.needsConsentText();
      expect((await repo.updateProfile({'needsConsent': text.version})).needsConsent, isTrue);
    });

    test('brouillon du Copilot : placé le jour demandé, dans un moment libre', () async {
      final now = DateTime(2027, 2, 10, 8, 5);
      final b = await (await _repo(now: now)).briefing();
      final drafts = b.suggestions.expand((s) => s.actions).map((a) => a.draft).nonNulls.toList();
      expect(drafts, isNotEmpty);
      for (final d in drafts) {
        expect((d.startAt.year, d.startAt.month, d.startAt.day), (2027, 2, 10));
        expect(d.startAt.isBefore(now), isFalse);
        expect(d.endAt.difference(d.startAt), const Duration(minutes: 30));
      }
    });

    test('le reste est refusé clairement, jamais simulé en silence', () async {
      final repo = await _repo();
      await expectLater(repo.blockTogether('x'), throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('mode essai'))));
      await expectLater(repo.createPassShare(['access'], minutes: 60), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'demo_unavailable')));
      expect((await repo.sendMessage('Raconte-moi une blague')).reply.content, contains('En mode essai'));
      expect((await repo.sendMessage('Trouve-moi un restaurant')).reply.payload?['type'], 'places');
    });
  });

  testWidgets('« Essayer sans compte » ouvre l’accueil, « Quitter » ramène à la connexion', (tester) async {
    final c = await _pump(tester, demo: false);
    final button = find.text('Essayer sans compte');
    await tester.scrollUntilVisible(button, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.textContaining('Mode essai :'), findsOneWidget);
    expect(find.textContaining('Alex (essai)'), findsOneWidget);
    await tester.tap(find.text('Quitter le mode essai'));
    await tester.pumpAndSettle();
    expect(find.text('Se connecter'), findsOneWidget);
    expect(c.read(settingsProvider).demo, isFalse);
  });

  final group1 = ((_snapshot['get'] as Map)['/together/groups'] as Map)['items'] as List;
  final gid = (group1.first as Map)['id'];
  String first(String prefix) => ((_snapshot['get'] as Map).keys.cast<String>()).firstWhere((k) => k.startsWith(prefix) && k.length > prefix.length);
  testWidgets('SEUIL • accès, puis aller-retour du plan en mode essai', (tester) async {
    final c = await _pump(tester, beta: true);
    final router = c.read(routerProvider);
    router.go(first('/places/'));
    await tester.pumpAndSettle();
    expect(find.text('Avant de partir'), findsOneWidget);
    expect(tester.takeException(), isNull);
    router.go('/plans/${first('/planner/plans/').split('/').last}');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('seuil-journey')), findsOneWidget);
    expect(find.text('Départ limite inconnu · vérifiez le retour.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  final routes = <String>[
    '/home', '/explore', '/explore?tab=events', '/assistant', '/assistant/briefing', '/assistant/settings', '/calendar', '/planner', '/favorites', '/events',
    first('/places/'), '/plans/${first('/planner/plans/').split('/').last}',
    '/profile', '/profile/needs', '/profile/display', '/profile/autonomy', '/profile/privacy', '/profile/mobility', '/profile/sessions', '/profile/consents', '/profile/region',
    '/life/routines', '/life/helpers', '/life/settings', '/life/share', '/pass', '/pass/edit', '/pass/share',
    '/together', '/together/edit', '/together/discover', '/together/rules', '/together/sanctions', '/together/groups', '/together/groups/$gid', '/together/groups/$gid/chat',
    first('/together/groups/$gid/outings/'), '/together/groups/$gid/sharing', '/together/thread/${first('/together/connections/').split('/')[3]}', '/together/notifications',
    '/admin', first('/admin/cases/'),
  ];
  for (final route in routes) {
    testWidgets('écran utilisable en mode essai : $route', (tester) async {
      final handle = tester.ensureSemantics();
      final c = await _pump(tester);
      c.read(routerProvider).go(route);
      await tester.pumpAndSettle();
      expect(find.text('Réessayer'), findsNothing);
      expect(find.textContaining('mode essai.'), findsNothing);
      expect(find.textContaining('Page Not Found'), findsNothing);
      expect(ambiguousNames(tester), isEmpty);
      expect(unreachable(tester), isEmpty);
      handle.dispose();
    });
  }
}
