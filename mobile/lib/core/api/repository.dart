import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_client.dart';
import 'models.dart';
import 'field_reports.dart';
import 'ideas.dart';
import 'spontaneous.dart';
import 'trips.dart';
import 'costs.dart';
import 'homes.dart';
import '../launch/next_step.dart' show WidgetStep, widgetStepOf;
import '../../features/life/item_export.dart' show ItemExport, itemExportOf;
import 'lodgings.dart';
import 'requests.dart';
import 'accesses.dart';
import 'equipment.dart';
import 'phrases.dart';
import 'outing_check.dart';
import 'outing_intent.dart';
import 'outing_session.dart' show Replan;
import 'plan_edit.dart';
import 'plan_questions.dart';
import 'life_models.dart';
import 'group_meets.dart';
import 'common_slot.dart';
import 'help.dart';
import 'together_models.dart';
import 'pieces.dart';
import 'wave3_models.dart';
import 'account_models.dart';
export 'account_models.dart';
export 'life_models.dart';
export 'wave3_models.dart' hide Json;
export 'group_meets.dart';
export 'common_slot.dart';
export 'help.dart';
export 'together_models.dart';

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
  Future<ReportPreview> previewReport(String placeId, Map<String, dynamic> body) async => ReportPreview.fromJson((await api.post('/places/$placeId/reports/preview', body) as Map).cast());
  Future<void> reportPlace(String placeId, Map<String, dynamic> body) => api.post('/places/$placeId/reports', body);
  Future<void> denyReport(String id, {required bool denied}) => denied ? api.put('/places/reports/$id/denial', const <String, dynamic>{}) : api.delete('/places/reports/$id/denial');
  /// « C'est réglé », « Contester le refus ».
  Future<void> followReport(String id, String action) => api.post('/places/reports/$id/$action');
  Future<void> withdrawReport(String id) => api.delete('/places/reports/$id');
  Future<ReviewContext> reviewContext(String planId) async => ReviewContext.fromJson((await api.get('/outing-reviews/$planId') as Map).cast());
  Future<List<OutingReview>> outingReviews() async => [for (final r in (await api.get('/outing-reviews') as Map)['items'] as List) OutingReview.fromJson((r as Map).cast())];
  Future<void> saveOutingReview(String planId, Map<String, dynamic> body) => api.put('/outing-reviews/$planId', body);
  Future<void> skipOutingReview(String planId) => api.post('/outing-reviews/$planId/skip');
  Future<void> deleteOutingReview(String planId) => api.delete('/outing-reviews/$planId');
  Future<ReviewSettings> reviewSettings() async => ReviewSettings.fromJson((await api.get('/outing-reviews/settings') as Map).cast());
  Future<void> saveReviewSettings({bool? askReview, bool? marginConsent}) => api.put('/outing-reviews/settings', {'askReview': ?askReview, 'marginConsent': ?marginConsent});
  Future<void> acceptMargin(int minutes) => api.post('/outing-reviews/margin', {'minutes': minutes});
  Future<void> resetMargin() => api.delete('/outing-reviews/margin');
  Future<OutingTemplate> reuseOuting(String planId) async => OutingTemplate.fromJson((await api.get('/outing-templates/from-plan/$planId') as Map).cast());
  Future<List<OutingTemplate>> outingTemplates() async => [for (final t in (await api.get('/outing-templates') as Map)['items'] as List) OutingTemplate.fromJson((t as Map).cast())];
  Future<void> createOutingTemplate(String planId, String name) => api.post('/outing-templates', {'planId': planId, 'name': name});
  Future<void> renameOutingTemplate(String id, String name) => api.patch('/outing-templates/$id', {'name': name});
  Future<void> deleteOutingTemplate(String id) => api.delete('/outing-templates/$id');
  Future<String> contribute(String placeId, String key, String value) async =>
      ((await api.post('/places/$placeId/contributions', {'key': key, 'value': value})) as Map)['outcome'] as String;

  Future<CalendarRange> calendar(DateTime from, DateTime to) async => CalendarRange.fromJson(
      await api.get('/calendar', query: {'from': from.toUtc().toIso8601String(), 'to': to.toUtc().toIso8601String()}) as Map<String, dynamic>);
  Future<void> createEvent(Map<String, dynamic> body) => api.post('/calendar', body);
  Future<void> updateEvent(String id, Map<String, dynamic> body, {bool confirmPrescribed = false}) =>
      api.patch('/calendar/$id${confirmPrescribed ? '?confirm=prescribed' : ''}', body);
  Future<void> deleteEvent(String id, {bool confirmPrescribed = false}) => api.delete('/calendar/$id${confirmPrescribed ? '?confirm=prescribed' : ''}');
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

  /// « Un imprévu ? » : solutions tirées des données connues. Lecture seule.
  Future<PlanFallbacks> planFallbacks(String id, List<String> issues) async =>
      PlanFallbacks.fromJson(await api.post('/planner/plans/$id/fallbacks', {'issues': issues}) as Map<String, dynamic>);
  /// Choix explicite : crée un brouillon ; le plan d'origine ne change qu'à sa validation.
  Future<Plan> applyFallback(String id, List<String> issues, String solutionId) async =>
      Plan.fromJson(await api.post('/planner/plans/$id/fallbacks/apply', {'issues': issues, 'solutionId': solutionId}) as Map<String, dynamic>);

  /// « Modifier ce plan » : l'aperçu ne change ni le plan ni le planning ; seule [applyPlanEdit] écrit dans le brouillon.
  Future<PlanEditAnswer> planEdit(String id) async => PlanEditAnswer.fromJson(await api.get('/planner/plans/$id/edit') as Map<String, dynamic>);
  Future<PlanEditAnswer> addPlanEdit(String id, List<Map<String, dynamic>> ops, int revision) async =>
      PlanEditAnswer.fromJson(await api.post('/planner/plans/$id/edit', {'ops': ops, 'revision': revision}) as Map<String, dynamic>);
  /// Coche ou décoche des actions de l'aperçu (référence donnée par le serveur).
  Future<PlanEditAnswer> setPlanActions(String id, Map<String, bool> actions, int revision) async => PlanEditAnswer.fromJson(
      await api.post('/planner/plans/$id/edit/actions', {'revision': revision, 'actions': [for (final a in actions.entries) {'ref': a.key, 'on': a.value}]}) as Map<String, dynamic>);
  /// Écarte le message préparé pour le groupe. N'envoie et n'efface rien dans une discussion.
  Future<void> dropPlanMessage(String id) => api.delete('/planner/plans/$id/edit/message');
  Future<PlanEditAnswer> undoPlanEdit(String id, int revision) async => PlanEditAnswer.fromJson(await api.post('/planner/plans/$id/edit/undo', {'revision': revision}) as Map<String, dynamic>);
  Future<PlanEditAnswer> rebasePlanEdit(String id) async => PlanEditAnswer.fromJson(await api.post('/planner/plans/$id/edit/rebase') as Map<String, dynamic>);
  /// Rejouable sans doublon : même [editId] et même [previewId], même résultat.
  Future<({Plan plan, int friends, PendingMessage? message})> applyPlanEdit(String id, String editId, String previewId) async {
    final r = await api.post('/planner/plans/$id/edit/apply', {'editId': editId, 'previewId': previewId}) as Map<String, dynamic>;
    return (plan: Plan.fromJson((r['plan'] as Map).cast()), friends: r['friends'] as int, message: r['message'] == null ? null : PendingMessage.fromJson((r['message'] as Map).cast()));
  }
  Future<void> discardPlanEdit(String id) => api.delete('/planner/plans/$id/edit');

  /// « Que demander au lieu ? » et notes privées de ce plan.
  Future<PlanQuestions> planQuestions(String id) async => PlanQuestions.fromJson(await api.get('/planner/plans/$id/questions') as Map<String, dynamic>);
  Future<void> addPlanAnswer(String id, Map<String, dynamic> body) => api.post('/planner/plans/$id/answers', body);
  Future<void> updatePlanAnswer(String id, String answerId, Map<String, dynamic> body) => api.put('/planner/plans/$id/answers/$answerId', body);
  Future<void> deletePlanAnswer(String id, String answerId) => api.delete('/planner/plans/$id/answers/$answerId');

  /// Mode « En sortie » : JSON gardé tel quel, pour la consultation sans réseau.
  Future<Map<String, dynamic>?> currentOutingJson() async => ((await api.get('/outing-sessions/current') as Map)['session'] as Map?)?.cast<String, dynamic>();
  Future<Map<String, dynamic>> startOutingJson(String planId) async => await api.post('/outing-sessions', {'planId': planId}) as Map<String, dynamic>;
  Future<Map<String, dynamic>> setOutingStepJson(String id, int step, int version) async => await api.put('/outing-sessions/$id/step', {'step': step, 'version': version}) as Map<String, dynamic>;
  Future<Replan> replanOuting(String id, Map<String, dynamic> body) async => Replan.fromJson(await api.post('/outing-sessions/$id/replan', body) as Map<String, dynamic>);
  Future<Map<String, dynamic>> applyOutingJson(String id, String proposalId, int version) async => await api.post('/outing-sessions/$id/apply', {'proposalId': proposalId, 'version': version}) as Map<String, dynamic>;
  Future<Map<String, dynamic>> restoreOutingJson(String id, int number, int version) async => await api.post('/outing-sessions/$id/restore', {'number': number, 'version': version}) as Map<String, dynamic>;
  Future<Map<String, dynamic>> setOutingRemindersJson(String id, bool on) async => await api.put('/outing-sessions/$id/reminders', {'on': on}) as Map<String, dynamic>;
  Future<Map<String, dynamic>> endOutingJson(String id) async => await api.post('/outing-sessions/$id/end') as Map<String, dynamic>;

  /// Idées de sortie : lecture seule. Prix et raisons d'écart sont des notes privées.
  Future<IdeasResult> searchIdeas(Map<String, dynamic> body) async => IdeasResult.fromJson(await api.post('/ideas/search', body) as Map<String, dynamic>);
  Future<Spontaneous> spontaneous(Map<String, dynamic> body) async => Spontaneous.fromJson(await api.post('/ideas/spontaneous', body) as Map<String, dynamic>);
  Future<Accesses> accesses(AccessQuery q) async => Accesses.fromJson(await _json(api.get(Uri(path: '/accesses/${q.placeId}', queryParameters: {'planId': ?q.planId, 'date': ?q.date, 'out': ?q.out, 'back': ?q.back}).toString())));
  Future<void> changeAccess(String placeId, int version, Map<String, dynamic> change) => api.post('/accesses/$placeId/changes', {'version': version, 'change': change});
  Future<SavedPhrases> phrases() async => savedPhrases(await _json(api.get('/phrases')));
  Future<SavedPhrases> savePhrases(int version, PhraseBoard b) async => savedPhrases(await _json(api.put('/phrases', {'version': version, ...b.toJson()})));
  Future<Equipment> equipment() async => Equipment.fromJson(await _json(api.get('/equipment')));
  Future<void> changeEquipment(int version, Map<String, dynamic> change) => api.post('/equipment/changes', {'version': version, 'change': change});
  Future<EquipmentPreview> equipmentPreview(String id) async => EquipmentPreview.fromJson(await _json(api.get('/equipment/preview?id=$id')));
  Future<void> useEquipment(EquipmentPreview p) => api.post('/equipment/switch', {'version': p.version, 'id': p.id, 'token': p.token});
  Future<OutingPrep> outingPrep(String planId) async => OutingPrep.fromJson(await _json(api.get('/equipment/outings/$planId')));
  /// Brut : gardé tel quel sur le téléphone, pour être lisible sans réseau.
  Future<Map<String, dynamic>> breakdownJson(String? planId) => _json(api.get(Uri(path: '/equipment/breakdown', queryParameters: planId == null ? null : {'planId': planId}).toString()));
  Future<List<RequestBrief>> requests() async => [for (final i in (await api.get('/requests') as Map)['items'] as List) RequestBrief.fromJson((i as Map).cast())];
  Future<RequestFile> createRequest(Map<String, dynamic> body) async => RequestFile.fromJson(await _json(api.post('/requests', body)));
  Future<RequestFile> request(String id) async => RequestFile.fromJson(await _json(api.get('/requests/$id')));

  /// Aperçu seulement : le serveur ne garde pas le texte.
  Future<ReplyReading> readReply(String id, String text) async => ReplyReading.fromJson(await _json(api.post('/requests/$id/read', {'text': text})));
  Future<RequestFile> changeRequest(String id, int version, Map<String, dynamic> change) async => RequestFile.fromJson(await _json(api.post('/requests/$id/changes', {'version': version, 'change': change})));
  Future<void> deleteRequest(String id) => api.delete('/requests/$id');
  /// Telle que reçue : gardée sur le téléphone pour retrouver une visite sans réseau.
  Future<Map<String, dynamic>> homesJson(int? maxCents) => _json(api.get('/homes${maxCents == null ? '' : '?maxCents=$maxCents'}'));
  Future<HomeSearch> homeSearch() async => HomeSearch.fromJson(await _json(api.get('/homes/search')));
  Future<void> changeHomeSearch(int version, Map<String, dynamic> change) => api.post('/homes/search/changes', {'version': version, 'change': change});
  /// Annonce collée : propositions à confirmer, rien n'est enregistré.
  Future<List<AdFound>> readAd(String text) async => adFoundOf((await _json(api.post('/homes/read', {'text': text})))['found']);
  Future<String> createHome(Map<String, dynamic> body) async => (await _json(api.post('/homes', body)))['id'] as String;
  /// Telle que reçue : gardée sur le téléphone pour visiter sans réseau.
  Future<Map<String, dynamic>> homeJson(String id) => _json(api.get('/homes/$id'));
  Future<void> changeHome(String id, int version, Map<String, dynamic> change) => api.post('/homes/$id/changes', {'version': version, 'change': change});
  Future<Map<String, dynamic>> sendHomeVisit(String id, Map<String, dynamic> body) => _json(api.post('/homes/$id/visits', body));
  Future<void> deleteHome(String id) => api.delete('/homes/$id');
  Future<List<LodgingBrief>> lodgings() async => [for (final i in (await api.get('/lodgings') as Map)['items'] as List) LodgingBrief.fromJson((i as Map).cast())];
  Future<Lodging> createLodging(Map<String, dynamic> body) async => Lodging.fromJson(await _json(api.post('/lodgings', body)));
  Future<Lodging> lodging(String id) async => Lodging.fromJson(await _json(api.get('/lodgings/$id')));
  Future<Lodging> changeLodging(String id, int version, Map<String, dynamic> change) async => Lodging.fromJson(await _json(api.post('/lodgings/$id/changes', {'version': version, 'change': change})));
  Future<void> deleteLodging(String id) => api.delete('/lodgings/$id');
  Future<List<TripBrief>> trips() async => [for (final i in (await api.get('/trips') as Map)['items'] as List) TripBrief.fromJson((i as Map).cast())];
  Future<Trip> createTrip(Map<String, dynamic> body) async => Trip.fromJson(await _json(api.post('/trips', body)));
  Future<Trip> trip(String id) async => Trip.fromJson(await _json(api.get('/trips/$id')));
  Future<void> deleteTrip(String id) => api.delete('/trips/$id');
  /// Aperçu sans rien enregistrer, ou enregistrement avec [apply]. [acknowledge] : les problèmes ont été lus.
  Future<TripChange> changeTrip(String id, int version, Map<String, dynamic> change, {bool apply = false, bool acknowledge = false}) async =>
      TripChange.fromJson(await _json(api.post('/trips/$id/changes', {'version': version, 'change': change, 'apply': apply, 'acknowledge': acknowledge})));
  Future<Map<String, dynamic>> tripDossierJson(String id) => _json(api.get('/trips/$id/dossier'));
  Future<TripSummary> tripSummary(String id, {bool address = false, bool contact = false, bool assist = false}) async =>
      TripSummary.fromJson(await _json(api.get('/trips/$id/summary', query: {'address': address ? '1' : '0', 'contact': contact ? '1' : '0', 'assist': assist ? '1' : '0'})));
  Future<LateArrival> lateArrival(String id, String itemId) async => LateArrival.fromJson(await _json(api.get('/trips/$id/late-arrival/$itemId')));
  Future<void> addTripDocument(String id, {required String name, required List<int> bytes, String? itemId}) => api.post('/trips/$id/documents', {'name': name, 'data': base64Encode(bytes), 'itemId': itemId});
  Future<List<int>> tripDocument(String id, String docId) async => base64Decode((await _json(api.get('/trips/$id/documents/$docId')))['data'] as String);
  Future<void> deleteTripDocument(String id, String docId) => api.delete('/trips/$id/documents/$docId');
  Future<IdeaSettings> ideaSettings() async => IdeaSettings.fromJson(await api.get('/ideas/settings') as Map<String, dynamic>);
  Future<void> saveIdeaSettings(IdeaSettings s) => api.put('/ideas/settings', s.toJson());
  Future<void> setIdeaCosts(String key, String title, Map<String, int?> costs) => api.put('/ideas/costs', {'key': key, 'title': title, 'costs': costs});
  Future<List<DismissedIdea>> dismissedIdeas() async => [for (final i in (await api.get('/ideas/dismissed') as Map)['items'] as List) DismissedIdea.fromJson((i as Map).cast())];
  Future<void> dismissIdea(String key, String title, String reason) => api.put('/ideas/dismissed', {'key': key, 'title': title, 'reason': reason});
  Future<void> restoreIdea(String key) => api.delete('/ideas/dismissed/$key');

  /// « Préparer une sortie » : comprend l'envie et propose trois choix au plus. Lecture seule.
  Future<OutingIntent> outingIntent(Map<String, Object?> body) async => OutingIntent.fromJson(await api.post('/planner/outing-intents', body) as Map<String, dynamic>);
  /// « Vérifier ma sortie » : lecture seule.
  Future<OutingCheck> checkOuting(Map<String, dynamic> body) async => OutingCheck.fromJson(await api.post('/planner/outing-checks', body) as Map<String, dynamic>);
  /// Garde la proposition choisie dans un brouillon.
  Future<Plan> saveOuting(Map<String, dynamic> body) async => Plan.fromJson(await api.post('/planner/outing-checks/save', body) as Map<String, dynamic>);

  Future<({String conversationId, ChatMessage reply, String engine, bool localOnly})> sendMessage(String message, {String? conversationId, String? planId}) async {
    final r = await api.post('/assistant/messages', {'message': message, 'conversationId': ?conversationId, 'planId': ?planId}) as Map<String, dynamic>;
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
  /// Relecture d'un refus contesté : maintenir, ou remettre en ligne.
  Future<void> reviewRefusal(String id, {required bool restore}) => api.post('/moderation/reports/$id/decision', {'decision': restore ? 'restore' : 'reject'});
  Future<void> moderate(String kind, String id, bool approve, {String? note}) =>
      api.post('/moderation/$kind/$id/decision', {'decision': approve ? (kind == 'reports' ? 'resolve' : 'approve') : 'reject', if (note != null && note.isNotEmpty) 'note': note});

  // ── Phase 3 : Freedom Life ──
  Future<Map<String, dynamic>> agendaJson(DateTime from, DateTime to) async =>
      (await api.get('/life/agenda', query: {'from': from.toUtc().toIso8601String(), 'to': to.toUtc().toIso8601String()}) as Map).cast<String, dynamic>();
  Future<Map<String, dynamic>> dayJson({String? date}) async => (await api.get('/life/day', query: {'date': ?date}) as Map).cast<String, dynamic>();
  Future<({String timeZone, bool lockScreenDetails, List<ReminderInfo> items})> reminders(DateTime from, DateTime to) async {
    final r = (await api.get('/life/reminders', query: {'from': from.toUtc().toIso8601String(), 'to': to.toUtc().toIso8601String()}) as Map).cast<String, dynamic>();
    return (
      timeZone: r['timeZone'] as String? ?? 'Europe/Paris',
      lockScreenDetails: r['lockScreenDetails'] as bool? ?? false,
      items: (r['reminders'] as List).map((e) => ReminderInfo.fromJson((e as Map).cast<String, dynamic>())).toList(),
    );
  }
  Future<void> resolveConflict(LifeResolution r) => api.post('/life/resolve', {'target': r.target, 'startAt': r.startAt.toUtc().toIso8601String(), 'endAt': r.endAt.toUtc().toIso8601String()});
  Future<List<LifeRoutine>> routines() async =>
      ((await api.get('/life/routines') as Map)['items'] as List).map((e) => LifeRoutine.fromJson((e as Map).cast<String, dynamic>())).toList();
  Future<void> saveRoutine(Map<String, dynamic> body, {String? id, bool confirmPrescribed = false}) => id == null
      ? api.post('/life/routines', body)
      : api.patch('/life/routines/$id${confirmPrescribed ? '?confirm=prescribed' : ''}', body);
  Future<void> deleteRoutine(String id, {bool confirmPrescribed = false}) => api.delete('/life/routines/$id${confirmPrescribed ? '?confirm=prescribed' : ''}');
  Future<void> skipOccurrence(String routineId, String date, {bool confirmPrescribed = false}) =>
      api.put('/life/routines/$routineId/exceptions/$date${confirmPrescribed ? '?confirm=prescribed' : ''}', {'kind': 'SKIP'});
  Future<void> restoreOccurrence(String routineId, String date) => api.delete('/life/routines/$routineId/exceptions/$date');
  Future<List<HelperPerson>> helpers() async =>
      ((await api.get('/life/helpers') as Map)['items'] as List).map((e) => HelperPerson.fromJson((e as Map).cast<String, dynamic>())).toList();
  Future<void> saveHelper(Map<String, dynamic> body, {String? id}) => id == null ? api.post('/life/helpers', body) : api.patch('/life/helpers/$id', body);
  Future<void> deleteHelper(String id) => api.delete('/life/helpers/$id');
  Future<void> addAbsence(String helperId, DateTime startAt, DateTime endAt, String? note) =>
      api.post('/life/helpers/$helperId/absences', {'startAt': startAt.toUtc().toIso8601String(), 'endAt': endAt.toUtc().toIso8601String(), 'note': note});
  Future<void> deleteAbsence(String helperId, String absenceId) => api.delete('/life/helpers/$helperId/absences/$absenceId');
  // ── Aide humaine (F16) ──
  Future<Map<String, dynamic>> helpJson() => _json(api.get('/life/help'));
  Future<Map<String, dynamic>> helpNeedJson(String id) => _json(api.get('/life/help/$id'));
  Future<Map<String, dynamic>> saveHelpJson(Map<String, dynamic> body, {String? id}) => _json(id == null ? api.post('/life/help', body) : api.put('/life/help/$id', body));
  Future<Map<String, dynamic>> changeHelpDayJson(String id, String date, Map<String, dynamic>? body) => _json(body == null ? api.delete('/life/help/$id/days/$date') : api.put('/life/help/$id/days/$date', body));
  Future<Map<String, dynamic>> previewHelpAskJson(Map<String, dynamic> body) => _json(api.post('/together/help/asks/preview', body));
  Future<Map<String, dynamic>> receivedHelpJson() => _json(api.get('/together/help/received'));
  Future<Map<String, dynamic>> receivedHelpOneJson(String id) => _json(api.get('/together/help/received/$id'));
  Future<Map<String, dynamic>> answerHelpJson(String id, Map<String, dynamic> body) => _json(api.post('/together/help/received/$id/answer', body));
  Future<HelpOverview> help() async => HelpOverview.fromJson(await helpJson());
  Future<HelpNeed> helpNeed(String id) async => HelpNeed.fromJson(await helpNeedJson(id));
  Future<HelpNeed> saveHelp(Map<String, dynamic> body, {String? id}) async => HelpNeed.fromJson(await saveHelpJson(body, id: id));
  Future<void> deleteHelp(String id) => api.delete('/life/help/$id');
  /// Une seule date change ; [body] nul : retour à l'horaire habituel.
  Future<HelpNeed> changeHelpDay(String id, String date, Map<String, dynamic>? body) async => HelpNeed.fromJson(await changeHelpDayJson(id, date, body));
  Future<({String to, ReceivedHelp ask})> previewHelpAsk(Map<String, dynamic> body) async {
    final j = await previewHelpAskJson(body);
    return (to: j['to'] as String, ask: ReceivedHelp.fromJson((j['ask'] as Map).cast<String, dynamic>()));
  }
  Future<void> sendHelpAsk(Map<String, dynamic> body) => api.post('/together/help/asks', body);
  Future<void> decideHelp(String askId, bool accept) => api.post('/together/help/asks/$askId/decision', {'accept': accept});
  Future<void> revokeHelp(String askId) => api.delete('/together/help/asks/$askId');
  Future<List<ReceivedHelp>> receivedHelp() async => [for (final r in (await receivedHelpJson())['items'] as List) ReceivedHelp.fromJson((r as Map).cast<String, dynamic>())];
  Future<ReceivedHelp> receivedHelpOne(String id) async => ReceivedHelp.fromJson(await receivedHelpOneJson(id));
  Future<ReceivedHelp> answerHelp(String id, Map<String, dynamic> body) async => ReceivedHelp.fromJson(await answerHelpJson(id, body));

  Future<List<ShareInfo>> lifeShares() async =>
      ((await api.get('/life/shares') as Map)['items'] as List).map((e) => ShareInfo.fromJson((e as Map).cast<String, dynamic>())).toList();
  Future<CreatedShare> createLifeShare(Map<String, dynamic> body) async => CreatedShare.fromJson((await api.post('/life/shares', body) as Map).cast<String, dynamic>());
  Future<void> revokeLifeShare(String id) => api.delete('/life/shares/$id');
  Future<Map<String, dynamic>> importIcs(String ics, {required bool dryRun}) async =>
      (await api.post('/life/import/ics', {'ics': ics, 'dryRun': dryRun}) as Map).cast<String, dynamic>();
  Future<List<WidgetStep>> nextSteps() async => [for (final s in (await _json(api.get('/life/next-steps')))['items'] as List) widgetStepOf((s as Map).cast())];
  /// [detail] : busy, title ou place. Rien n'est enregistré ni envoyé.
  Future<ItemExport> exportItem(String id, DateTime startAt, String detail) async =>
      itemExportOf(await _json(api.post('/life/export/item', {'id': id, 'startAt': startAt.toUtc().toIso8601String(), 'detail': detail})));
  Future<String> exportIcs({int days = 31, String detail = 'titles'}) async => (await api.get('/life/export.ics', query: {'days': '$days', 'detail': detail})).toString();

  // ── Phase 3 : Freedom Pass ──
  Future<PassData> pass() async => PassData.fromJson((await api.get('/pass') as Map).cast<String, dynamic>());
  Future<PassData> savePass(PassContent c) async => PassData.fromJson((await api.put('/pass', c.toJson()) as Map).cast<String, dynamic>());
  Future<void> deletePass() => api.delete('/pass');
  Future<Map<String, dynamic>> passSuggestions() async => (await api.get('/pass/suggestions') as Map).cast<String, dynamic>();
  Future<PassPreview> passPreview(List<String> sections) async => PassPreview.fromJson((await api.post('/pass/preview', {'sections': sections}) as Map).cast<String, dynamic>());
  Future<CreatedShare> createPassShare(List<String> sections, {required int minutes, String? label, bool acknowledgeSensitive = false}) async => CreatedShare.fromJson(
      (await api.post('/pass/shares', {'sections': sections, 'expiresInMinutes': minutes, 'label': label, 'acknowledgeSensitive': acknowledgeSensitive}) as Map).cast<String, dynamic>());
  Future<List<ShareInfo>> passShares() async =>
      ((await api.get('/pass/shares') as Map)['items'] as List).map((e) => ShareInfo.fromJson((e as Map).cast<String, dynamic>())).toList();
  Future<void> revokePassShare(String id) => api.delete('/pass/shares/$id');

  // ── Freedom Together ──
  Future<TogetherDashboard> together() async => TogetherDashboard.fromJson((await api.get('/together') as Map).cast<String, dynamic>());
  Future<void> saveTogether(String alias, List<String> interests, bool discoverable, {({int year, int month})? birth, String? rulesVersion}) =>
      api.put('/together/me', {
        'alias': alias, 'interests': interests, 'discoverable': discoverable, 'acceptPublicProfile': true,
        if (birth != null) 'birth': {'year': birth.year, 'month': birth.month},
        'acceptRules': ?rulesVersion,
      });
  Future<CommunityRules> communityRules() async => CommunityRules.fromJson((await api.get('/together/rules') as Map).cast<String, dynamic>());
  Future<List<TogetherSanction>> togetherSanctions() async =>
      ((await api.get('/together/sanctions') as Map)['items'] as List).map((v) => TogetherSanction.fromJson((v as Map).cast<String, dynamic>())).toList();
  Future<void> acknowledgeSanction(String id) => api.post('/together/sanctions/$id/acknowledge');
  Future<void> appealSanction(String id, String message) => api.post('/together/sanctions/$id/appeal', {'message': message});
  /// [decision] : warn, restrict, suspend, remove ou reject.
  Future<void> decideTogetherReport(String id, String decision, {int? days, String? explanation, String? note}) =>
      api.post('/moderation/together/$id/decision', {'decision': decision, 'days': ?days, 'explanation': ?explanation, 'note': ?note});
  Future<void> decideAppeal(String id, bool overturn, String reply) => api.post('/moderation/appeals/$id/decision', {'decision': overturn ? 'overturn' : 'uphold', 'reply': reply});
  // Espace de modération (vague 7).
  Future<Map<String, dynamic>> moderationOverview() async => (await api.get('/moderation/overview') as Map).cast<String, dynamic>();
  Future<Map<String, dynamic>> moderationReport(String id) async => (await api.get('/moderation/together/$id') as Map).cast<String, dynamic>();
  Future<void> claimReport(String id) => api.post('/moderation/together/$id/claim');
  Future<void> releaseReport(String id) => api.delete('/moderation/together/$id/claim');
  /// [filter] : all, measures, dismissals, appeals, lifts ou active. [before] : valeur « next » de la page précédente.
  Future<({List<Map<String, dynamic>> items, String? next})> moderationHistory(String filter, {String? before}) async {
    final r = await api.get('/moderation/history', query: {'filter': filter, 'before': ?before}) as Map;
    return (items: (r['items'] as List).map((e) => (e as Map).cast<String, dynamic>()).toList(), next: r['next'] as String?);
  }
  Future<void> liftSanction(String id, String reason) => api.post('/moderation/sanctions/$id/lift', {'reason': reason});
  Future<void> leaveTogether() => api.delete('/together/me');
  Future<TogetherDirectory> discoverTogether({String q = '', String? interest, int offset = 0}) async =>
      TogetherDirectory.fromJson((await api.get('/together/discover', query: {'q': q, 'interest': ?interest, 'offset': offset}) as Map).cast<String, dynamic>());
  Future<void> inviteTogether(String profileId) => api.post('/together/invitations', {'profileId': profileId});
  Future<void> acceptTogether(String id) => api.post('/together/connections/$id/accept');
  Future<void> removeTogether(String id) => api.delete('/together/connections/$id');
  Future<void> blockTogether(String profileId) => api.put('/together/blocks', {'profileId': profileId});
  Future<void> unblockTogether(String id) => api.delete('/together/blocks/$id');
  Future<void> reportTogether(String profileId, String reason) => api.post('/together/reports', {'profileId': profileId, 'reason': reason});

  Future<TogetherThread> threadTogether(String id, {String? before}) async =>
      TogetherThread.fromJson((await api.get('/together/connections/$id/thread', query: {'before': ?before}) as Map).cast<String, dynamic>());
  Future<void> sendTogetherMessage(String id, String clientId, String content) =>
      api.post('/together/connections/$id/messages', {'clientId': clientId, 'content': content});
  Future<void> deleteTogetherMessage(String id, String messageId) =>
      api.delete('/together/connections/$id/messages/$messageId');
  Future<void> reportTogetherMessage(String id, String messageId, String reason) =>
      api.post('/together/connections/$id/messages/$messageId/report', {'reason': reason, 'shareMessage': true});
  Future<void> proposeTogetherOuting(String id, String clientId, String title, String location, DateTime startAt) =>
      api.post('/together/connections/$id/outings', {'clientId': clientId, 'title': title, 'location': location, 'startAt': startAt.toUtc().toIso8601String()});
  Future<void> decideTogetherOuting(String id, String outingId, String decision) =>
      api.post('/together/connections/$id/outings/$outingId/decision', {'decision': decision});
  Future<void> deleteTogetherOuting(String id, String outingId) =>
      api.delete('/together/connections/$id/outings/$outingId');

  Future<List<TogetherGroup>> togetherGroups() async =>
      ((await api.get('/together/groups') as Map)['items'] as List).map((v) => TogetherGroup.fromJson((v as Map).cast<String, dynamic>())).toList();
  Future<TogetherGroup> togetherGroup(String id) async =>
      TogetherGroup.fromJson((await api.get('/together/groups/$id') as Map).cast<String, dynamic>());
  Future<String> createTogetherGroup(String clientId, String name) async =>
      (await api.post('/together/groups', {'clientId': clientId, 'name': name}) as Map)['id'] as String;
  Future<void> inviteTogetherGroup(String id, String profileId) => api.post('/together/groups/$id/invitations', {'profileId': profileId});
  Future<void> acceptTogetherGroup(String id) => api.post('/together/groups/$id/accept');
  Future<void> leaveTogetherGroup(String id) => api.delete('/together/groups/$id/membership');
  Future<void> removeTogetherGroupMember(String id, String memberId) => api.delete('/together/groups/$id/members/$memberId');
  Future<void> deleteTogetherGroup(String id) => api.delete('/together/groups/$id');
  Future<void> proposeTogetherGroupOuting(String id, String clientId, String title, String location, DateTime startAt, {String? placeId}) =>
      api.post('/together/groups/$id/outings', {'clientId': clientId, 'title': title, 'location': location, 'startAt': startAt.toUtc().toIso8601String(), 'placeId': ?placeId});
  Future<void> rsvpTogetherGroup(String id, String outingId, String decision) =>
      api.put('/together/groups/$id/outings/$outingId/rsvp', {'decision': decision});
  Future<void> cancelTogetherGroupOuting(String id, String outingId) => api.post('/together/groups/$id/outings/$outingId/cancel');
  Future<void> deleteTogetherGroupOuting(String id, String outingId) => api.delete('/together/groups/$id/outings/$outingId');

  // ── Freedom Together V4 : vie du groupe ──
  Future<void> readTogetherThread(String id, String messageId) => api.post('/together/connections/$id/read', {'messageId': messageId});
  Future<({List<TogetherGroupMessage> items, String? next})> togetherGroupMessages(String id, {String? before}) async {
    final j = (await api.get('/together/groups/$id/messages', query: {'before': ?before}) as Map).cast<String, dynamic>();
    return (items: (j['messages'] as List).map((v) => TogetherGroupMessage.fromJson((v as Map).cast<String, dynamic>())).toList(), next: j['nextCursor'] as String?);
  }

  Future<void> sendTogetherGroupMessage(String id, String clientId, String content) => api.post('/together/groups/$id/messages', {'clientId': clientId, 'content': content});
  Future<void> readTogetherGroup(String id, String messageId) => api.post('/together/groups/$id/read', {'messageId': messageId});
  Future<void> deleteTogetherGroupMessage(String id, String messageId) => api.delete('/together/groups/$id/messages/$messageId');
  Future<void> reportTogetherGroupMessage(String id, String messageId, String reason) =>
      api.post('/together/groups/$id/messages/$messageId/report', {'reason': reason, 'shareMessage': true});

  // ── F11 : créneaux à plusieurs, rôles et liens. Réponses brutes, lues par les modèles ci-dessous. ──
  Future<Map<String, dynamic>> _json(Future<dynamic> reply) async => (await reply as Map).cast<String, dynamic>();
  Future<Map<String, dynamic>> meetsJson(String g) => _json(api.get('/together/groups/$g/meets'));
  Future<Map<String, dynamic>> meetJson(String g, String id) => _json(api.get('/together/groups/$g/meets/$id'));
  Future<Map<String, dynamic>> previewMeetJson(String g, Map<String, dynamic> body) => _json(api.post('/together/groups/$g/meets/preview', body));
  Future<Map<String, dynamic>> feasibilityJson(String g, String id) => _json(api.post('/together/groups/$g/meets/$id/feasibility', const <String, dynamic>{}));
  Future<Map<String, dynamic>> alternativesJson(String g, String id, String optionId) => _json(api.post('/together/groups/$g/meets/$id/alternatives', {'optionId': optionId}));
  Future<List<GroupMeet>> meets(String g) async => [for (final m in (await meetsJson(g))['items'] as List) GroupMeet.fromJson((m as Map).cast<String, dynamic>())];
  Future<GroupMeet> meet(String g, String id) async => GroupMeet.fromJson(await meetJson(g, id));
  Future<MeetPreview> previewMeet(String g, String title, List<MeetSlot> slots) async => meetPreview(await previewMeetJson(g, {'title': title, 'options': [for (final s in slots) s.toJson()]}));
  Future<String> createMeet(String g, String clientId, String title, List<MeetSlot> slots, {String? planId}) async =>
      (await _json(api.post('/together/groups/$g/meets', {'clientId': clientId, 'title': title, 'options': [for (final s in slots) s.toJson()], 'planId': ?planId})))['id'] as String;
  // ── F17 : créneau commun à partir des heures libres de chacun ──
  Future<Map<String, dynamic>> consultsJson(String g) => _json(api.get('/together/groups/$g/consults'));
  Future<Map<String, dynamic>> consultJson(String g, String id) => _json(api.get('/together/groups/$g/consults/$id'));
  Future<List<Consult>> consults(String g) async => [for (final c in (await consultsJson(g))['items'] as List) Consult.fromJson((c as Map).cast<String, dynamic>())];
  Future<Consult> consult(String g, String id) async => Consult.fromJson(await consultJson(g, id));
  Future<String> createConsult(String g, Map<String, dynamic> body) async => (await _json(api.post('/together/groups/$g/consults', body)))['id'] as String;
  Future<void> answerConsult(String g, String id, Map<String, dynamic> body) => api.put('/together/groups/$g/consults/$id/answer', body);
  Future<void> withdrawConsultAnswer(String g, String id) => api.delete('/together/groups/$g/consults/$id/answer');
  Future<void> setConsultGuests(String g, String id, List<String> optionalIds) => api.put('/together/groups/$g/consults/$id/guests', {'optionalIds': optionalIds});
  Future<String> confirmConsult(String g, String id, CommonSlot slot, {required String label, String? placeId, String? meetingPoint}) async => (await _json(api.post('/together/groups/$g/consults/$id/confirm', {
        'startAt': slot.instant, 'yes': slot.yes, if (placeId != null) 'placeId': placeId else 'label': label, if (meetingPoint != null && meetingPoint.isNotEmpty) 'meetingPoint': meetingPoint,
      })))['outingId'] as String;
  Future<void> cancelConsult(String g, String id) => api.post('/together/groups/$g/consults/$id/cancel');
  Future<void> deleteConsult(String g, String id) => api.delete('/together/groups/$g/consults/$id');
  Future<void> suggestSlot(String g, String id, MeetSlot slot) => api.post('/together/groups/$g/meets/$id/options', slot.toJson());
  Future<void> answerMeet(String g, String id, {bool declined = false, Map<String, bool> choices = const {}, bool share = false}) =>
      api.put('/together/groups/$g/meets/$id/answer', {'declined': declined, 'choices': [for (final e in choices.entries) {'optionId': e.key, 'ok': e.value}], 'share': share});
  Future<void> setMeetPoint(String g, String id, String? text) => api.put('/together/groups/$g/meets/$id/meeting-point', {'text': text});
  Future<String> chooseMeet(String g, String id, String optionId, {bool withoutAnswers = false, String? meetingPoint}) async =>
      (await _json(api.post('/together/groups/$g/meets/$id/choose', {'optionId': optionId, 'withoutAnswers': withoutAnswers, 'meetingPoint': ?meetingPoint})))['outingId'] as String;
  Future<void> cancelMeet(String g, String id) => api.post('/together/groups/$g/meets/$id/cancel');
  Future<void> deleteMeet(String g, String id) => api.delete('/together/groups/$g/meets/$id');
  Future<MeetFeasibilities> meetFeasibility(String g, String id) async => meetFeasibilities(await feasibilityJson(g, id));
  Future<MeetAlternatives> meetOtherSlots(String g, String id, MeetOption base) async => meetAlternatives(await alternativesJson(g, id, base.id), base);
  Future<void> setGroupRole(String g, String memberId, String role) => api.put('/together/groups/$g/members/$memberId/role', {'role': role});
  /// Renvoie le nombre de personnes à qui la question est reposée.
  Future<int> changeGroupOuting(String g, String outingId, Map<String, dynamic> change) async => (await _json(api.put('/together/groups/$g/outings/$outingId', change)))['askedAgain'] as int;
  Future<List<GroupLink>> groupLinks(String g) async => [for (final l in (await _json(api.get('/together/groups/$g/links')))['items'] as List) GroupLink.fromJson((l as Map).cast<String, dynamic>())];
  Future<GroupLink> createGroupLink(String g, String role, int hours) async => GroupLink.fromJson(await _json(api.post('/together/groups/$g/links', {'role': role, 'hours': hours})));
  Future<void> closeGroupLink(String g, String id) => api.delete('/together/groups/$g/links/$id');
  Future<GroupLinkPreview> previewGroupLink(String code) async => GroupLinkPreview.fromJson(await _json(api.post('/together/links/preview', {'code': code})));
  Future<String> joinGroupLink(String code) async => (await _json(api.post('/together/links/join', {'code': code, 'accept': true})))['groupId'] as String;

  Future<List<TogetherPoll>> togetherPolls(String id) async =>
      ((await api.get('/together/groups/$id/polls') as Map)['items'] as List).map((v) => TogetherPoll.fromJson((v as Map).cast<String, dynamic>())).toList();
  Future<void> createTogetherPoll(String id, String clientId, String kind, String title, bool multiple, List<({String label, DateTime? startAt, String? placeId})> options) =>
      api.post('/together/groups/$id/polls', {
        'clientId': clientId, 'kind': kind, 'title': title, 'multiple': multiple,
        'options': [for (final o in options) {'label': o.label, 'startAt': ?o.startAt?.toUtc().toIso8601String(), 'placeId': ?o.placeId}],
      });
  Future<void> voteTogetherPoll(String id, String pollId, List<String> optionIds) => api.put('/together/groups/$id/polls/$pollId/vote', {'optionIds': optionIds});
  Future<void> closeTogetherPoll(String id, String pollId) => api.post('/together/groups/$id/polls/$pollId/close');
  Future<void> deleteTogetherPoll(String id, String pollId) => api.delete('/together/groups/$id/polls/$pollId');

  Future<TogetherOutingDetail> togetherGroupOuting(String id, String outingId) async =>
      TogetherOutingDetail.fromJson((await api.get('/together/groups/$id/outings/$outingId') as Map).cast<String, dynamic>());
  Future<OutingCosts> outingCosts(String g, String o) async => OutingCosts.fromJson(await _json(api.get('/together/groups/$g/outings/$o/costs')));
  Future<void> changeOutingCosts(String g, String o, Map<String, dynamic> change) => api.post('/together/groups/$g/outings/$o/costs/changes', {'change': change});
  /// N'enregistre rien : parts calculées et personnes qui verront le montant.
  Future<CostPreview> previewOutingCost(String g, String o, Map<String, dynamic> expense, String? id) async =>
      costPreviewOf(await _json(api.post('/together/groups/$g/outings/$o/costs/preview', {'expense': expense, 'id': id})));
  Future<void> saveMyOutingCosts(String g, String o, Map<String, dynamic> body) => api.put('/together/groups/$g/outings/$o/costs/private', body);
  Future<void> linkTogetherPlace(String id, String outingId, String? placeId) => api.put('/together/groups/$id/outings/$outingId/place', {'placeId': placeId});
  Future<void> addTogetherTask(String id, String outingId, String clientId, String label) =>
      api.post('/together/groups/$id/outings/$outingId/tasks', {'clientId': clientId, 'label': label});
  Future<void> updateTogetherTask(String id, String outingId, String taskId, String action) =>
      api.put('/together/groups/$id/outings/$outingId/tasks/$taskId', {'action': action});
  Future<void> deleteTogetherTask(String id, String outingId, String taskId) => api.delete('/together/groups/$id/outings/$outingId/tasks/$taskId');
  Future<void> saveTogetherRide(String id, String outingId, {required String kind, required int seats, required String location, String? note}) =>
      api.put('/together/groups/$id/outings/$outingId/ride', {'kind': kind, 'seats': seats, 'location': location, 'note': ?note});
  Future<void> deleteTogetherRide(String id, String outingId) => api.delete('/together/groups/$id/outings/$outingId/ride');
  Future<void> requestTogetherRide(String id, String outingId, String rideId) => api.post('/together/groups/$id/outings/$outingId/rides/$rideId/request');
  Future<void> cancelTogetherRideRequest(String id, String outingId, String rideId) => api.delete('/together/groups/$id/outings/$outingId/rides/$rideId/request');
  Future<void> answerTogetherRide(String id, String outingId, String rideId, String requestId, bool accept) =>
      api.put('/together/groups/$id/outings/$outingId/rides/$rideId/requests/$requestId', {'accept': accept});

  Future<void> saveTogetherSharing(String id, List<TogetherShare> items) => api.put('/together/groups/$id/sharing', {
        'items': [for (final i in items) {'key': i.key, 'content': i.content}],
        'acceptSharing': true,
      });
  Future<void> deleteTogetherSharing(String id) => api.delete('/together/groups/$id/sharing');
  Future<void> setTogetherGroupSettings(String id, {required bool membersCanPropose}) => api.put('/together/groups/$id/settings', {'membersCanPropose': membersCanPropose});
  Future<void> setTogetherGroupMuted(String id, bool muted) => api.put('/together/groups/$id/preferences', {'muted': muted});

  Future<void> setTogetherGroupShowRsvp(String id, bool show) => api.put('/together/groups/$id/preferences', {'showRsvp': show});

  // ── Vague 8 : invitations, visibilité, récapitulatif, suggestions, suivi et relecture ──
  Future<TogetherInvitations> togetherInvitations() async => TogetherInvitations.fromJson((await api.get('/together/invitations') as Map).cast<String, dynamic>());
  Future<TogetherVisibility> togetherVisibility() async => TogetherVisibility.fromJson((await api.get('/together/visibility') as Map).cast<String, dynamic>());
  Future<TogetherSummary> togetherSummary(String id) async => TogetherSummary.fromJson((await api.get('/together/groups/$id/summary') as Map).cast<String, dynamic>());
  Future<TogetherIdeas> togetherIdeas(String id) async => TogetherIdeas.fromJson((await api.get('/together/groups/$id/suggestions') as Map).cast<String, dynamic>());
  Future<List<MyReport>> myReports({required bool places}) async =>
      ((await api.get(places ? '/places/reports/mine' : '/together/reports') as Map)['items'] as List).map((v) => MyReport.fromJson((v as Map).cast<String, dynamic>())).toList();
  Future<void> claimModeration(String kind, String id) => api.post('/moderation/$kind/$id/claim');
  Future<void> releaseModeration(String kind, String id) => api.delete('/moderation/$kind/$id/claim');
  /// [version] : le texte relu. S'il a changé entre-temps, le serveur refuse la décision.
  Future<void> decideText(String id, String version, {String? refusal}) =>
      api.post('/moderation/texts/$id/decision', {'decision': refusal == null ? 'approve' : 'reject', 'version': version, 'reason': ?refusal});

  Future<TogetherActivity> togetherActivity() async => TogetherActivity.fromJson((await api.get('/together/activity') as Map).cast<String, dynamic>());
  Future<TogetherPrefs> saveTogetherPrefs(TogetherPrefs prefs) async =>
      TogetherPrefs.fromJson((await api.put('/together/notifications', prefs.toJson()) as Map).cast<String, dynamic>());

  Future<PushState> pushState() async => PushState.fromJson((await api.get('/me/push') as Map).cast<String, dynamic>());
  Future<void> acceptPush(String fid) => api.put('/me/push', {'fid': fid, 'acceptGoogle': true});
  Future<void> stopPush() => api.delete('/me/push');

  Future<Profile> profile() async => Profile.fromJson(await api.get('/me/profile') as Map<String, dynamic>);
  Future<Profile> updateProfile(Map<String, dynamic> patch) async => Profile.fromJson(await api.patch('/me/profile', patch) as Map<String, dynamic>);
  Future<Profile> clearSensitive() async => Profile.fromJson(await api.delete('/me/profile/sensitive') as Map<String, dynamic>);
  Future<NeedsConsentText> needsConsentText() async => NeedsConsentText.fromJson(await api.get('/me/consents/needs') as Map<String, dynamic>);
  Future<Profile> withdrawNeedsConsent() async => Profile.fromJson(await api.delete('/me/consents/needs') as Map<String, dynamic>);
  Future<Map<String, dynamic>> exportData() async => (await api.get('/me/export') as Map).cast<String, dynamic>();
  Future<void> deleteAccount(String password) => api.delete('/me', {'password': password});

  // ── Vague 8 : compte, accords et bêta ──
  Future<PrivacyText> privacyText() async => PrivacyText.fromJson(await api.get('/auth/privacy') as Map<String, dynamic>);
  Future<void> resetPassword({required String email, required String code, required String newPassword}) =>
      api.post('/auth/password-reset', {'email': email, 'code': code, 'newPassword': newPassword});
  Future<void> changePassword({required String currentPassword, required String newPassword}) =>
      api.post('/me/password', {'currentPassword': currentPassword, 'newPassword': newPassword});
  Future<List<ConsentRecord>> consentHistory() async =>
      ((await api.get('/me/consents/history') as Map)['items'] as List).map((e) => ConsentRecord.fromJson(e as Map<String, dynamic>)).toList();
  Future<List<BetaFeedback>> myFeedback() async =>
      ((await api.get('/beta/feedback') as Map)['items'] as List).map((e) => BetaFeedback.fromJson(e as Map<String, dynamic>)).toList();
  Future<void> sendFeedback(Map<String, dynamic> body) => api.post('/beta/feedback', body);
  Future<void> deleteFeedback(String id) => api.delete('/beta/feedback/$id');
  Future<BetaInbox> betaInbox({String? status}) async => BetaInbox.fromJson(await api.get('/beta/inbox', query: {'status': ?status}) as Map<String, dynamic>);
  Future<void> setFeedbackStatus(String id, String status) => api.patch('/beta/inbox/$id', {'status': status});

  // Vague 3 : Freedom Admin.
  Future<AdminGuide> adminGuide() async => AdminGuide.fromJson((await api.get('/admin/guide') as Map).cast());
  Future<List<AdminCaseSummary>> adminCases() async =>
      ((await api.get('/admin/cases') as Map)['items'] as List).map((e) => AdminCaseSummary.fromJson((e as Map).cast())).toList();
  Future<AdminCase> adminCase(String id) async => AdminCase.fromJson((await api.get('/admin/cases/$id') as Map).cast());
  Future<AdminCase> createAdminCase(Map<String, dynamic> body) async => AdminCase.fromJson((await api.post('/admin/cases', body) as Map).cast());
  Future<AdminCase> updateAdminCase(String id, Map<String, dynamic> body) async => AdminCase.fromJson((await api.patch('/admin/cases/$id', body) as Map).cast());
  Future<void> deleteAdminCase(String id) => api.delete('/admin/cases/$id');
  Future<AdminCase> setAdminChecklist(String id, String key, bool done) async =>
      AdminCase.fromJson((await api.put('/admin/cases/$id/checklist', {'key': key, 'done': done}) as Map).cast());
  Future<List<Piece>> pieces() async => [for (final p in (await api.get('/admin/pieces') as Map)['items'] as List) Piece.fromJson((p as Map).cast())];
  Future<Piece> addPiece(Map<String, dynamic> body) async => Piece.fromJson(await _json(api.post('/admin/pieces', body)));
  Future<Piece> addPieceVersion(String id, Map<String, dynamic> version) async => Piece.fromJson(await _json(api.post('/admin/pieces/$id/versions', version)));
  Future<void> updatePiece(String id, Map<String, dynamic> body) => api.patch('/admin/pieces/$id', body);
  Future<void> setPieceDates(String id, String versionId, {String? issuedOn, String? validUntil}) => api.patch('/admin/pieces/$id/versions/$versionId', {'issuedOn': issuedOn, 'validUntil': validUntil});
  Future<void> removePieceCopy(String id, String versionId) => api.delete('/admin/pieces/$id/versions/$versionId/copy');
  Future<void> deletePiece(String id) => api.delete('/admin/pieces/$id');
  Future<void> setCasePiece(String caseId, String slot, String? pieceId) => api.put('/admin/cases/$caseId/pieces', {'slot': slot, 'pieceId': pieceId});
  Future<void> addCaseItem(String caseId, String kind, String label) => api.post('/admin/cases/$caseId/items', {'kind': kind, 'label': label});
  Future<void> setCaseItem(String caseId, String itemId, bool done) => api.patch('/admin/cases/$caseId/items/$itemId', {'done': done});
  Future<void> deleteCaseItem(String caseId, String itemId) => api.delete('/admin/cases/$caseId/items/$itemId');
  Future<void> addDeposit(String caseId, Map<String, dynamic> body) => api.post('/admin/cases/$caseId/deposits', body);
  Future<void> deleteDeposit(String caseId, String id) => api.delete('/admin/cases/$caseId/deposits/$id');
  Future<void> addAdminDeadline(String caseId, String label, String dueOn) => api.post('/admin/cases/$caseId/deadlines', {'label': label, 'dueOn': dueOn});
  Future<void> setAdminDeadlineDone(String id, bool done) => api.patch('/admin/deadlines/$id', {'done': done});
  Future<void> deleteAdminDeadline(String id) => api.delete('/admin/deadlines/$id');
  Future<void> addAdminNote(String caseId, String note) => api.post('/admin/cases/$caseId/notes', {'note': note});
  Future<AdminLetter> adminLetter(String caseId, String template) async =>
      AdminLetter.fromJson((await api.post('/admin/cases/$caseId/letters', {'template': template}) as Map).cast());

  // Vague 3 : Freedom Copilot 3.0.
  Future<CopilotSettings> copilotSettings() async => CopilotSettings.fromJson((await api.get('/copilot/settings') as Map).cast());
  Future<CopilotSettings> updateCopilotSettings(Map<String, dynamic> body) async => CopilotSettings.fromJson((await api.patch('/copilot/settings', body) as Map).cast());
  Future<List<CopilotMemoryItem>> copilotMemory() async =>
      ((await api.get('/copilot/memory') as Map)['items'] as List).map((e) => CopilotMemoryItem.fromJson((e as Map).cast())).toList();
  Future<void> addCopilotMemory(String content, String kind) => api.post('/copilot/memory', {'content': content, 'kind': kind});
  Future<void> deleteCopilotMemory(String id) => api.delete('/copilot/memory/$id');
  Future<void> clearCopilotMemory() => api.delete('/copilot/memory');
  Future<Briefing> briefing({String? date}) async => Briefing.fromJson((await api.get('/copilot/briefing', query: {'date': ?date}) as Map).cast());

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

final ideaSettingsProvider = FutureProvider.autoDispose<IdeaSettings>((ref) => ref.watch(repositoryProvider).ideaSettings());
final homeProvider = FutureProvider.autoDispose<HomeData>((ref) => ref.watch(repositoryProvider).home());
final placesProvider = FutureProvider.autoDispose.family<List<PlaceSummary>, PlaceQuery>((ref, q) => ref.watch(repositoryProvider).places(q));
final placeDetailProvider = FutureProvider.autoDispose.family<PlaceDetail, String>((ref, id) => ref.watch(repositoryProvider).place(id));
final favoritesProvider = FutureProvider.autoDispose<List<PlaceSummary>>((ref) => ref.watch(repositoryProvider).favorites());
final plansProvider = FutureProvider.autoDispose<List<Plan>>((ref) => ref.watch(repositoryProvider).plans());
final planQuestionsProvider = FutureProvider.autoDispose.family<PlanQuestions, String>((ref, id) => ref.watch(repositoryProvider).planQuestions(id));
final planProvider = FutureProvider.autoDispose.family<Plan, String>((ref, id) => ref.watch(repositoryProvider).plan(id));
final profileProvider = FutureProvider.autoDispose<Profile>((ref) => ref.watch(repositoryProvider).profile());
final privacyTextProvider = FutureProvider.autoDispose<PrivacyText>((ref) => ref.watch(repositoryProvider).privacyText());
final consentHistoryProvider = FutureProvider.autoDispose<List<ConsentRecord>>((ref) => ref.watch(repositoryProvider).consentHistory());
final myFeedbackProvider = FutureProvider.autoDispose<List<BetaFeedback>>((ref) => ref.watch(repositoryProvider).myFeedback());
final betaInboxProvider = FutureProvider.autoDispose.family<BetaInbox, String?>((ref, status) => ref.watch(repositoryProvider).betaInbox(status: status));
final needsConsentTextProvider = FutureProvider.autoDispose<NeedsConsentText>((ref) => ref.watch(repositoryProvider).needsConsentText());
final calendarProvider = FutureProvider.autoDispose.family<CalendarRange, DateTime>((ref, weekStart) =>
    ref.watch(repositoryProvider).calendar(weekStart, weekStart.add(const Duration(days: 7))));

final eventDetailProvider = FutureProvider.autoDispose.family<EventDetail, String>((ref, id) => ref.watch(repositoryProvider).event(id));
final eventFavoritesProvider = FutureProvider.autoDispose<List<EventSummary>>((ref) => ref.watch(repositoryProvider).eventFavorites());
final eventFacetsProvider = FutureProvider.autoDispose<({List<String> cities, List<String> genres})>((ref) => ref.watch(repositoryProvider).eventFacets());
final sessionsProvider = FutureProvider.autoDispose<List<SessionInfo>>((ref) => ref.watch(repositoryProvider).sessions());
final moveSourceProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(repositoryProvider).moveSource());
final conversationsProvider = FutureProvider.autoDispose<List<ConversationInfo>>((ref) => ref.watch(repositoryProvider).conversations());

