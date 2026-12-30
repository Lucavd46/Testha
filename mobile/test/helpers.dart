import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/app.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/core/api/field_reports.dart';
import 'package:unlimited/core/api/ideas.dart';
import 'package:unlimited/core/api/spontaneous.dart';
import 'package:unlimited/core/api/trips.dart';
import 'package:unlimited/core/api/costs.dart';
import 'package:unlimited/core/launch/next_step.dart' show WidgetStep;
import 'package:unlimited/features/life/item_export.dart' show ItemExport;
import 'package:unlimited/core/api/homes.dart' hide Home;
import 'package:unlimited/core/api/lodgings.dart';
import 'package:unlimited/features/homes/home_store.dart' show PhotoPicker, homePhotoPickerProvider;
import 'package:unlimited/core/api/requests.dart';
import 'package:unlimited/core/api/accesses.dart';
import 'package:unlimited/core/api/equipment.dart';
import 'package:unlimited/core/api/pieces.dart';
import 'package:unlimited/core/device/papers.dart';
import 'package:unlimited/core/export/export_file.dart';
import 'package:unlimited/core/device/phone_lock.dart';
import 'package:unlimited/features/admin/pieces_store.dart';
import 'package:unlimited/core/device/local_voice.dart';
import 'package:unlimited/core/device/locator.dart';
import 'package:unlimited/features/say/reach_screen.dart' show openMessagesProvider, shareTextProvider;
import 'package:unlimited/core/api/phrases.dart';
import 'package:unlimited/features/trips/trip_dossier_screen.dart' show TicketPicker, ticketPickerProvider;
import 'package:unlimited/core/offline/private_files.dart';
import 'package:unlimited/core/api/outing_check.dart';
import 'package:unlimited/core/api/outing_intent.dart';
import 'package:unlimited/seuil.dart';
import 'package:unlimited/core/api/outing_session.dart' show Replan;
import 'package:unlimited/core/api/plan_edit.dart';
import 'package:unlimited/core/api/plan_questions.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/core/auth/auth_controller.dart';
import 'package:unlimited/core/auth/token_storage.dart';
import 'package:unlimited/core/launch/app_info.dart';
import 'package:unlimited/core/notifications/push.dart';
import 'package:unlimited/core/notifications/reminders.dart';
import 'package:unlimited/core/notifications/together_alerts.dart';
import 'package:unlimited/core/offline/offline_cache.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/router.dart';

