import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/app.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/core/auth/token_storage.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/router.dart';

/// Fixtures = réponses réelles capturées depuis l'API locale avec les données de démo.
Map<String, dynamic> fixture(String name) => jsonDecode(File('test/fixtures/$name.json').readAsStringSync()) as Map<String, dynamic>;

class FakeRepository extends Repository {
  FakeRepository() : super(Api(Dio()));
  final calls = <String>[];
  bool failHome = false;

  @override
  Future<HomeData> home() async {
    calls.add('home');
    if (failHome) throw ApiException(null, 'offline', 'Impossible de joindre le serveur.');
    return HomeData.fromJson(fixture('home'));
  }

  @override
  Future<List<PlaceSummary>> places(PlaceQuery q) async {
    calls.add('places:${q.toQuery()}');
    final items = (fixture('places')['items'] as List).map((e) => PlaceSummary.fromJson(e as Map<String, dynamic>)).toList();
    return q.matchMyNeeds ? items.where((p) => p.unmetCount == 0).toList() : items;
  }

  @override
  Future<({List<PlaceSummary> items, int total})> placesPage(PlaceQuery q, {int offset = 0, int limit = 30, ({double s, double w, double n, double e})? bounds}) async {
    if (bounds != null) calls.add('bounds:${bounds.s},${bounds.w},${bounds.n},${bounds.e}');
    calls.add('page:$offset:$limit');
    final all = await places(q);
    final end = (offset + limit).clamp(0, all.length);
    return (items: all.sublist(offset.clamp(0, all.length), end), total: all.length);
  }

  @override
  Future<EventPage> events({String? q, String? city, String? genre, DateTime? from, DateTime? to, int page = 1, int pageSize = 20}) async {
    calls.add('events:q=$q,city=$city,genre=$genre,page=$page');
    return EventPage.fromJson(fixture('events'));
  }

  @override
  Future<({List<String> cities, List<String> genres})> eventFacets() async {
    final r = fixture('event_facets');
    List<String> v(Object? l) => (l as List).map((e) => (e as Map)['value'] as String).toList();
    return (cities: v(r['cities']), genres: v(r['genres']));
  }

  @override
  Future<EventDetail> event(String id) async => EventDetail.fromJson(fixture('event_detail'));
  @override
  Future<List<EventSummary>> eventFavorites() async => [];
  @override
  Future<void> setEventFavorite(String id, bool fav) async => calls.add('eventFav:$id:$fav');
  @override
  Future<Plan> planForEvent(String eventId) async {
    calls.add('planForEvent:$eventId');
    return Plan.fromJson(fixture('plan'));
  }

  @override
  Future<Map<String, dynamic>> moveSource() async => fixture('move_source');
  @override
  Future<List<Map<String, dynamic>>> myObstacles() async => [];
  @override
  Future<List<TransitStop>> searchStops(String q) async => [];
  @override
  Future<List<SessionInfo>> sessions() async => (fixture('sessions')['items'] as List).map((e) => SessionInfo.fromJson(e as Map<String, dynamic>)).toList();
  @override
  Future<void> revokeOtherSessions() async => calls.add('revokeOthers');
  @override
  Future<List<ConversationInfo>> conversations() async => [];
  @override
  Future<void> deleteAllConversations() async => calls.add('deleteAllConversations');
  @override
  Future<List<Map<String, dynamic>>> moderationQueue(String kind) async => [];
  @override
  Future<Profile> updateProfile(Map<String, dynamic> patch) async {
    calls.add('updateProfile:${patch.keys.join(',')}${patch['sensitive'] is Map ? ':${(patch['sensitive'] as Map).keys.join(',')}' : ''}');
    return Profile.fromJson(fixture('profile'));
  }

  @override
  Future<PlaceDetail> place(String id) async => PlaceDetail.fromJson(fixture(id == 'real' ? 'place_detail_real' : 'place_detail'));
  @override
  Future<Plan> plan(String id) async => Plan.fromJson(fixture(id == 'travel' ? 'plan_travel' : 'plan'));
  @override
  Future<List<Plan>> plans() async => [Plan.fromJson(fixture('plan'))];
  @override
  Future<Plan> setChecklistItem(String planId, String itemId, bool done) async {
    calls.add('check:$itemId:$done');
    final j = fixture('plan');
    j['checklist'] = [for (final c in j['checklist'] as List) {...(c as Map<String, dynamic>), if (c['id'] == itemId) 'done': done}];
    return Plan.fromJson(j);
  }

  @override
  Future<Plan> confirmPlan(String id, {bool acknowledgeWarnings = false}) async {
    calls.add('confirm:$id${acknowledgeWarnings ? ':ack' : ''}');
    return Plan.fromJson({...fixture('plan'), 'status': 'CONFIRMED'});
  }

  @override
  Future<Profile> profile() async => Profile.fromJson(fixture('profile'));
  @override
  Future<CalendarRange> calendar(DateTime from, DateTime to) async => CalendarRange.fromJson(fixture('calendar'));
  @override
  Future<List<PlaceSummary>> favorites() async => [];
  Map<String, dynamic>? nextReply;

  @override
  Future<({String conversationId, ChatMessage reply, String engine, bool localOnly})> sendMessage(String message, {String? conversationId}) async {
    calls.add('chat:$message');
    final r = nextReply ?? fixture('assistant_places');
    nextReply = null;
    return (
      conversationId: r['conversationId'] as String,
      reply: ChatMessage.fromJson(r['reply'] as Map<String, dynamic>),
      engine: r['engine'] as String? ?? 'local',
      localOnly: ((r['privacy'] as Map?)?['localOnly'] as bool?) ?? false,
    );
  }
}

class Harness {
  final FakeRepository repo;
  final ProviderContainer container;
  Harness(this.repo, this.container);
  GoRouter get router => container.read(routerProvider);
}

/// Monte l'application complète (routeur, thème, réglages) avec un utilisateur connecté et un faux dépôt.
Future<Harness> pumpApp(
  WidgetTester tester, {
  String location = '/home',
  bool signedIn = true,
  Map<String, Object> prefs = const {},
  Brightness platformBrightness = Brightness.light,
  double textScale = 1.0,
  Size size = const Size(412, 915),
  bool serverUp = true,
  bool inviteRequired = false,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  final storage = MemoryTokenStorage();
  if (signedIn) await storage.write(access: 'a', refresh: 'r');
  final repo = FakeRepository();
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      sharedPrefsProvider.overrideWithValue(sp),
      tokenStorageProvider.overrideWithValue(storage),
      repositoryProvider.overrideWithValue(repo),
      serverWarmupProvider.overrideWith((ref) async => serverUp),
      authConfigProvider.overrideWith((ref) async => inviteRequired),
    ],
  );
  addTearDown(container.dispose);
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  tester.platformDispatcher.platformBrightnessTestValue = platformBrightness;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const UnlimitedApp()));
  await tester.pumpAndSettle();
  if (location != '/home' || !signedIn) {
    container.read(routerProvider).go(location);
    await tester.pumpAndSettle();
  }
  return Harness(repo, container);
}

/// Vérifie les recommandations d'accessibilité natives Android/iOS et WCAG fournies par Flutter.
Future<void> expectAccessibleScreen(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(textContrastGuideline));
}
