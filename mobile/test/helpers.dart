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
  Future<PlaceDetail> place(String id) async => PlaceDetail.fromJson(fixture(id == 'real' ? 'place_detail_real' : 'place_detail'));
  @override
  Future<Plan> plan(String id) async => Plan.fromJson(fixture('plan'));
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
  @override
  Future<({String conversationId, ChatMessage reply})> sendMessage(String message, {String? conversationId}) async {
    calls.add('chat:$message');
    final r = fixture('assistant_places');
    return (conversationId: r['conversationId'] as String, reply: ChatMessage.fromJson(r['reply'] as Map<String, dynamic>));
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