/// Fixtures = réponses réelles capturées depuis l'API locale avec les données de démo.
Map<String, dynamic> fixture(String name) => jsonDecode(File('test/fixtures/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// Les fixtures Freedom Life ont été capturées pour la semaine du lundi 4 janvier 2027 :
/// on les décale d'un nombre entier de semaines vers la période demandée (jours de la semaine conservés).
final _isoDateTime = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$');
final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');
Object? shiftDates(Object? v, Duration delta) {
  if (v is String && _isoDateTime.hasMatch(v)) return DateTime.parse(v).add(delta).toUtc().toIso8601String();
  if (v is String && _isoDate.hasMatch(v)) {
    final d = DateTime.utc(int.parse(v.substring(0, 4)), int.parse(v.substring(5, 7)), int.parse(v.substring(8, 10))).add(delta);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }
  if (v is List) return v.map((e) => shiftDates(e, delta)).toList();
  if (v is Map) return <String, dynamic>{for (final e in v.entries) e.key as String: shiftDates(e.value, delta)};
  return v;
}

Duration weeksFromFixture(DateTime from) {
  final monday = DateTime.utc(from.year, from.month, from.day).subtract(Duration(days: (from.weekday + 6) % 7));
  final weeks = (monday.difference(DateTime.utc(2027, 1, 4)).inDays / 7).round();
  return Duration(days: weeks * 7);
}

/// Avance toutes les dates d'une fixture d'un nombre entier de semaines, pour que la première date [first] soit à venir.
Map<String, dynamic> toNextWeeks(Map<String, dynamic> json, {required String first}) {
  final text = jsonEncode(json);
  final dates = [for (final m in RegExp('"$first":"([0-9-]{10})"').allMatches(text)) DateTime.parse('${m[1]}T00:00:00Z')]..sort();
  final days = DateTime.now().toUtc().add(const Duration(days: 1)).difference(dates.first).inDays;
  final weeks = days < 0 ? 0 : days ~/ 7 + 1;
  return jsonDecode(text.replaceAllMapped(RegExp(r'"(\d{4}-\d{2}-\d{2})(T[0-9:.]+(?:Z|[+-]\d{2}:\d{2}))?"'), (m) =>
      '"${DateTime.parse('${m[1]}T00:00:00Z').add(Duration(days: 7 * weeks)).toIso8601String().substring(0, 10)}${m[2] ?? ''}"')) as Map<String, dynamic>;
}

class FakeRepository extends Repository {
  FakeRepository() : super(Api(Dio()));
  final calls = <String>[];
  bool failHome = false;
  /// Champs ajoutés à la réponse de l'accueil (vague 8) ; plan servi par [plan] à la place de la fixture.
  Map<String, dynamic> homeExtra = {};
  Map<String, dynamic>? planJson;
  Map<String, dynamic>? fallbacksJson;
  TogetherThread? threadData;
  bool failNextTogetherMessage = false;
  PushState pushOnServer = const PushState();
  bool failPush = false;

  @override
  Future<PushState> pushState() async => pushOnServer;
  @override
  Future<void> acceptPush(String fid) async {
    if (failPush) throw ApiException(null, 'offline', 'Connexion interrompue');
    calls.add('acceptPush:$fid');
  }
  @override
  Future<void> stopPush() async => calls.add('stopPush');
  final togetherMessageKeys = <String>[];

  @override
  Future<TogetherThread> threadTogether(String id, {String? before}) async {
    calls.add('threadTogether:$id:$before');
    final data = threadData;
    if (data == null) throw ApiException(404, 'not_found', 'Relation introuvable');
    return data;
  }

  @override
  Future<void> sendTogetherMessage(String id, String clientId, String content) async {
    calls.add('sendTogetherMessage:$id:$content');
    togetherMessageKeys.add(clientId);
    if (failNextTogetherMessage) {
      failNextTogetherMessage = false;
      throw ApiException(null, 'offline', 'Connexion interrompue');
    }
    final data = threadData!;
    threadData = TogetherThread(peer: data.peer, outings: data.outings, messages: [TogetherMessage(id: 'message-new', mine: true, content: content, createdAt: DateTime.now()), ...data.messages]);
  }

  @override
  Future<void> reportTogetherMessage(String id, String messageId, String reason) async => calls.add('reportTogetherMessage:$id:$messageId:$reason');

  @override
  Future<void> decideTogetherOuting(String id, String outingId, String decision) async {
    calls.add('decideTogetherOuting:$id:$outingId:$decision');
    final data = threadData!;
    threadData = TogetherThread(peer: data.peer, messages: data.messages, outings: [
      for (final o in data.outings) o.id == outingId ? TogetherOuting(id: o.id, mine: o.mine, title: o.title, location: o.location, startAt: o.startAt, status: decision == 'accept' ? 'ACCEPTED' : 'DECLINED') : o,
    ]);
  }

  // ── Freedom Together V4 : état en mémoire, réponses au format réel de l'API ──
  List<TogetherGroup> groups = const [];
  List<TogetherGroupMessage> groupMessages = const [];
  List<TogetherPoll> polls = const [];
  TogetherOutingDetail? outingDetail;
  TogetherActivity? activityData;
  /// Panne réseau simulée pour les lectures Together.
  bool togetherOffline = false;
  void _togetherNet() {
    if (togetherOffline) throw ApiException(null, 'offline', 'Impossible de joindre le serveur.');
  }

  @override
  Future<List<TogetherGroup>> togetherGroups() async { _togetherNet(); return groups; }
  @override
  Future<TogetherGroup> togetherGroup(String id) async {
    _togetherNet();
    return groups.where((g) => g.id == id).firstOrNull ?? (throw ApiException(404, 'not_found', 'Groupe indisponible'));
  }

  @override
  Future<({List<TogetherGroupMessage> items, String? next})> togetherGroupMessages(String id, {String? before}) async {
    _togetherNet();
    await togetherGroup(id);
    calls.add('groupMessages:$id:$before');
    return (items: groupMessages, next: null);
  }

  /// Messages de groupe envoyés : identifiant et texte.
  final groupSent = <(String, String)>[];
  @override
  Future<void> sendTogetherGroupMessage(String id, String clientId, String content) async {
    calls.add('sendGroup:$id:$content');
    groupSent.add((clientId, content));
    groupMessages = [TogetherGroupMessage(id: 'new-${groupMessages.length}', mine: true, author: 'Alex', content: content, createdAt: DateTime.now(), canDelete: true), ...groupMessages];
  }

  @override
  Future<void> readTogetherThread(String id, String messageId) async => calls.add('readThread:$id:$messageId');
  @override
  Future<void> readTogetherGroup(String id, String messageId) async => calls.add('readGroup:$id:$messageId');
  @override
  Future<void> reportTogetherGroupMessage(String id, String messageId, String reason) async => calls.add('reportGroupMessage:$id:$messageId:$reason');
  // ── F16 : réponses réelles du serveur (backend/tests/f16.help.test.ts), ramenées à la semaine prochaine ──
  late final Map<String, dynamic> helpFixture = toNextWeeks(fixture('human_help'), first: 'startsOn');
  bool noHelp = false;
  ApiException? helpError;
  /// État de la demande reçue, après une réponse ou un retrait.
  Map<String, dynamic> receivedPatch = {};
  bool receivedGone = false;
  Map<String, dynamic> _need(String id) {
    final all = ((helpFixture['list'] as Map)['items'] as List).cast<Map<String, dynamic>>();
    return all.where((n) => n['id'] == id).firstOrNull ?? all.firstWhere((n) => (id == 'weekly') == (n['freq'] != null));
  }
  void _helpFail() {
    if (helpError case final e?) { helpError = null; throw e; }
  }
  @override
  Future<Map<String, dynamic>> helpJson() async => noHelp ? {'items': [], 'coverage': {'gaps': [], 'overlaps': []}} : (helpFixture['list'] as Map).cast<String, dynamic>();
  @override
  Future<Map<String, dynamic>> helpNeedJson(String id) async => _need(id);
  @override
  Future<Map<String, dynamic>> saveHelpJson(Map<String, dynamic> body, {String? id}) async {
    calls.add('saveHelp:$id:${body['mode']}:${body['title']}:${body['freq']}:${(body['byWeekday'] as List).join(',')}:${body['windowStart']}-${body['windowEnd']}:${body['durationMinutes']}:${body['planId']}');
    _helpFail();
    return _need(body['freq'] == null ? 'single' : 'weekly');
  }
  @override
  Future<Map<String, dynamic>> changeHelpDayJson(String id, String date, Map<String, dynamic>? body) async { calls.add('helpDay:$date:${body?['kind']}'); _helpFail(); return _need(id); }
  @override
  Future<void> deleteHelp(String id) async => calls.add('deleteHelp');
  @override
  Future<Map<String, dynamic>> previewHelpAskJson(Map<String, dynamic> body) async { calls.add('previewHelp:${body['connectionId']}:${body['date']}'); return (helpFixture['preview'] as Map).cast<String, dynamic>(); }
  @override
  Future<void> sendHelpAsk(Map<String, dynamic> body) async { calls.add('sendHelp:${body['connectionId']}:${body['date']}'); _helpFail(); }
  @override
  Future<void> decideHelp(String askId, bool accept) async { calls.add('decideHelp:$accept'); _helpFail(); }
  @override
  Future<void> revokeHelp(String askId) async => calls.add('revokeHelp:$askId');
  @override
  Future<Map<String, dynamic>> receivedHelpJson() async => {'items': [if (!noHelp && !receivedGone) await receivedHelpOneJson('ask')]};
  @override
  Future<Map<String, dynamic>> receivedHelpOneJson(String id) async {
    if (receivedGone) throw ApiException(404, 'not_found', 'Demande d’aide introuvable');
    return {...(helpFixture['received'] as Map).cast<String, dynamic>(), ...receivedPatch};
  }
  @override
  Future<Map<String, dynamic>> answerHelpJson(String id, Map<String, dynamic> body) async {
    calls.add('answerHelp:${body['answer']}:${body['date']}');
    _helpFail();
    receivedPatch = {'state': const {'ACCEPT': 'ACCEPTED', 'DECLINE': 'DECLINED', 'PROPOSE': 'PROPOSED', 'QUIT': 'ACCEPTED'}[body['answer']], 'startTime': body['startTime']};
    return receivedHelpOneJson(id);
  }

  // ── F17 : réponses réelles du serveur (backend/tests/f17.common-slot.test.ts), ramenées à la semaine prochaine ──
  late final Map<String, dynamic> consultFixture = toNextWeeks(fixture('common_slot'), first: 'fromDay');
  /// fresh, waiting, answered, none, ready ou chosen. Nul : aucune consultation dans le groupe.
  String? consultView;
  ApiException? consultError;
  Map<String, dynamic> get _consult => (consultFixture[consultView ?? 'fresh'] as Map).cast<String, dynamic>();
  void _consultFail() {
    if (consultError case final e?) { consultError = null; throw e; }
  }
  @override
  Future<Map<String, dynamic>> consultsJson(String g) async { _togetherNet(); return {'items': [if (consultView != null) _consult]}; }
  @override
  Future<Map<String, dynamic>> consultJson(String g, String id) async { _togetherNet(); return _consult; }
  @override
  Future<String> createConsult(String g, Map<String, dynamic> body) async { calls.add('createConsult:${body['title']}:${body['durationMin']}:${(body['optionalIds'] as List).length}'); _consultFail(); consultView = 'waiting'; return 'c1'; }
  @override
  Future<void> answerConsult(String g, String id, Map<String, dynamic> body) async { calls.add('answerConsult:${jsonEncode(body)}'); _consultFail(); consultView = 'answered'; }
  @override
  Future<void> withdrawConsultAnswer(String g, String id) async { calls.add('withdrawConsult'); consultView = 'fresh'; }
  @override
  Future<void> setConsultGuests(String g, String id, List<String> optionalIds) async { calls.add('consultGuests:${optionalIds.length}'); consultView = 'ready'; }
  @override
  Future<String> confirmConsult(String g, String id, CommonSlot slot, {required String label, String? placeId, String? meetingPoint}) async { calls.add('confirmConsult:${slot.yes}:$label'); _consultFail(); consultView = 'chosen'; return 'go1'; }
  @override
  Future<void> cancelConsult(String g, String id) async { calls.add('cancelConsult'); consultView = 'chosen'; }
  @override
  Future<void> deleteConsult(String g, String id) async => calls.add('deleteConsult');

  // ── F11 : réponses réelles du serveur (backend/tests/f11.group-meets.test.ts) ──
  late final Map<String, dynamic> meetFixture = fixture('group_meets');
  /// Point de vue affiché : `organizer` ou `member`. Nul : aucun créneau en cours.
  String? meetView;
  List<GroupLink> links = [];
  Map<String, dynamic> get _meet => (meetFixture[meetView ?? 'member'] as Map).cast<String, dynamic>();
  @override
  Future<Map<String, dynamic>> meetsJson(String g) async { _togetherNet(); return {'items': [if (meetView != null) _meet]}; }
  @override
  Future<Map<String, dynamic>> meetJson(String g, String id) async { _togetherNet(); return _meet; }
  @override
  Future<Map<String, dynamic>> previewMeetJson(String g, Map<String, dynamic> body) async {
    calls.add('previewMeet:$g:${body['title']}:${(body['options'] as List).length}');
    return (meetFixture['preview'] as Map).cast<String, dynamic>();
  }
  @override
  Future<Map<String, dynamic>> feasibilityJson(String g, String id) async {
    calls.add('feasibility');
    final byOption = ((meetFixture['feasibility'] as Map)['items'] as List).cast<Map<String, dynamic>>();
    final options = (_meet['options'] as List).cast<Map<String, dynamic>>();
    return {...meetFixture['feasibility'] as Map<String, dynamic>, 'items': [for (final (i, o) in options.indexed) {...byOption[i], 'optionId': o['id']}]};
  }
  @override
  Future<Map<String, dynamic>> alternativesJson(String g, String id, String optionId) async => (meetFixture['alternatives'] as Map).cast<String, dynamic>();
  @override
  Future<String> createMeet(String g, String clientId, String title, List<MeetSlot> slots, {String? planId}) async { calls.add('createMeet:$g:$title:${slots.length}:$planId'); meetView = 'organizer'; return 'm1'; }
  @override
  Future<void> suggestSlot(String g, String id, MeetSlot slot) async => calls.add('suggest:${slot.startAt.toUtc().toIso8601String()}');
  @override
  Future<void> answerMeet(String g, String id, {bool declined = false, Map<String, bool> choices = const {}, bool share = false}) async {
    calls.add('answerMeet:$declined:${choices.values.join(',')}:$share');
    meetFixture[meetView!] = {
      ..._meet, 'myAnswer': declined ? 'DECLINED' : choices.isEmpty ? 'NONE' : 'ANSWERED', 'share': share,
      'options': [for (final o in _meet['options'] as List) {...o as Map<String, dynamic>, 'mine': choices[o['id']]}],
    };
  }
  @override
  Future<void> setMeetPoint(String g, String id, String? text) async => calls.add('meetPoint:$text');
  @override
  Future<String> chooseMeet(String g, String id, String optionId, {bool withoutAnswers = false, String? meetingPoint}) async { calls.add('chooseMeet:$withoutAnswers:$meetingPoint'); return 'o1'; }
  @override
  Future<void> cancelMeet(String g, String id) async => calls.add('cancelMeet');
  @override
  Future<void> setGroupRole(String g, String memberId, String role) async => calls.add('role:$memberId:$role');
  @override
  Future<int> changeGroupOuting(String g, String outingId, Map<String, dynamic> change) async { calls.add('changeOuting:${change.keys.join(',')}'); return 2; }
  @override
  Future<List<GroupLink>> groupLinks(String g) async { _togetherNet(); return links; }
  @override
  Future<GroupLink> createGroupLink(String g, String role, int hours) async {
    calls.add('createLink:$role:$hours');
    final made = GroupLink.fromJson((meetFixture['link'] as Map).cast<String, dynamic>());
    links = [made];
    return made;
  }
  @override
  Future<void> closeGroupLink(String g, String id) async { calls.add('closeLink'); links = []; }
  @override
  Future<GroupLinkPreview> previewGroupLink(String code) async {
    calls.add('previewLink:$code');
    if (!code.startsWith('AB')) throw ApiException(404, 'link_unusable', 'Ce code ne permet pas de rejoindre un groupe. Il est peut-être expiré ou fermé : demandez-en un nouveau.');
    return GroupLinkPreview.fromJson({'groupName': 'Sorties du samedi', 'owner': {'id': 'p1', 'alias': 'Alice', 'interests': <String>[]}, 'role': 'READER', 'expiresAt': '2027-01-06T18:00:00.000Z', 'alreadyMember': false, 'groupId': null});
  }
  @override
  Future<String> joinGroupLink(String code) async { calls.add('joinLink:$code'); return 'g1'; }

  @override
  Future<List<TogetherPoll>> togetherPolls(String id) async { _togetherNet(); return polls; }
  @override
  Future<void> voteTogetherPoll(String id, String pollId, List<String> optionIds) async => calls.add('vote:$pollId:${optionIds.join(',')}');
  @override
  Future<void> createTogetherPoll(String id, String clientId, String kind, String title, bool multiple, List<({String label, DateTime? startAt, String? placeId})> options) async =>
      calls.add('createPoll:$kind:$title:$multiple:${options.map((o) => o.label).join('|')}');
  @override
  Future<TogetherOutingDetail> togetherGroupOuting(String id, String outingId) async {
    _togetherNet();
    return outingDetail ?? (throw ApiException(404, 'not_found', 'Sortie indisponible'));
  }

  @override
  Future<void> updateTogetherTask(String id, String outingId, String taskId, String action) async => calls.add('task:$taskId:$action');
  @override
  Future<void> saveTogetherRide(String id, String outingId, {required String kind, required int seats, required String location, String? note}) async => calls.add('ride:$kind:$seats:$location:$note');
  @override
  Future<void> requestTogetherRide(String id, String outingId, String rideId) async => calls.add('rideRequest:$rideId');
  @override
  Future<void> saveTogetherSharing(String id, List<TogetherShare> items) async => calls.add('sharing:$id:${items.map((i) => '${i.key}=${i.content}').join('|')}');
  @override
  Future<TogetherActivity> togetherActivity() async {
    _togetherNet();
    return activityData ?? (throw ApiException(404, 'not_found', 'Profil Together introuvable'));
  }

  @override
  Future<TogetherPrefs> saveTogetherPrefs(TogetherPrefs prefs) async {
    calls.add('prefs:${jsonEncode(prefs.toJson())}');
    activityData = TogetherActivity(prefs: prefs);
    return prefs;
  }

  // ── Vague 8 ──
  TogetherInvitations invitations = const TogetherInvitations();
  TogetherVisibility? visibility;
  TogetherSummary? summary;
  TogetherIdeas ideas = const TogetherIdeas();
  List<MyReport> memberReports = const [], placeReports = const [];
  @override
  Future<TogetherInvitations> togetherInvitations() async { _togetherNet(); return invitations; }
  @override
  Future<TogetherVisibility> togetherVisibility() async { _togetherNet(); return visibility!; }
  @override
  Future<TogetherSummary> togetherSummary(String id) async { _togetherNet(); return summary!; }
  @override
  Future<TogetherIdeas> togetherIdeas(String id) async { _togetherNet(); return ideas; }
  @override
  Future<List<MyReport>> myReports({required bool places}) async => places ? placeReports : memberReports;
  @override
  Future<void> setTogetherGroupShowRsvp(String id, bool show) async => calls.add('showRsvp:$id:$show');
  @override
  Future<void> removeTogetherGroupMember(String id, String memberId) async => calls.add('removeGroupMember:$id:$memberId');
  @override
  Future<void> leaveTogetherGroup(String id) async => calls.add('leaveGroup:$id');
  @override
  Future<void> claimModeration(String kind, String id) async => calls.add('claim:$kind:$id');
  @override
  Future<void> releaseModeration(String kind, String id) async => calls.add('release:$kind:$id');
  @override
  Future<void> decideText(String id, String version, {String? refusal}) async => calls.add('text:$id:$version:$refusal');

  TogetherDashboard togetherData = const TogetherDashboard();
  TogetherDirectory directoryData = const TogetherDirectory();

  @override
  Future<TogetherDashboard> together() async { _togetherNet(); return togetherData; }

  @override
  Future<CommunityRules> communityRules() async => CommunityRules.fromJson(fixture('community_rules'));
  List<TogetherSanction> sanctions = [];
  @override
  Future<List<TogetherSanction>> togetherSanctions() async => sanctions;
  @override
  Future<void> acknowledgeSanction(String id) async {
    calls.add('acknowledge:$id');
    togetherData = TogetherDashboard(me: togetherData.me, connections: togetherData.connections, blocks: togetherData.blocks, ageDeclared: togetherData.ageDeclared);
  }
  @override
  Future<void> appealSanction(String id, String message) async => calls.add('appeal:$id:$message');
  @override
  Future<void> decideTogetherReport(String id, String decision, {int? days, String? explanation, String? note}) async => calls.add('decide:$id:$decision:$days:$explanation:$note');
  @override
  Future<void> decideAppeal(String id, bool overturn, String reply) async => calls.add('decideAppeal:$id:$overturn:$reply');

  @override
  Future<void> saveTogether(String alias, List<String> interests, bool discoverable, {({int year, int month})? birth, String? rulesVersion}) async {
    calls.add('saveTogether:$alias:$discoverable');
    calls.add('saveTogetherConsent:${birth?.year}-${birth?.month}:$rulesVersion');
    togetherData = TogetherDashboard(me: TogetherProfile(id: '11111111-1111-4111-8111-111111111111', alias: alias, interests: interests, discoverable: discoverable), connections: togetherData.connections, blocks: togetherData.blocks);
  }

  @override
  Future<TogetherDirectory> discoverTogether({String q = '', String? interest, int offset = 0}) async {
    calls.add('discoverTogether:$q:$interest:$offset');
    return directoryData;
  }

  @override
  Future<void> inviteTogether(String profileId) async => calls.add('inviteTogether:$profileId');

  @override
  Future<void> acceptTogether(String id) async {
    calls.add('acceptTogether:$id');
    togetherData = TogetherDashboard(me: togetherData.me, blocks: togetherData.blocks, connections: [
      for (final c in togetherData.connections) c.id == id ? TogetherConnection(id: c.id, state: 'FRIEND', profile: c.profile) : c,
    ]);
  }

  @override
  Future<void> blockTogether(String profileId) async {
    calls.add('blockTogether:$profileId');
    togetherData = TogetherDashboard(me: togetherData.me, connections: togetherData.connections.where((c) => c.profile.id != profileId).toList(), blocks: [...togetherData.blocks, const TogetherBlock(id: 'block-1', alias: 'Sam')]);
  }

  @override
  Future<HomeData> home() async {
    calls.add('home');
    if (failHome) throw ApiException(null, 'offline', 'Impossible de joindre le serveur.');
    return HomeData.fromJson({...fixture('home'), ...homeExtra});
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
  Future<List<Map<String, dynamic>>> moderationQueue(String kind) async => moderation[kind] ?? [];
  Map<String, List<Map<String, dynamic>>> moderation = {};
  /// Vue d'ensemble de la modération ; par défaut, les compteurs suivent [moderation].
  Map<String, dynamic>? overview;
  Map<String, dynamic> reportDetail = {};
  List<List<Map<String, dynamic>>> historyPages = [];
  @override
  Future<Map<String, dynamic>> moderationOverview() async => overview ?? {
    for (final k in ['together', 'appeals', 'contributions', 'reports', 'obstacles', 'texts']) k: {'count': moderation[k]?.length ?? 0, 'oldestAt': null, 'urgent': 0, 'forMe': moderation[k]?.length ?? 0, 'claimedByMe': 0, 'claimedByOthers': 0},
    'activeMeasures': 0, 'team': {'moderators': 2, 'needsMore': false},
  };
  @override
  Future<Map<String, dynamic>> moderationReport(String id) async =>
      {...(moderation['together'] ?? []).firstWhere((r) => r['id'] == id, orElse: () => {}), 'status': 'OPEN', 'measures': [], 'otherOpenReports': 0, ...reportDetail};
  @override
  Future<void> claimReport(String id) async => calls.add('claim:$id');
  @override
  Future<void> releaseReport(String id) async => calls.add('release:$id');
  @override
  Future<({List<Map<String, dynamic>> items, String? next})> moderationHistory(String filter, {String? before}) async {
    calls.add('history:$filter:$before');
    final page = int.parse(before ?? '0');
    return (items: page < historyPages.length ? historyPages[page] : <Map<String, dynamic>>[], next: page + 1 < historyPages.length ? '${page + 1}' : null);
  }
  @override
  Future<void> liftSanction(String id, String reason) async => calls.add('lift:$id:$reason');
  @override
  Future<Profile> updateProfile(Map<String, dynamic> patch) async {
    if (patch['needsConsent'] != null) needsConsent = true;
    sent.add(patch);
    calls.add('updateProfile:${patch.keys.join(',')}${patch['sensitive'] is Map ? ':${(patch['sensitive'] as Map).keys.join(',')}' : ''}');
    return Profile.fromJson(fixture('profile'));
  }

  @override
  Future<PlaceDetail> place(String id) async => PlaceDetail.fromJson({...fixture(id == 'real' ? 'place_detail_real' : 'place_detail'), 'openReports': ?openReportRows});
  @override
  Future<Plan> createPlan(String intent) async {
    calls.add('createPlan $intent');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return Plan.fromJson(fixture('plan'));
  }

  @override
  Future<PlanFallbacks> planFallbacks(String id, List<String> issues) async {
    calls.add('fallbacks:$id:${issues.join(',')}');
    return PlanFallbacks.fromJson(fallbacksJson ?? fixture('plan_fallbacks'));
  }

  @override
  Future<Plan> applyFallback(String id, List<String> issues, String solutionId) async {
    calls.add('applyFallback:$id:${issues.join(',')}:$solutionId');
    return planJson == null ? Plan.fromJson({...fixture('plan_v8'), 'id': 'repli', 'replacesId': id}) : throw ApiException(409, 'solution_gone', 'Cette solution n’est plus possible : regardez les solutions à jour');
  }

  /// « Modifier ce plan » : réponses réelles du serveur (backend/tests/f13.plan-edit.test.ts).
  /// Clés : empty, move, chain, stale, refused, choice. Chaque écriture rend [nextEdit].
  String editScenario = 'empty', nextEdit = 'move';
  /// Fixture des modifications : plan_edit (F13) ou linked_changes (F29 : linked, unchecked, stale, pending, missed).
  String editFixture = 'plan_edit';
  final editCalls = <String>[];
  final editOps = <List<Map<String, dynamic>>>[];
  ApiException? editError;
  PlanEditAnswer _edited(String call) {
    editCalls.add(call);
    if (editError case final e?) {
      editError = null;
      throw e;
    }
    return PlanEditAnswer.fromJson((fixture(editFixture)[editScenario = nextEdit] as Map).cast());
  }
  @override
  Future<PlanEditAnswer> planEdit(String id) async {
    editCalls.add('read');
    return PlanEditAnswer.fromJson((fixture(editFixture)[editScenario] as Map).cast());
  }
  @override
  Future<PlanEditAnswer> addPlanEdit(String id, List<Map<String, dynamic>> ops, int revision) async {
    editOps.add(ops);
    return _edited('add:$revision');
  }
  @override
  Future<PlanEditAnswer> setPlanActions(String id, Map<String, bool> actions, int revision) async => _edited('set:$revision:${actions.entries.map((e) => '${e.key}=${e.value}').join(',')}');
  @override
  Future<void> dropPlanMessage(String id) async {
    editCalls.add('drop');
    editMessage = false;
    if (editFixture == 'linked_changes') {
      editFixture = 'plan_edit';
      editScenario = 'empty';
    }
  }
  /// L'application d'une modification rend aussi un message préparé.
  bool editMessage = false;
  @override
  Future<PlanEditAnswer> undoPlanEdit(String id, int revision) async => _edited('undo:$revision');
  @override
  Future<PlanEditAnswer> rebasePlanEdit(String id) async => _edited('rebase');
  @override
  Future<void> discardPlanEdit(String id) async {
    editCalls.add('discard');
    editScenario = 'empty';
  }
  String? editReplaces;
  @override
  Future<({Plan plan, int friends, PendingMessage? message})> applyPlanEdit(String id, String editId, String previewId) async {
    editCalls.add('apply:$previewId');
    if (editError case final e?) {
      editError = null;
      throw e;
    }
    return (plan: Plan.fromJson({...fixture('plan_v8'), 'id': editReplaces == null ? id : 'neuf', 'replacesId': editReplaces}), friends: editMessage ? 0 : 2, message: editMessage ? PendingMessage.fromJson(((fixture('linked_changes')['applied'] as Map)['message'] as Map).cast()) : null);
  }

  /// Réponses réelles du serveur (backend/tests/f8.outing-check.test.ts), par scénario.
  String outingScenario = 'ok';
  final outingBodies = <Map<String, dynamic>>[];
  /// Mode « En sortie » : réponses réelles du serveur sur un réseau fictif.
  late final Map<String, dynamic> _outing = fixture('outing_session');
  Map<String, dynamic>? outing;
  bool outingOffline = false;
  final List<Map<String, dynamic>> replanBodies = [];
  Map<String, dynamic> get outingFixture => (_outing['session'] as Map).cast<String, dynamic>();
  void _outingNet() {
    if (outingOffline) throw ApiException(null, 'offline', 'Pas de connexion');
  }

  /// F14 : réponses réelles du serveur (backend/tests/f14.field-reports.test.ts), lieux et personnes fictifs.
  late final Map<String, dynamic> fieldFixture = fixture('field_reports');
  Map<String, dynamic> f14(String key) => (fieldFixture[key] as Map).cast();
  String marginStep = 'off';
  bool failReview = false;
  List<Map<String, dynamic>>? openReportRows;
  final reviewBodies = <Map<String, dynamic>>[];
  final reportBodies = <Map<String, dynamic>>[];
  late List<Map<String, dynamic>> templateRows = [for (final t in f14('templates')['items'] as List) (t as Map).cast()];
  @override
  Future<ReviewContext> reviewContext(String planId) async => ReviewContext.fromJson({...f14('context'), 'planId': planId, if (planId == 'measured') 'measuredMinutes': 12, 'stops': [{'id': 'tcl:B', 'name': 'Arrêt Fictif'}]});
  @override
  Future<List<OutingReview>> outingReviews() async => [for (final r in fieldFixture['reviews'] as List) OutingReview.fromJson((r as Map).cast())];
  @override
  Future<void> saveOutingReview(String planId, Map<String, dynamic> body) async {
    if (failReview) throw ApiException(null, 'offline', 'Pas de connexion');
    reviewBodies.add(body);
  }

  @override
  Future<void> skipOutingReview(String planId) async => calls.add('skipReview $planId');
  @override
  Future<void> deleteOutingReview(String planId) async => calls.add('deleteReview $planId');
  @override
  Future<ReviewSettings> reviewSettings() async => ReviewSettings.fromJson((f14('settings')[marginStep] as Map).cast());
  @override
  Future<void> saveReviewSettings({bool? askReview, bool? marginConsent}) async {
    calls.add('reviewSettings $askReview $marginConsent');
    if (marginConsent != null) marginStep = marginConsent ? 'on' : 'off';
  }

  @override
  Future<void> acceptMargin(int minutes) async {
    calls.add('margin $minutes');
    marginStep = 'accepted';
  }

  @override
  Future<void> resetMargin() async {
    calls.add('resetMargin');
    marginStep = 'off';
  }

  @override
  Future<OutingTemplate> reuseOuting(String planId) async => OutingTemplate.fromJson({...f14('reuse'), if (planId == 'gone') 'available': false});
  @override
  Future<List<OutingTemplate>> outingTemplates() async => [for (final t in templateRows) OutingTemplate.fromJson(t)];
  @override
  Future<void> createOutingTemplate(String planId, String name) async => calls.add('template $planId $name');
  @override
  Future<void> renameOutingTemplate(String id, String name) async => templateRows = [for (final t in templateRows) t['id'] == id ? {...t, 'name': name} : t];
  @override
  Future<void> deleteOutingTemplate(String id) async => templateRows = [for (final t in templateRows) if (t['id'] != id) t];
  @override
  Future<ReportPreview> previewReport(String placeId, Map<String, dynamic> body) async {
    calls.add('previewReport $placeId');
    return ReportPreview.fromJson({...f14('preview'), 'type': body['type'], 'zone': body['zone'], 'observedOn': body['observedOn'], if (body['description'] == null) ...{'description': null, 'removed': <String>[], 'visibleLater': null}});
  }

  @override
  Future<void> reportPlace(String placeId, Map<String, dynamic> body) async => reportBodies.add(body);
  @override
  Future<void> denyReport(String id, {required bool denied}) async => calls.add('deny $denied');
  @override
  Future<void> followReport(String id, String action) async => calls.add('report $action');
  @override
  Future<void> withdrawReport(String id) async => calls.add('report withdraw');
  @override
  Future<void> reviewRefusal(String id, {required bool restore}) async => calls.add('refusal $restore');

  @override
  Future<Map<String, dynamic>?> currentOutingJson() async {
    _outingNet();
    return outing;
  }

  @override
  Future<Map<String, dynamic>> startOutingJson(String planId) async => outing = outingFixture;
  @override
  Future<Map<String, dynamic>> setOutingStepJson(String id, int step, int version) async {
    _outingNet();
    calls.add('outingStep $step');
    return outing = {...outing!, 'step': step};
  }

  @override
  Future<Replan> replanOuting(String id, Map<String, dynamic> body) async {
    _outingNet();
    replanBodies.add(body);
    return Replan.fromJson((_outing[body['tripMinutes'] == null ? 'none' : 'taxi'] as Map).cast());
  }

  @override
  Future<Map<String, dynamic>> applyOutingJson(String id, String proposalId, int version) async {
    calls.add('outingApply $proposalId');
    return outing = (_outing['after'] as Map).cast<String, dynamic>();
  }

  @override
  Future<Map<String, dynamic>> restoreOutingJson(String id, int number, int version) async {
    calls.add('outingRestore $number');
    return outing = outingFixture;
  }

  @override
  Future<Map<String, dynamic>> setOutingRemindersJson(String id, bool on) async => outing = {...outing!, 'remindersOn': on};
  @override
  Future<Map<String, dynamic>> endOutingJson(String id) async => outing = {...outing!, 'state': 'ENDED'};

  /// « Que demander au lieu ? » : réponse réelle du serveur sur un lieu fictif.
  late Map<String, dynamic> questionsJson = fixture('plan_questions');
  final List<Map<String, dynamic>> answerBodies = [];
  @override
  Future<PlanQuestions> planQuestions(String id) async => PlanQuestions.fromJson(questionsJson);
  @override
  Future<void> addPlanAnswer(String id, Map<String, dynamic> body) async => answerBodies.add(body);
  @override
  Future<void> updatePlanAnswer(String id, String answerId, Map<String, dynamic> body) async => answerBodies.add({'id': answerId, ...body});
  @override
  Future<void> deletePlanAnswer(String id, String answerId) async {
    calls.add('deletePlanAnswer $answerId');
    questionsJson = {...questionsJson, 'answers': <dynamic>[]};
  }

  /// Idées de sortie : réponses réelles du serveur, dans une ville fictive.
  final List<Map<String, dynamic>> ideaBodies = [];
  bool noIdeas = false;
  ApiException? ideasError;
  late Map<String, dynamic> ideasFixture = fixture('ideas');
  IdeaSettings? savedIdeaSettings;
  @override
  Future<IdeasResult> searchIdeas(Map<String, dynamic> body) async {
    ideaBodies.add(body);
    if (ideasError != null) throw ideasError!;
    return IdeasResult.fromJson(ideasFixture[noIdeas ? 'empty' : 'found'] as Map<String, dynamic>);
  }

  /// « J'ai 2 heures » : réponses du serveur, choisies selon la demande.
  final List<Map<String, dynamic>> timeBodies = [];
  String Function(Map<String, dynamic> body) timeCase = (_) => 'found';
  @override
  Future<Spontaneous> spontaneous(Map<String, dynamic> body) async {
    timeBodies.add(body);
    if (ideasError != null) throw ideasError!;
    return Spontaneous.fromJson(fixture('spontaneous')[timeCase(body)] as Map<String, dynamic>);
  }

  /// F19 : réponses réelles du serveur (voyage fictif Nancy–Lyon). `late` : train arrivé après l'heure des clés.
  /// F22 : portes d'un lieu, dans test/fixtures/accesses.json (réponses réelles du serveur).
  String accessCase = 'blocked';
  ApiException? accessError;
  final accessChanges = <Map<String, dynamic>>[], accessQueries = <AccessQuery>[];
  @override
  Future<Accesses> accesses(AccessQuery q) async {
    accessQueries.add(q);
    return Accesses.fromJson(fixture('accesses')[accessCase] as Map<String, dynamic>);
  }
  @override
  Future<void> changeAccess(String placeId, int version, Map<String, dynamic> change) async {
    if (accessError != null) throw accessError!;
    accessChanges.add({'version': version, ...change});
  }
  /// F24 : sauvegarde des phrases. Par défaut, rien n'est encore sauvegardé.
  SavedPhrases savedBoard = (version: 0, board: null);
  ApiException? phrasesError;
  final phraseSaves = <({int version, PhraseBoard board})>[];
  @override
  Future<SavedPhrases> phrases() async {
    if (phrasesError != null) throw phrasesError!;
    return savedBoard;
  }

  @override
  Future<SavedPhrases> savePhrases(int version, PhraseBoard b) async {
    if (phrasesError case final e?) {
      if (e.code == 'phrases_changed') phrasesError = null;
      throw e;
    }
    phraseSaves.add((version: version, board: b));
    return savedBoard = (version: version + 1, board: b);
  }

  /// F23 : équipements, dans test/fixtures/equipment.json (réponses réelles du serveur). `list` : fauteuil léger utilisé.
  String equipmentCase = 'list';
  ApiException? equipmentError, breakdownError;
  final equipmentChanges = <Map<String, dynamic>>[];
  /// F25 : exemples du serveur. « sent » : dossier déposé ; « next » : dossier à préparer, même pièce.
  List<Piece>? pieceList;
  final pieceCalls = <(String, Object?)>[];
  Object? pieceError;
  void _pieceCall(String what, [Object? body]) {
    if (pieceError != null) throw pieceError!;
    pieceCalls.add((what, body));
  }

  static Map<String, dynamic> _adminFixture() {
    final raw = File('test/fixtures/admin_pieces.json').readAsStringSync(), j = jsonDecode(raw) as Map<String, dynamic>;
    final piece = ((j['pieces'] as Map)['items'] as List).first as Map, v = piece['versions'] as List;
    // Identifiants lisibles à la place de ceux tirés au hasard par le serveur.
    final names = {piece['id']: 'card', (v[0] as Map)['id']: 'v2', (v[1] as Map)['id']: 'v1', (j['sent'] as Map)['id']: 'sent', (j['next'] as Map)['id']: 'next'};
    return jsonDecode(names.entries.fold(raw, (s, e) => s.replaceAll(e.key as String, e.value))) as Map<String, dynamic>;
  }

  Map<String, dynamic> _pieceJson() => ((_adminFixture()['pieces'] as Map)['items'] as List).first as Map<String, dynamic>;
  @override
  Future<AdminCase> adminCase(String id) async => AdminCase.fromJson(_adminFixture()[id == 'sent' ? 'sent' : 'next'] as Map<String, dynamic>);
  @override
  Future<List<Piece>> pieces() async => pieceList ?? [Piece.fromJson(_pieceJson())];
  @override
  Future<Piece> addPiece(Map<String, dynamic> body) async {
    _pieceCall('add', body);
    return Piece.fromJson(_pieceJson());
  }

  @override
  Future<Piece> addPieceVersion(String id, Map<String, dynamic> version) async {
    _pieceCall('version', version);
    return Piece.fromJson(_pieceJson());
  }

  @override
  Future<void> setPieceDates(String id, String versionId, {String? issuedOn, String? validUntil}) async => _pieceCall('dates', (issuedOn, validUntil));
  @override
  Future<void> removePieceCopy(String id, String versionId) async => _pieceCall('uncopy', versionId);
  @override
  Future<void> deletePiece(String id) async => _pieceCall('delete', id);
  @override
  Future<void> setCasePiece(String caseId, String slot, String? pieceId) async => _pieceCall('slot', (slot, pieceId));
  @override
  Future<void> addCaseItem(String caseId, String kind, String label) async => _pieceCall('item', (kind, label));
  @override
  Future<void> addDeposit(String caseId, Map<String, dynamic> body) async => _pieceCall('deposit', body);
  /// F28 : étapes du widget, et copie d'un élément.
  List<WidgetStep> steps = [];
  int stepCalls = 0;
  @override
  Future<List<WidgetStep>> nextSteps() async {
    stepCalls++;
    return steps;
  }

  final itemExports = <(String, String)>[];
  ApiException? itemExportError;
  @override
  Future<ItemExport> exportItem(String id, DateTime startAt, String detail) async {
    itemExports.add((id, detail));
    if (itemExportError != null) throw itemExportError!;
    final title = detail == 'busy' ? 'Occupé' : 'Concert fictif';
    return (title: title, location: detail == 'place' ? 'Salle fictive' : null, start: startAt, end: startAt.add(const Duration(hours: 2)), timeZone: 'Europe/Paris', neutral: false, ics: 'BEGIN:VCALENDAR\r\nSUMMARY:$title\r\nEND:VCALENDAR\r\n');
  }

  /// F27 : réponses réelles du serveur. `costsKey` : costs, mine, before, currencies, empty ou outside.
  String costsKey = 'costs';
  ApiException? costsError;
  final costCalls = <(String, Map<String, dynamic>)>[];
  void Function(Map<String, dynamic> j)? costsEdit;
  Map<String, dynamic> costsJson() {
    final j = (jsonDecode(jsonEncode(fixture('costs')[costsKey])) as Map).cast<String, dynamic>();
    // Identifiant lisible à la place de celui tiré au hasard par le serveur.
    for (final e in (j['expenses'] as List? ?? const []).take(1)) {
      (e as Map)['id'] = 'depense';
    }
    costsEdit?.call(j);
    return j;
  }

  void _costCall(String what, Map<String, dynamic> body) {
    if (costsError != null) throw costsError!;
    costCalls.add((what, body));
  }

  @override
  Future<OutingCosts> outingCosts(String g, String o) async => OutingCosts.fromJson(costsJson());
  @override
  Future<void> changeOutingCosts(String g, String o, Map<String, dynamic> change) async => _costCall('change', change);
  @override
  Future<void> saveMyOutingCosts(String g, String o, Map<String, dynamic> body) async => _costCall('private', body);
  /// Forme de la réponse du serveur ; les parts sont celles de la recette.
  @override
  Future<CostPreview> previewOutingCost(String g, String o, Map<String, dynamic> expense, String? id) async {
    _costCall('preview', {'expense': expense, 'id': id});
    final e = ((costsJson()['expenses'] as List).first as Map)['current'] as Map;
    return costPreviewOf({'shares': e['shares'], 'totalText': e['text'], 'audience': ['Alba', 'Bilal', 'Cléo'], 'approved': ['Cléo']});
  }

  /// F26 : réponses réelles du serveur. `homeDetail` : home (à vérifier), blocked ou good.
  String homeDetail = 'home';
  ApiException? homeError, homeReadError;
  final homeCalls = <(String, Object?)>[];
  void Function(Map<String, dynamic> j)? homeEdit;
  static Map<String, dynamic> homeFixture(String k) {
    final j = fixture('homes'), raw = jsonEncode(j[k]);
    // Identifiants lisibles à la place de ceux tirés au hasard par le serveur.
    return jsonDecode(['home', 'blocked', 'good'].fold(raw, (s, e) => s.replaceAll((j[e] as Map)['id'] as String, e))) as Map<String, dynamic>;
  }

  void _homeCall(String what, [Object? body]) {
    if (homeError != null) throw homeError!;
    homeCalls.add((what, body));
  }

  @override
  Future<Map<String, dynamic>> homesJson(int? maxCents) async {
    homeCalls.add(('list', maxCents));
    if (homeReadError != null) throw homeReadError!;
    return {...homeFixture('list'), if (maxCents != null) 'hidden': 1};
  }

  @override
  Future<HomeSearch> homeSearch() async => HomeSearch.fromJson(homeFixture('search'));
  @override
  Future<Map<String, dynamic>> homeJson(String id) async {
    if (homeReadError != null) throw homeReadError!;
    final j = homeFixture(const {'blocked', 'good'}.contains(id) ? id : homeDetail);
    homeEdit?.call(j);
    return j;
  }

  @override
  Future<void> changeHomeSearch(int version, Map<String, dynamic> change) async => _homeCall('search', change);
  @override
  Future<void> changeHome(String id, int version, Map<String, dynamic> change) async => _homeCall('change', change);
  @override
  Future<String> createHome(Map<String, dynamic> body) async {
    _homeCall('create', body);
    return 'home';
  }

  List<AdFound> found = const [];
  @override
  Future<List<AdFound>> readAd(String text) async {
    _homeCall('read', text);
    return found;
  }

  @override
  Future<Map<String, dynamic>> sendHomeVisit(String id, Map<String, dynamic> body) async {
    _homeCall('visit', body);
    return homeFixture('home');
  }

  @override
  Future<void> deleteHome(String id) async => _homeCall('delete', id);
  EquipmentPreview? usedEquipment;
  /// Ajustements d'une réponse réelle, pour un cas précis.
  void Function(Map<String, dynamic> j)? equipmentEdit;
  Map<String, dynamic> _equip(String k) {
    final j = jsonDecode(jsonEncode(fixture('equipment')[k])) as Map<String, dynamic>;
    equipmentEdit?.call(j);
    return j;
  }

  @override
  Future<Equipment> equipment() async => Equipment.fromJson(_equip(equipmentCase));
  @override
  Future<void> changeEquipment(int version, Map<String, dynamic> change) async {
    if (equipmentError != null) throw equipmentError!;
    equipmentChanges.add({'version': version, ...change});
  }

  @override
  Future<EquipmentPreview> equipmentPreview(String id) async => EquipmentPreview.fromJson(_equip('preview'));
  @override
  Future<void> useEquipment(EquipmentPreview p) async {
    if (equipmentError != null) throw equipmentError!;
    usedEquipment = p;
  }

  @override
  Future<OutingPrep> outingPrep(String planId) async => OutingPrep.fromJson(_equip('outing'));
  @override
  Future<Map<String, dynamic>> breakdownJson(String? planId) async {
    if (breakdownError != null) throw breakdownError!;
    return _equip('breakdown');
  }
  /// F21 : état de la demande, dans test/fixtures/requests.json (réponses réelles du serveur).
  String requestCase = 'partial', readingCase = 'read';
  ApiException? requestError;
  final requestChanges = <Map<String, dynamic>>[];
  RequestFile _request() => RequestFile.fromJson(fixture('requests')[requestCase] as Map<String, dynamic>);
  @override
  Future<List<RequestBrief>> requests() async => requestCase == 'none' ? [] : [for (final r in fixture('requests')['list'] as List) RequestBrief.fromJson((r as Map).cast())];
  @override
  Future<RequestFile> request(String id) async => _request();
  @override
  Future<RequestFile> createRequest(Map<String, dynamic> body) async {
    requestChanges.add(body);
    requestCase = 'empty';
    return _request();
  }
  @override
  Future<ReplyReading> readReply(String id, String text) async => ReplyReading.fromJson(fixture('requests')[readingCase] as Map<String, dynamic>);
  @override
  Future<RequestFile> changeRequest(String id, int version, Map<String, dynamic> change) async {
    if (requestError != null) throw requestError!;
    requestChanges.add({'version': version, ...change});
    if (change['op'] == 'import') requestCase = 'partial';
    return _request();
  }
  @override
  Future<void> deleteRequest(String id) async => requestChanges.add({'deleted': id});
  /// F20 : état de la fiche de chambres, dans test/fixtures/lodgings.json (réponses réelles du serveur).
  String lodgingCase = 'compare';
  ApiException? lodgingError;
  final lodgingChanges = <Map<String, dynamic>>[];
  Map<String, dynamic> get _lodgingJson => fixture('lodgings')[lodgingCase] as Map<String, dynamic>;
  Lodging _lodging() => Lodging.fromJson(_lodgingJson);
  @override
  Future<List<LodgingBrief>> lodgings() async => lodgingCase == 'empty' ? [] : [for (final l in fixture('lodgings')['list'] as List) LodgingBrief.fromJson((l as Map).cast())];
  @override
  Future<Lodging> lodging(String id) async => _lodging();
  @override
  Future<Lodging> createLodging(Map<String, dynamic> body) async {
    lodgingChanges.add(body);
    return _lodging();
  }
  @override
  Future<Lodging> changeLodging(String id, int version, Map<String, dynamic> change) async {
    if (lodgingError != null) throw lodgingError!;
    lodgingChanges.add({'version': version, ...change});
    if (change['op'] == 'choose') lodgingCase = 'swapped';
    return _lodging();
  }
  @override
  Future<void> deleteLodging(String id) async => lodgingChanges.add({'deleted': id});
  String tripCase = 'late';
  ApiException? tripsError;
  final tripChanges = <Map<String, dynamic>>[];
  final tripDocs = <String, List<int>>{};
  int dossierCalls = 0;
  Map<String, dynamic> get tripsFixture => fixture('trips');
  T _trips<T>(T Function() f) => tripsError == null ? f() : throw tripsError!;
  @override
  Future<List<TripBrief>> trips() async => _trips(() => [for (final t in (tripsFixture['list'] as Map)['items'] as List) TripBrief.fromJson((t as Map).cast())]);
  @override
  Future<Trip> trip(String id) async => _trips(() => Trip.fromJson(tripsFixture[tripCase] as Map<String, dynamic>));
  @override
  Future<Trip> createTrip(Map<String, dynamic> body) async => _trips(() {
        tripChanges.add(body);
        tripCase = 'empty';
        return Trip.fromJson(tripsFixture['empty'] as Map<String, dynamic>);
      });
  @override
  Future<TripChange> changeTrip(String id, int version, Map<String, dynamic> change, {bool apply = false, bool acknowledge = false}) async => _trips(() {
        tripChanges.add({'version': version, 'change': change, 'apply': apply, 'acknowledge': acknowledge});
        final p = tripsFixture['preview'] as Map<String, dynamic>;
        // Seul un changement d'heure du train d'aller crée le problème de la recette.
        final bad = change['op'] == 'edit' && (change['item'] as Map)['end'] == '22:10';
        if (apply && bad) tripCase = 'late';
        return TripChange.fromJson({...p, 'applied': apply, 'trip': bad ? p['trip'] : tripsFixture[tripCase], 'change': bad ? p['change'] : {'added': [], 'solved': [], 'recalculated': 1, 'kept': 4, 'notes': []}});
      });
  @override
  Future<void> deleteTrip(String id) async => _trips(() => tripChanges.add({'deleted': id}));
  @override
  Future<Map<String, dynamic>> tripDossierJson(String id) async => _trips(() {
        dossierCalls++;
        return tripsFixture['dossier'] as Map<String, dynamic>;
      });
  @override
  Future<TripSummary> tripSummary(String id, {bool address = false, bool contact = false, bool assist = false}) async => _trips(() {
        final s = tripsFixture['summary'] as Map<String, dynamic>;
        return TripSummary.fromJson({...s, 'text': '${s['text']}${address ? '\n  1 rue Fictive' : ''}'});
      });
  @override
  Future<LateArrival> lateArrival(String id, String itemId) async => _trips(() => LateArrival.fromJson(tripsFixture['draft'] as Map<String, dynamic>));
  @override
  Future<void> addTripDocument(String id, {required String name, required List<int> bytes, String? itemId}) async => _trips(() => tripChanges.add({'name': name, 'size': bytes.length, 'itemId': itemId}));
  @override
  Future<List<int>> tripDocument(String id, String docId) async => _trips(() => utf8.encode('%PDF-1.4 billet fictif'));
  @override
  Future<void> deleteTripDocument(String id, String docId) async => _trips(() => tripChanges.add({'removed': docId}));

  @override
  Future<IdeaSettings> ideaSettings() async => savedIdeaSettings ?? IdeaSettings.fromJson(ideasFixture['settings'] as Map<String, dynamic>);
  @override
  Future<void> saveIdeaSettings(IdeaSettings s) async => savedIdeaSettings = s;
  @override
  Future<void> setIdeaCosts(String key, String title, Map<String, int?> costs) async => calls.add('ideaCosts:$costs');
  final List<DismissedIdea> dismissed = [];
  @override
  Future<List<DismissedIdea>> dismissedIdeas() async => dismissed;
  @override
  Future<void> dismissIdea(String key, String title, String reason) async {
    calls.add('dismiss:$reason');
    dismissed
      ..removeWhere((d) => d.key == key)
      ..add(DismissedIdea.fromJson({'key': key, 'title': title, 'reason': reason, 'reasonLabel': dismissReasons[reason], 'note': null}));
  }

  @override
  Future<void> restoreIdea(String key) async => dismissed.removeWhere((d) => d.key == key);

  ApiException? outingError;
  @override
  Future<OutingIntent> outingIntent(Map<String, Object?> body) async {
    intentBodies.add(body);
    if (outingError != null) throw outingError!;
    return OutingIntent.fromJson(intentJson!);
  }
  final intentBodies = <Map<String, Object?>>[];
  Map<String, dynamic>? intentJson;
  @override
  Future<OutingCheck> checkOuting(Map<String, dynamic> body) async {
    outingBodies.add(body);
    if (outingError != null) throw outingError!;
    return OutingCheck.fromJson(fixture('outing_checks')[outingScenario] as Map<String, dynamic>);
  }

  @override
  Future<Plan> saveOuting(Map<String, dynamic> body) async {
    calls.add('saveOuting:${body['proposalId']}');
    return Plan.fromJson({...fixture('plan_v8'), 'id': 'garde'});
  }

  /// Aides encore prévues, dites en réponse à l'annulation.
  List<Map<String, dynamic>> helpLeft = [];
  @override
  Future<Plan> cancelPlan(String id) async { calls.add('cancelPlan:$id'); return Plan.fromJson({...(planJson ??= fixture('plan'))..['status'] = 'CANCELLED', 'helpLeft': helpLeft}); }
  @override
  Future<Plan> plan(String id) async => Plan.fromJson(planJson ?? fixture(id == 'travel' ? 'plan_travel' : 'plan'));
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
  Future<Profile> profile() async => Profile.fromJson({
        ...fixture('profile'),
        if (!needsConsent) 'needsConsent': {'granted': false, 'version': null, 'acceptedAt': null, 'withdrawnAt': null},
      });
  bool needsConsent = true;
  @override
  Future<NeedsConsentText> needsConsentText() async => NeedsConsentText.fromJson(fixture('needs_consent'));
  @override
  Future<Profile> withdrawNeedsConsent() async {
    calls.add('withdrawNeedsConsent');
    needsConsent = false;
    return profile();
  }

  // ── Vague 8 ──
  /// Corps exacts envoyés au serveur (les anciens tests ne regardent que [calls]).
  final sent = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> feedback = [];
  @override
  Future<PrivacyText> privacyText() async => PrivacyText.fromJson(fixture('privacy'));
  @override
  Future<List<ConsentRecord>> consentHistory() async => [
        ConsentRecord.fromJson({'type': 'AI_EXTERNAL', 'version': '2026-12-27', 'granted': false, 'createdAt': '2026-12-26T09:00:00.000Z'}),
        ConsentRecord.fromJson({'type': 'NEEDS', 'version': '2026-12-25-2', 'granted': true, 'createdAt': '2026-12-25T09:00:00.000Z'}),
      ];
  @override
  Future<void> resetPassword({required String email, required String code, required String newPassword}) async => calls.add('resetPassword:$email:$code');
  @override
  Future<void> changePassword({required String currentPassword, required String newPassword}) async => calls.add('changePassword');
  @override
  Future<List<BetaFeedback>> myFeedback() async => feedback.map(BetaFeedback.fromJson).toList();
  @override
  Future<void> sendFeedback(Map<String, dynamic> body) async {
    calls.add('sendFeedback');
    sent.add(body);
  }
  @override
  Future<void> deleteFeedback(String id) async {
    calls.add('deleteFeedback:$id');
    feedback = [for (final f in feedback) if (f['id'] != id) f];
  }
  @override
  Future<BetaInbox> betaInbox({String? status}) async => BetaInbox.fromJson({
        'items': [for (final f in feedback) if (status == null || f['status'] == status) f],
        'counts': {for (final s in ['RECEIVED', 'IN_PROGRESS', 'DONE']) s: feedback.where((f) => f['status'] == s).length},
      });
  @override
  Future<void> setFeedbackStatus(String id, String status) async {
    calls.add('feedbackStatus:$id:$status');
    feedback = [for (final f in feedback) f['id'] == id ? {...f, 'status': status} : f];
  }
  @override
  Future<CalendarRange> calendar(DateTime from, DateTime to) async => CalendarRange.fromJson(fixture('calendar'));
  @override
  Future<List<PlaceSummary>> favorites() async => [];
  Map<String, dynamic>? nextReply;

  // ── Phase 3 ──
  bool offline = false;
  void _net() {
    if (offline) throw ApiException(null, 'offline', 'Impossible de joindre le serveur.');
  }

  @override
  Future<Map<String, dynamic>> agendaJson(DateTime from, DateTime to) async {
    calls.add('agenda');
    _net();
    return shiftDates(fixture('agenda'), weeksFromFixture(from)) as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> dayJson({String? date}) async {
    _net();
    return fixture('day');
  }

  @override
  Future<({String timeZone, bool lockScreenDetails, List<ReminderInfo> items})> reminders(DateTime from, DateTime to) async {
    _net();
    final r = shiftDates(fixture('reminders'), weeksFromFixture(from) + const Duration(days: 7)) as Map<String, dynamic>;
    return (
      timeZone: r['timeZone'] as String,
      lockScreenDetails: r['lockScreenDetails'] as bool,
      items: (r['reminders'] as List).map((e) => ReminderInfo.fromJson((e as Map).cast<String, dynamic>())).toList(),
    );
  }

  @override
  Future<void> resolveConflict(LifeResolution r) async => calls.add('resolve:${r.target['type']}:${r.target['id'] ?? r.target['routineId']}');
  @override
  Future<void> skipOccurrence(String routineId, String date, {bool confirmPrescribed = false}) async => calls.add('skip:$routineId:$date${confirmPrescribed ? ':confirm' : ''}');
  @override
  Future<void> createEvent(Map<String, dynamic> body) async => calls.add('createEvent:${body['title']}:${body['prepMinutes']}:${body['helperId']}');
  @override
  Future<void> updateEvent(String id, Map<String, dynamic> body, {bool confirmPrescribed = false}) async => calls.add('updateEvent:$id:${body['startAt']}');
  @override
  Future<List<LifeRoutine>> routines() async => (fixture('routines')['items'] as List).map((e) => LifeRoutine.fromJson((e as Map).cast<String, dynamic>())).toList();
  @override
  Future<void> saveRoutine(Map<String, dynamic> body, {String? id, bool confirmPrescribed = false}) async => calls.add('saveRoutine:${body['title']}:${body['freq']}:${body['byWeekday']}');
  @override
  Future<List<HelperPerson>> helpers() async => (fixture('helpers')['items'] as List).map((e) => HelperPerson.fromJson((e as Map).cast<String, dynamic>())).toList();
  @override
  Future<void> saveHelper(Map<String, dynamic> body, {String? id}) async => calls.add('saveHelper:${body['name']}:${(body['availabilities'] as List).length}');
  @override
  Future<List<ShareInfo>> lifeShares() async => (fixture('life_shares')['items'] as List).map((e) => ShareInfo.fromJson((e as Map).cast<String, dynamic>())).toList();
  @override
  Future<CreatedShare> createLifeShare(Map<String, dynamic> body) async {
    calls.add('createLifeShare:${body['kind']}:${(body['categories'] as List).join(',')}:${body['detail']}');
    return CreatedShare.fromJson({'id': 'x', 'url': 'http://10.0.2.2:3000/s/jeton-de-test-0123456789', 'expiresAt': DateTime.now().add(const Duration(days: 3)).toUtc().toIso8601String()});
  }

  @override
  Future<void> revokeLifeShare(String id) async => calls.add('revokeLifeShare:$id');
  @override
  Future<PassData> pass() async {
    _net();
    return PassData.fromJson(fixture('pass'));
  }

  @override
  Future<PassData> savePass(PassContent c) async {
    calls.add('savePass:${c.toJson()['access']}');
    return PassData.fromJson({'content': c.toJson(), 'updatedAt': DateTime.now().toUtc().toIso8601String(), 'warnings': const []});
  }

  @override
  Future<Map<String, dynamic>> passSuggestions() async => {'mobility': {'modes': ['electric_wheelchair']}, 'access': {'needs': ['elevator']}, 'support': {'needs': []}};
  Map<String, dynamic>? nextPreview;
  @override
  Future<PassPreview> passPreview(List<String> sections) async {
    calls.add('passPreview:${sections.join(',')}');
    final p = nextPreview ?? fixture('pass_preview');
    nextPreview = null;
    return PassPreview.fromJson(p);
  }

  @override
  Future<CreatedShare> createPassShare(List<String> sections, {required int minutes, String? label, bool acknowledgeSensitive = false}) async {
    calls.add('createPassShare:${sections.join(',')}:$minutes${acknowledgeSensitive ? ':ack' : ''}');
    return CreatedShare.fromJson({'id': 'share-1', 'url': 'http://10.0.2.2:3000/p/jeton-de-test-0123456789', 'expiresAt': DateTime.now().add(Duration(minutes: minutes)).toUtc().toIso8601String()});
  }

  @override
  Future<List<ShareInfo>> passShares() async => (fixture('pass_shares')['items'] as List).map((e) => ShareInfo.fromJson((e as Map).cast<String, dynamic>())).toList();
  @override
  Future<void> revokePassShare(String id) async => calls.add('revokePassShare:$id');

  @override
  Future<({String conversationId, ChatMessage reply, String engine, bool localOnly})> sendMessage(String message, {String? conversationId, String? planId}) async {
    calls.add('chat:$message');
    if (planId != null) calls.add('chatPlan:$planId');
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

/// Voix et position du téléphone : rien ne sort de l'essai.
class FakeVoice implements LocalVoice {
  bool ready;
  final said = <String>[];
  int stops = 0;
  FakeVoice({this.ready = true});
  @override
  Future<bool> available() async => ready;
  @override
  Future<bool> speak(String text) async {
    if (ready) said.add(text);
    return ready;
  }

  @override
  Future<void> stop() async => stops++;
}

class FakeLocator implements Locator {
  final Fix? fix;
  final NoFix? why;
  int asked = 0;
  FakeLocator({this.fix, this.why = NoFix.off});
  @override
  Future<(Fix?, NoFix?)> once() async {
    asked++;
    return (fix, fix == null ? why : null);
  }
}

/// Lecture simulée : le « document » est son propre texte. « abîmé » et « verrou » échouent comme le vrai moteur (voir papers_test.dart).
class FakePapers implements Papers {
  final bound = <List<Paper>>[];
  @override
  Future<Paper> prepare(Uint8List bytes, String mime) async {
    final text = utf8.decode(bytes);
    if (text.contains('abîmé')) throw const PaperException(PaperTrouble.unreadable);
    if (text.contains('verrou')) throw const PaperException(PaperTrouble.locked);
    return (bytes: bytes, mime: mime == 'application/pdf' ? mime : 'image/jpeg', pages: 2, text: text);
  }

  @override
  Future<Uint8List> bind(List<Paper> parts) async {
    bound.add(parts);
    return Uint8List.fromList(utf8.encode('%PDF assemblé ${parts.length}'));
  }

  @override
  Future<PaperPages> open(Uint8List pdf) async => _FakePages();
}

class _FakePages implements PaperPages {
  @override
  int get count => 2;
  @override
  double ratio(int page) => 0.7;
  @override
  Future<ui.Image> render(int page, int width) => Completer<ui.Image>().future;
  @override
  Future<void> close() async {}
}

class FakeLock implements PhoneLock {
  bool present, opens;
  int asked = 0;
  FakeLock({this.present = true, this.opens = true});
  @override
  Future<bool> available() async => present;
  @override
  Future<bool> unlock(String reason) async {
    asked++;
    return opens;
  }
}

class Harness {
  final FakeRepository repo;
  final ProviderContainer container;
  final MemoryOfflineCache cache;
  final RecordingReminderScheduler reminders;
  final RecordingTogetherAlerts alerts;
  final RecordingPushGateway push;
  final MemoryPrivateFiles files;
  Harness(this.repo, this.container, this.cache, this.reminders, this.alerts, this.push, this.files);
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
  int minAge = 15,
  AuthController Function()? authOverride,
  ({String app, String android})? appInfo,
  FakeRepository? repoOverride,
  bool pushSupported = false,
  TicketPicker? ticketPicker,
  LocalVoice? voice,
  Locator? locator,
  Papers? papers,
  PhoneLock? lock,
  PiecePicker? piecePicker,
  PhotoPicker? photoPicker,
  List<String>? sharedTexts,
  FileSharer? sharer,
  Future<bool> Function(String? phone, String text)? openMessages,
  MemoryOfflineCache? offline,
  bool seuil = false,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  final storage = MemoryTokenStorage();
  if (signedIn) await storage.write(access: 'a', refresh: 'r');
  final repo = repoOverride ?? FakeRepository();
  final cache = offline ?? MemoryOfflineCache();
  final files = MemoryPrivateFiles();
  final scheduler = RecordingReminderScheduler();
  final alerts = RecordingTogetherAlerts();
  final push = RecordingPushGateway(isSupported: pushSupported);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      sharedPrefsProvider.overrideWithValue(sp),
      seuilProvider.overrideWithValue(seuil),
      tokenStorageProvider.overrideWithValue(storage),
      repositoryProvider.overrideWithValue(repo),
      offlineCacheProvider.overrideWithValue(cache),
      localVoiceProvider.overrideWithValue(voice ?? FakeVoice()),
      papersProvider.overrideWithValue(papers ?? FakePapers()),
      phoneLockProvider.overrideWithValue(lock ?? FakeLock()),
      if (sharer != null) fileSharerProvider.overrideWithValue(sharer),
      if (photoPicker != null) homePhotoPickerProvider.overrideWithValue(photoPicker),
      if (sharedTexts != null) shareTextProvider.overrideWithValue((t) async => sharedTexts.add(t)),
      if (piecePicker != null) piecePickerProvider.overrideWithValue(piecePicker),
      locatorProvider.overrideWithValue(locator ?? FakeLocator()),
      openMessagesProvider.overrideWithValue(openMessages ?? (_, _) async => true),
      privateFilesProvider.overrideWithValue(files),
      reminderSchedulerProvider.overrideWithValue(scheduler),
      togetherAlertsProvider.overrideWithValue(alerts),
      pushGatewayProvider.overrideWithValue(push),
      serverWarmupProvider.overrideWith((ref) async => serverUp),
      authConfigProvider.overrideWith((ref) async => AuthConfig(inviteRequired: inviteRequired, minAge: minAge)),
      appInfoProvider.overrideWith((ref) async => appInfo),
      if (ticketPicker != null) ticketPickerProvider.overrideWithValue(ticketPicker),
      if (authOverride != null) authProvider.overrideWith(authOverride),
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
  return Harness(repo, container, cache, scheduler, alerts, push, files);
}

/// Vérifie les recommandations d'accessibilité natives Android/iOS et WCAG fournies par Flutter.
Future<void> expectAccessibleScreen(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(textContrastGuideline));
}
