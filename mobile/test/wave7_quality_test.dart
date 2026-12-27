import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/core/auth/auth_controller.dart';
import 'package:unlimited/core/auth/token_storage.dart';
import 'package:unlimited/core/notifications/reminders.dart';
import 'package:unlimited/core/offline/offline_cache.dart';
import 'package:unlimited/core/offline/private_files.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/design/theme.dart';
import 'package:unlimited/design/widgets/place_visuals.dart';
import 'package:unlimited/features/life/life_providers.dart';
import 'package:unlimited/features/together/activity.dart';
import 'helpers.dart';
import 'network_test.dart' show ScriptedAdapter;

/// Vague 7 : chaque test ci-dessous échouait avant la correction correspondante (docs/PERFORMANCES_V7.md).

/// Dépôt dont certaines réponses attendent que le test les libère.
class SlowRepository extends FakeRepository {
  Completer<void>? gate;
  Object? failure;
  final cities = <String?>[];
  Future<void> _wait() async {
    final g = gate;
    if (g != null) await g.future;
    if (failure != null) throw failure!;
  }

  @override
  Future<Map<String, dynamic>> agendaJson(DateTime from, DateTime to) async {
    await _wait();
    return super.agendaJson(from, to);
  }

  @override
  Future<TogetherActivity> togetherActivity() async {
    await _wait();
    return TogetherActivity.fromJson({
      'unreadMessages': 1,
      'prefs': <String, dynamic>{},
      'items': [{'key': 'message:1', 'kind': 'MESSAGE', 'title': 'Camille', 'count': 1, 'at': '2027-01-04T10:00:00Z', 'connectionId': '1'}],
    });
  }

  @override
  Future<EventPage> events({String? q, String? city, String? genre, DateTime? from, DateTime? to, int page = 1, int pageSize = 20}) async {
    cities.add(from == null ? 'toutes' : 'filtrées');
    final result = super.events(q: q, city: city, genre: genre, from: from, to: to, page: page, pageSize: pageSize);
    if (from != null) return EventPage.fromJson({...fixture('events'), 'items': const [], 'total': 0, 'hasMore': false});
    await _wait();
    return result;
  }

  @override
  Future<({String conversationId, ChatMessage reply, String engine, bool localOnly})> sendMessage(String message, {String? conversationId, String? planId}) async {
    await _wait();
    return super.sendMessage(message, conversationId: conversationId);
  }

  @override
  Future<Plan> createPlan(String intent) async {
    await _wait();
    return super.createPlan(intent);
  }
}

class BrokenTokenStorage extends MemoryTokenStorage {
  @override
  Future<({String? access, String? refresh})> read() async => throw PlatformException(code: 'BadPaddingException');
}

class BrokenCache extends MemoryOfflineCache {
  @override
  Future<void> clear() async => throw PlatformException(code: 'read');
}

Future<ProviderContainer> containerWith({FakeRepository? repo, TokenStorage? tokens, OfflineCache? cache, ReminderScheduler? reminders}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final c = ProviderContainer(retry: (_, _) => null, overrides: [
    sharedPrefsProvider.overrideWithValue(prefs),
    tokenStorageProvider.overrideWithValue(tokens ?? (MemoryTokenStorage()..access = 'a'..refresh = 'r')),
    offlineCacheProvider.overrideWithValue(cache ?? MemoryOfflineCache()),
    privateFilesProvider.overrideWithValue(MemoryPrivateFiles()),
    reminderSchedulerProvider.overrideWithValue(reminders ?? RecordingReminderScheduler()),
    if (repo != null) repositoryProvider.overrideWithValue(repo),
  ]);
  addTearDown(c.dispose);
  c.listen(authProvider, (_, _) {});
  await pumpEventQueue();
  return c;
}