final togetherProvider = FutureProvider.autoDispose<TogetherDashboard>((ref) => ref.watch(repositoryProvider).together());
final communityRulesProvider = FutureProvider.autoDispose<CommunityRules>((ref) => ref.watch(repositoryProvider).communityRules());
final togetherSanctionsProvider = FutureProvider.autoDispose<List<TogetherSanction>>((ref) => ref.watch(repositoryProvider).togetherSanctions());
final togetherGroupsProvider = FutureProvider.autoDispose<List<TogetherGroup>>((ref) => ref.watch(repositoryProvider).togetherGroups());

final adminGuideProvider = FutureProvider.autoDispose<AdminGuide>((ref) => ref.watch(repositoryProvider).adminGuide());
final adminCasesProvider = FutureProvider.autoDispose<List<AdminCaseSummary>>((ref) => ref.watch(repositoryProvider).adminCases());
final adminCaseProvider = FutureProvider.autoDispose.family<AdminCase, String>((ref, id) => ref.watch(repositoryProvider).adminCase(id));
final copilotSettingsProvider = FutureProvider.autoDispose<CopilotSettings>((ref) => ref.watch(repositoryProvider).copilotSettings());
final copilotMemoryProvider = FutureProvider.autoDispose<List<CopilotMemoryItem>>((ref) => ref.watch(repositoryProvider).copilotMemory());
final briefingProvider = FutureProvider.autoDispose<Briefing>((ref) => ref.watch(repositoryProvider).briefing());
