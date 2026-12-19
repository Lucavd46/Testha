import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_client.dart';
import 'models.dart';

/// Accès typé à l'API. Chaque écran passe par ces fournisseurs (Riverpod).
class Repository {
  final Api api;
  Repository(this.api);

  Future<HomeData> home() async => HomeData.fromJson(await api.get('/home') as Map<String, dynamic>);

  Future<List<PlaceSummary>> places(PlaceQuery q) async {
    final r = await api.get('/places', query: q.toQuery()) as Map<String, dynamic>;
    return (r['items'] as List).map((e) => PlaceSummary.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<PlaceDetail> place(String id) async => PlaceDetail.fromJson(await api.get('/places/$id') as Map<String, dynamic>);
  Future<void> setFavorite(String id, bool fav) => fav ? api.put('/favorites/$id') : api.delete('/favorites/$id');
  Future<List<PlaceSummary>> favorites() async =>
      ((await api.get('/favorites') as Map)['items'] as List).map((e) => PlaceSummary.fromJson(e as Map<String, dynamic>)).toList();
  Future<void> review(String placeId, {required int rating, int? accessibilityRating, String? comment}) =>
      api.put('/places/$placeId/review', {'rating': rating, 'accessibilityRating': accessibilityRating, 'comment': comment});
  Future<void> report(String placeId, String type, String? description) => api.post('/places/$placeId/reports', {'type': type, 'description': description});
  Future<String> contribute(String placeId, String key, String value) async =>
      ((await api.post('/places/$placeId/contributions', {'key': key, 'value': value})) as Map)['outcome'] as String;

  Future<CalendarRange> calendar(DateTime from, DateTime to) async => CalendarRange.fromJson(
      await api.get('/calendar', query: {'from': from.toUtc().toIso8601String(), 'to': to.toUtc().toIso8601String()}) as Map<String, dynamic>);
  Future<void> createEvent(Map<String, dynamic> body) => api.post('/calendar', body);
  Future<void> updateEvent(String id, Map<String, dynamic> body) => api.patch('/calendar/$id', body);
  Future<void> deleteEvent(String id) => api.delete('/calendar/$id');
  Future<void> applySlot(String id, DateTime s, DateTime e) =>
      api.post('/calendar/$id/apply-slot', {'startAt': s.toUtc().toIso8601String(), 'endAt': e.toUtc().toIso8601String()});

  Future<Plan> createPlan(String intent) async => Plan.fromJson(await api.post('/planner/plans', {'intent': intent}) as Map<String, dynamic>);
  Future<List<Plan>> plans() async =>
      ((await api.get('/planner/plans') as Map)['items'] as List).map((e) => Plan.fromJson(e as Map<String, dynamic>)).toList();
  Future<Plan> plan(String id) async => Plan.fromJson(await api.get('/planner/plans/$id') as Map<String, dynamic>);
  /// [acknowledgeWarnings] : l'utilisateur a lu les points à confirmer (exigé par l'API pour un plan « à confirmer »).
  Future<Plan> confirmPlan(String id, {bool acknowledgeWarnings = false}) async =>
      Plan.fromJson(await api.post('/planner/plans/$id/confirm', {'acknowledgeWarnings': acknowledgeWarnings}) as Map<String, dynamic>);
  Future<Plan> cancelPlan(String id) async => Plan.fromJson(await api.post('/planner/plans/$id/cancel') as Map<String, dynamic>);
  Future<Plan> setChecklistItem(String planId, String itemId, bool done) async =>
      Plan.fromJson(await api.put('/planner/plans/$planId/checklist/$itemId', {'done': done}) as Map<String, dynamic>);
  Future<Plan> replan(String id, String placeId) async =>
      Plan.fromJson(await api.post('/planner/plans/$id/replan', {'placeId': placeId}) as Map<String, dynamic>);

  Future<({String conversationId, ChatMessage reply, String engine, bool localOnly})> sendMessage(String message, {String? conversationId}) async {
    final r = await api.post('/assistant/messages', {'message': message, 'conversationId': ?conversationId}) as Map<String, dynamic>;
    return (
      conversationId: r['conversationId'] as String,
      reply: ChatMessage.fromJson(r['reply'] as Map<String, dynamic>),
      engine: r['engine'] as String? ?? 'local',
      // Conversation marquée sensible : plus jamais transmise à une IA externe.
      localOnly: ((r['privacy'] as Map?)?['localOnly'] as bool?) ?? false,
    );
  }

  // ── Phase 2 ──
  Future<({List<PlaceSummary> items, int total})> placesPage(PlaceQuery q, {int offset = 0, int limit = 30, ({double s, double w, double n, double e})? bounds}) async {
    final r = await api.get('/places', query: {
      ...q.toQuery(),
      'offset': '$offset',
      'limit': '$limit',
      if (bounds != null) ...{'minLat': '${bounds.s}', 'minLng': '${bounds.w}', 'maxLat': '${bounds.n}', 'maxLng': '${bounds.e}'},
    }) as Map<String, dynamic>;
    return (items: (r['items'] as List).map((e) => PlaceSummary.fromJson(e as Map<String, dynamic>)).toList(), total: (r['total'] as num).toInt());
  }

  Future<EventPage> events({String? q, String? city, String? genre, DateTime? from, DateTime? to, int page = 1, int pageSize = 20}) async =>
      EventPage.fromJson(await api.get('/events', query: {
        if (q != null && q.isNotEmpty) 'q': q,
        'city': ?city,
        'genre': ?genre,
        if (from != null) 'from': from.toUtc().toIso8601String(),
        if (to != null) 'to': to.toUtc().toIso8601String(),
        'page': '$page',
        'pageSize': '$pageSize',
      }) as Map<String, dynamic>);
  Future<({List<String> cities, List<String> genres})> eventFacets() async {
    final r = await api.get('/events/facets') as Map;
    List<String> v(Object? l) => (l as List).map((e) => (e as Map)['value'] as String).toList();
    return (cities: v(r['cities']), genres: v(r['genres']));
  }
  Future<EventDetail> event(String id) async => EventDetail.fromJson(await api.get('/events/$id') as Map<String, dynamic>);
  Future<List<EventSummary>> eventFavorites() async =>
      ((await api.get('/events/favorites') as Map)['items'] as List).map((e) => EventSummary.fromJson(e as Map<String, dynamic>)).toList();
  Future<void> setEventFavorite(String id, bool fav) => fav ? api.put('/events/$id/favorite') : api.delete('/events/$id/favorite');
  Future<Plan> planForEvent(String eventId) async => Plan.fromJson(await api.post('/planner/plans', {'cultureEventId': eventId}) as Map<String, dynamic>);

  Future<List<TransitStop>> searchStops(String q) async =>
      ((await api.get('/move/stops', query: {'q': q}) as Map)['items'] as List).map((e) => TransitStop.fromJson(e as Map<String, dynamic>)).toList();
  Future<Map<String, dynamic>> moveSource() async => (await api.get('/move/source') as Map).cast<String, dynamic>();
  Future<void> reportObstacle(Map<String, dynamic> body) => api.post('/move/obstacles', body);
  Future<List<Map<String, dynamic>>> myObstacles() async =>
      ((await api.get('/move/obstacles') as Map)['items'] as List).map((e) => (e as Map).cast<String, dynamic>()).where((o) => o['mine'] == true).toList();
  Future<void> resolveObstacle(String id) => api.post('/move/obstacles/$id/resolve');

  Future<List<SessionInfo>> sessions() async =>
      ((await api.get('/me/sessions') as Map)['items'] as List).map((e) => SessionInfo.fromJson(e as Map<String, dynamic>)).toList();
  Future<void> revokeSession(String id) => api.delete('/me/sessions/$id');
  Future<void> revokeOtherSessions() => api.post('/me/sessions/revoke-others');

  Future<List<ConversationInfo>> conversations() async =>
      ((await api.get('/assistant/conversations') as Map)['items'] as List).map((e) => ConversationInfo.fromJson(e as Map<String, dynamic>)).toList();
  Future<List<ChatMessage>> conversation(String id) async =>
      ((await api.get('/assistant/conversations/$id') as Map)['messages'] as List).map((e) => ChatMessage.fromJson(e as Map<String, dynamic>)).toList();
  Future<void> deleteConversation(String id) => api.delete('/assistant/conversations/$id');
  Future<void> deleteAllConversations() => api.delete('/assistant/conversations');

  Future<List<Map<String, dynamic>>> moderationQueue(String kind) async =>
      ((await api.get('/moderation/$kind') as Map)['items'] as List).map((e) => (e as Map).cast<String, dynamic>()).toList();
  Future<void> moderate(String kind, String id, bool approve, {String? note}) =>
      api.post('/moderation/$kind/$id/decision', {'decision': approve ? (kind == 'reports' ? 'resolve' : 'approve') : 'reject', if (note != null && note.isNotEmpty) 'note': note});

  Future<Profile> profile() async => Profile.fromJson(await api.get('/me/profile') as Map<String, dynamic>);
  Future<Profile> updateProfile(Map<String, dynamic> patch) async => Profile.fromJson(await api.patch('/me/profile', patch) as Map<String, dynamic>);
  Future<Profile> clearSensitive() async => Profile.fromJson(await api.delete('/me/profile/sensitive') as Map<String, dynamic>);
  Future<Map<String, dynamic>> exportData() async => (await api.get('/me/export') as Map).cast<String, dynamic>();
  Future<void> deleteAccount(String password) => api.delete('/me', {'password': password});
}

class PlaceQuery {
  final String? q;
  final String? city;
  final String? category;
  final bool matchMyNeeds;
  /// real | demo : les données réelles et fictives ne sont jamais mélangées dans une même liste.
  final String dataset;
  const PlaceQuery({this.q, this.city, this.category, this.matchMyNeeds = false, this.dataset = 'real'});

  Map<String, dynamic> toQuery() => {
        if (q != null && q!.isNotEmpty) 'q': q,
        if (city != null && city!.isNotEmpty) 'city': city,
        if (category != null) 'category': category,
        if (matchMyNeeds) 'matchMyNeeds': 'true',
        'dataset': dataset,
      };

  @override
  bool operator ==(Object other) => other is PlaceQuery && other.q == q && other.city == city && other.category == category && other.matchMyNeeds == matchMyNeeds && other.dataset == dataset;
  @override
  int get hashCode => Object.hash(q, city, category, matchMyNeeds, dataset);
}

final repositoryProvider = Provider<Repository>((ref) => Repository(ref.watch(apiProvider)));

final homeProvider = FutureProvider.autoDispose<HomeData>((ref) => ref.watch(repositoryProvider).home());
final placesProvider = FutureProvider.autoDispose.family<List<PlaceSummary>, PlaceQuery>((ref, q) => ref.watch(repositoryProvider).places(q));
final placeDetailProvider = FutureProvider.autoDispose.family<PlaceDetail, String>((ref, id) => ref.watch(repositoryProvider).place(id));
final favoritesProvider = FutureProvider.autoDispose<List<PlaceSummary>>((ref) => ref.watch(repositoryProvider).favorites());
final plansProvider = FutureProvider.autoDispose<List<Plan>>((ref) => ref.watch(repositoryProvider).plans());
final planProvider = FutureProvider.autoDispose.family<Plan, String>((ref, id) => ref.watch(repositoryProvider).plan(id));
final profileProvider = FutureProvider.autoDispose<Profile>((ref) => ref.watch(repositoryProvider).profile());
final calendarProvider = FutureProvider.autoDispose.family<CalendarRange, DateTime>((ref, weekStart) =>
    ref.watch(repositoryProvider).calendar(weekStart, weekStart.add(const Duration(days: 7))));

final eventDetailProvider = FutureProvider.autoDispose.family<EventDetail, String>((ref, id) => ref.watch(repositoryProvider).event(id));
final eventFavoritesProvider = FutureProvider.autoDispose<List<EventSummary>>((ref) => ref.watch(repositoryProvider).eventFavorites());
final eventFacetsProvider = FutureProvider.autoDispose<({List<String> cities, List<String> genres})>((ref) => ref.watch(repositoryProvider).eventFacets());
final sessionsProvider = FutureProvider.autoDispose<List<SessionInfo>>((ref) => ref.watch(repositoryProvider).sessions());
final moveSourceProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(repositoryProvider).moveSource());
final conversationsProvider = FutureProvider.autoDispose<List<ConversationInfo>>((ref) => ref.watch(repositoryProvider).conversations());