Range week([int offset = 0]) {
  final n = DateTime.now();
  return (from: DateTime(n.year, n.month, n.day + offset), to: DateTime(n.year, n.month, n.day + offset + 7));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Session', () {
    test('clé de sécurité du téléphone perdue : écran de connexion, pas un démarrage sans fin', () async {
      final c = await containerWith(tokens: BrokenTokenStorage());
      expect(c.read(authProvider).status, AuthStatus.signedOut);
    });

    test('cache illisible à la déconnexion : les rappels du téléphone sont quand même annulés', () async {
      final reminders = RecordingReminderScheduler()..scheduled.addAll((await FakeRepository().reminders(DateTime.now(), DateTime.now())).items);
      expect(reminders.scheduled, isNotEmpty);
      final c = await containerWith(cache: BrokenCache(), reminders: reminders);
      await c.read(authProvider.notifier).forget();
      expect(reminders.scheduled, isEmpty);
    });

    test('session révoquée à distance : les données gardées hors ligne sont effacées', () async {
      final cache = MemoryOfflineCache();
      await cache.put('pass', {'x': 1});
      final c = await containerWith(cache: cache);
      c.read(sessionExpiredProvider.notifier).bump();
      await pumpEventQueue();
      expect(c.read(authProvider).status, AuthStatus.signedOut);
      expect(cache.data, isEmpty);
    });

    test('déconnexion pendant le renouvellement : la session effacée n’est pas réécrite', () async {
      final tokens = MemoryTokenStorage()..access = 'ancien'..refresh = 'r1';
      final c = await containerWith(tokens: tokens);
      final dio = c.read(dioProvider);
      dio.httpClientAdapter = _LogoutDuringRefresh(tokens);
      await expectLater(Api(dio).get('/home'), throwsA(isA<ApiException>()));
      expect((tokens.access, tokens.refresh), (null, null));
    });
  });

  group('Compte précédent', () {
    test('une activité Together reçue après la déconnexion est ignorée', () async {
      final repo = SlowRepository()..gate = Completer();
      final c = await containerWith(repo: repo);
      c.listen(togetherActivityProvider, (_, _) {});
      final pending = c.read(togetherActivityProvider.notifier).refresh();
      await c.read(authProvider.notifier).forget();
      repo.gate!.complete();
      await pending;
      expect(c.read(togetherActivityProvider), isNull);
    });

    test('un planning reçu après la déconnexion n’est pas rangé dans le téléphone, ni ses rappels programmés', () async {
      final repo = SlowRepository()..gate = Completer();
      final cache = MemoryOfflineCache();
      final reminders = RecordingReminderScheduler();
      final c = await containerWith(repo: repo, cache: cache, reminders: reminders);
      c.listen(agendaProvider(week()), (_, _) {});
      c.listen(offlineSyncProvider, (_, _) {});
      await pumpEventQueue();
      await c.read(authProvider.notifier).forget();
      repo.gate!.complete();
      await pumpEventQueue();
      expect(cache.data, isEmpty);
      expect(reminders.scheduled, isEmpty);
    });
  });

  group('Planning hors ligne', () {
    for (final code in ['timeout', 'unavailable']) {
      test('serveur trop lent ou en veille ($code) : le planning gardé s’affiche', () async {
        final repo = SlowRepository();
        final c = await containerWith(repo: repo);
        await c.read(offlineSyncProvider.future);
        repo.failure = ApiException(null, code, 'Le serveur met du temps à répondre.');
        final sub = c.listen(agendaProvider(week()).future, (_, _) {});
        expect((await sub.read()).cachedAt, isNotNull);
      });
    }

    test('hors des jours téléchargés : une erreur, jamais un planning vide', () async {
      final repo = SlowRepository();
      final c = await containerWith(repo: repo);
      await c.read(offlineSyncProvider.future);
      repo.failure = ApiException(null, 'offline', 'Impossible de joindre le serveur.');
      final later = c.listen(agendaProvider(week(60)).future, (_, _) {});
      await expectLater(later.read(), throwsA(isA<ApiException>()));
      final soon = c.listen(agendaProvider(week(7)).future, (_, _) {});
      expect((await soon.read()).cachedAt, isNotNull);
    });

    test('les périodes consultées il y a plus d’un mois quittent le téléphone', () async {
      final cache = MemoryOfflineCache();
      cache.data['agenda:ancien'] = (json: {}, at: DateTime.now().subtract(const Duration(days: 40)));
      final c = await containerWith(repo: SlowRepository(), cache: cache);
      await c.read(offlineSyncProvider.future);
      expect(cache.data.keys, unorderedEquals(['agenda:pack', 'day:today']));
    });
  });

  group('Écrans', () {
    testWidgets('ouvrir le clavier ne reconstruit pas tous les écrans', (tester) async {
      await pumpApp(tester);
      final before = Theme.of(tester.element(find.byType(NavigationBar)));
      var rebuilt = 0;
      debugOnRebuildDirtyWidget = (_, _) => rebuilt++;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      debugOnRebuildDirtyWidget = null;
      expect(identical(Theme.of(tester.element(find.byType(NavigationBar))), before), isTrue);
      expect(rebuilt, lessThan(200)); // 760 avant
    });

    testWidgets('sorties : un filtre choisi pendant le chargement est appliqué', (tester) async {
      final repo = SlowRepository();
      await pumpApp(tester, location: '/explore', repoOverride: repo);
      repo.gate = Completer();
      await tester.tap(find.byKey(const Key('tab-sorties')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Ce soir'));
      await tester.pump();
      expect(repo.cities.last, 'filtrées');
      repo.gate!.complete();
      await tester.pumpAndSettle();
      final title = (fixture('events')['items'] as List).first['title'] as String;
      expect(find.text(title), findsNothing); // la réponse tardive « toutes dates » ne revient pas
    });

    testWidgets('Copilot : une réponse tardive ne s’ajoute pas à une nouvelle conversation', (tester) async {
      final repo = SlowRepository()..gate = Completer();
      await pumpApp(tester, location: '/assistant', repoOverride: repo);
      await tester.enterText(find.byType(TextField).last, 'Un restaurant');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      expect(find.text('Un restaurant'), findsOneWidget);
      await tester.tap(find.byTooltip('Nouvelle conversation'));
      await tester.pump();
      repo.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Nouvelle conversation'), findsNothing); // toujours vide
    });

    testWidgets('quitter l’écran pendant une demande qui échoue ne provoque pas d’erreur', (tester) async {
      final repo = SlowRepository();
      final h = await pumpApp(tester, repoOverride: repo);
      repo
        ..gate = Completer()
        ..failure = ApiException(null, 'timeout', 'Trop lent');
      unawaited(h.router.push('/planner?q=Concert samedi soir'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Construction du plan…'), findsOneWidget);
      h.router.pop();
      await tester.pumpAndSettle();
      repo.gate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('les vignettes sont décodées à leur taille, la grande photo en entier', (tester) async {
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetDevicePixelRatio);
      Widget hero(double h) => MaterialApp(
            theme: buildTheme(brightness: Brightness.light, highContrast: false, reduceMotion: false),
            home: PlaceHero(category: 'BAR', photoUrl: 'https://exemple.invalid/photo.jpg', height: h),
          );
      await tester.pumpWidget(hero(64));
      expect(tester.widget<Image>(find.byType(Image)).image, isA<ResizeImage>().having((i) => i.width, 'largeur', 384));
      await tester.pumpWidget(hero(210));
      expect(tester.widget<Image>(find.byType(Image)).image, isA<NetworkImage>());
    });
  });
}

/// 401, puis la personne se déconnecte avant que le nouveau jeton n'arrive.
class _LogoutDuringRefresh extends ScriptedAdapter {
  _LogoutDuringRefresh(this.tokens) : super([401, (200, {'accessToken': 'nouveau', 'refreshToken': 'r2'}), (200, {'ok': true})]);
  final MemoryTokenStorage tokens;
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (options.path == '/auth/refresh') await tokens.clear();
    return super.fetch(options, requestStream, cancelFuture);
  }
}
