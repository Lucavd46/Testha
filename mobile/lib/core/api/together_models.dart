import 'models.dart' show NeedCheck, Provenance;

Map<String, dynamic> _m(Object? v) => (v as Map).cast<String, dynamic>();
List<T> _l<T>(Object? v, T Function(Map<String, dynamic>) f) => (v as List? ?? const []).map((e) => f(_m(e))).toList();
DateTime _t(Object? v) => DateTime.parse(v as String).toLocal();

/// Les DTO Together n'exposent jamais le profil fonctionnel ni l'identifiant de compte.
class TogetherProfile {
  final String id;
  final String alias;
  final List<String> interests;
  final bool discoverable;
  const TogetherProfile({required this.id, required this.alias, required this.interests, this.discoverable = false});
  factory TogetherProfile.fromJson(Map<String, dynamic> j) => TogetherProfile(
    id: j['id'] as String,
    alias: j['alias'] as String,
    interests: (j['interests'] as List? ?? const []).cast<String>(),
    discoverable: j['discoverable'] == true,
  );
}

class TogetherConnection {
  final String id;
  final String state; // INCOMING | OUTGOING | FRIEND
  final TogetherProfile profile;
  /// Messages reçus et pas encore lus (compteur personnel, jamais montré à l'autre personne).
  final int unread;
  const TogetherConnection({required this.id, required this.state, required this.profile, this.unread = 0});
  factory TogetherConnection.fromJson(Map<String, dynamic> j) => TogetherConnection(
    id: j['id'] as String, state: j['state'] as String,
    profile: TogetherProfile.fromJson((j['profile'] as Map).cast<String, dynamic>()),
    unread: (j['unread'] as num?)?.toInt() ?? 0,
  );
}

class TogetherBlock {
  final String id;
  final String? alias;
  const TogetherBlock({required this.id, this.alias});
  factory TogetherBlock.fromJson(Map<String, dynamic> j) => TogetherBlock(id: j['id'] as String, alias: j['alias'] as String?);
}

class TogetherDashboard {
  final TogetherProfile? me;
  final List<TogetherConnection> connections;
  final List<TogetherBlock> blocks;
  /// Mesure de modération en cours, ou décision pas encore lue.
  final TogetherSanction? sanction;
  /// Âge déjà déclaré : il n'est demandé qu'une fois.
  final bool ageDeclared;
  final bool minor;
  final bool tooYoung;
  /// Profil antérieur aux règles en vigueur : à confirmer avant de continuer.
  final bool mustConfirm;
  /// Fonctions sociales pas encore ouvertes sur ce serveur : seuls la protection et l'effacement restent proposés.
  final bool closed;
  const TogetherDashboard({this.me, this.connections = const [], this.blocks = const [], this.sanction, this.ageDeclared = false, this.minor = false, this.tooYoung = false, this.mustConfirm = false, this.closed = false});
  /// Accès fermé par la modération : seuls le motif, le recours et l'effacement restent proposés.
  bool get locked => sanction != null && sanction!.active && const {'SUSPENSION', 'EXCLUSION'}.contains(sanction!.kind);
  factory TogetherDashboard.fromJson(Map<String, dynamic> j) => TogetherDashboard(
    me: j['me'] == null ? null : TogetherProfile.fromJson((j['me'] as Map).cast<String, dynamic>()),
    connections: (j['connections'] as List).map((v) => TogetherConnection.fromJson((v as Map).cast<String, dynamic>())).toList(),
    blocks: (j['blocks'] as List).map((v) => TogetherBlock.fromJson((v as Map).cast<String, dynamic>())).toList(),
    sanction: j['sanction'] == null ? null : TogetherSanction.fromJson(_m(j['sanction'])),
    ageDeclared: j['ageDeclared'] == true, minor: j['minor'] == true, tooYoung: j['tooYoung'] == true, mustConfirm: j['mustConfirm'] == true, closed: j['closed'] == true,
  );
}

/// Mesure de modération reçue. L'auteur du signalement et le modérateur ne sont jamais transmis.
class TogetherSanction {
  final String id;
  final String kind; // WARNING | RESTRICTION | SUSPENSION | EXCLUSION
  final String reason;
  final String? explanation;
  final DateTime createdAt;
  final DateTime? endsAt;
  final String state; // ACTIVE | ENDED | LIFTED
  final bool acknowledged;
  final bool canAppeal;
  final TogetherAppeal? appeal;
  /// Motif d'une levée anticipée décidée par la modération, hors réexamen.
  final String? liftReason;
  const TogetherSanction({required this.id, required this.kind, required this.reason, this.explanation, required this.createdAt, this.endsAt, this.state = 'ACTIVE', this.acknowledged = false, this.canAppeal = false, this.appeal, this.liftReason});
  bool get active => state == 'ACTIVE';
  factory TogetherSanction.fromJson(Map<String, dynamic> j) => TogetherSanction(
    id: j['id'] as String, kind: j['kind'] as String, reason: j['reason'] as String, explanation: j['explanation'] as String?,
    createdAt: _t(j['createdAt']), endsAt: j['endsAt'] == null ? null : _t(j['endsAt']), state: j['state'] as String,
    acknowledged: j['acknowledged'] == true, canAppeal: j['canAppeal'] == true, liftReason: j['liftReason'] as String?,
    appeal: j['appeal'] == null ? null : TogetherAppeal.fromJson(_m(j['appeal'])),
  );
}

class TogetherAppeal {
  final String status; // OPEN | UPHELD | OVERTURNED
  final String message;
  final String? reply;
  const TogetherAppeal({required this.status, required this.message, this.reply});
  factory TogetherAppeal.fromJson(Map<String, dynamic> j) => TogetherAppeal(status: j['status'] as String, message: j['message'] as String, reply: j['reply'] as String?);
}

/// Règles de la communauté, servies par l'API avec leur version.
class CommunityRules {
  final String version;
  final String title;
  final String intro;
  final List<({String title, List<String> items})> sections;
  const CommunityRules({required this.version, required this.title, required this.intro, required this.sections});
  factory CommunityRules.fromJson(Map<String, dynamic> j) => CommunityRules(
    version: j['version'] as String, title: j['title'] as String, intro: j['intro'] as String,
    sections: _l(j['sections'], (s) => (title: s['title'] as String, items: (s['items'] as List).cast<String>())),
  );
}

class TogetherDirectory {
  final List<TogetherProfile> items;
  final int? nextOffset;
  const TogetherDirectory({this.items = const [], this.nextOffset});
  factory TogetherDirectory.fromJson(Map<String, dynamic> j) => TogetherDirectory(
    items: (j['items'] as List).map((v) => TogetherProfile.fromJson((v as Map).cast<String, dynamic>())).toList(),
    nextOffset: (j['nextOffset'] as num?)?.toInt(),
  );
}

class TogetherMessage {
  final String id;
  final bool mine;
  final String content;
  final DateTime createdAt;
  const TogetherMessage({required this.id, required this.mine, required this.content, required this.createdAt});
  factory TogetherMessage.fromJson(Map<String, dynamic> j) => TogetherMessage(
    id: j['id'] as String, mine: j['mine'] == true, content: j['content'] as String, createdAt: DateTime.parse(j['createdAt'] as String),
  );
}

class TogetherOuting {
  final String id;
  final bool mine;
  final String title;
  final String location;
  final DateTime startAt;
  final String status;
  const TogetherOuting({required this.id, required this.mine, required this.title, required this.location, required this.startAt, required this.status});
  factory TogetherOuting.fromJson(Map<String, dynamic> j) => TogetherOuting(
    id: j['id'] as String, mine: j['mine'] == true, title: j['title'] as String, location: j['location'] as String,
    startAt: DateTime.parse(j['startAt'] as String), status: j['status'] as String,
  );
}

class TogetherThread {
  final TogetherProfile peer;
  final List<TogetherMessage> messages;
  final List<TogetherOuting> outings;
  final String? nextCursor;
  const TogetherThread({required this.peer, this.messages = const [], this.outings = const [], this.nextCursor});
  factory TogetherThread.fromJson(Map<String, dynamic> j) => TogetherThread(
    peer: TogetherProfile.fromJson((j['peer'] as Map).cast<String, dynamic>()),
    messages: (j['messages'] as List).map((v) => TogetherMessage.fromJson((v as Map).cast<String, dynamic>())).toList(),
    outings: (j['outings'] as List).map((v) => TogetherOuting.fromJson((v as Map).cast<String, dynamic>())).toList(),
    nextCursor: j['nextCursor'] as String?,
  );
}

class TogetherNextOuting {
  final String id;
  final String title;
  final DateTime startAt;
  const TogetherNextOuting({required this.id, required this.title, required this.startAt});
  factory TogetherNextOuting.fromJson(Map<String, dynamic> j) =>
      TogetherNextOuting(id: j['id'] as String, title: j['title'] as String, startAt: _t(j['startAt']));
}

class TogetherGroup {
  final String id;
  final String name;
  final TogetherProfile owner;
  final bool isOwner;
  final String state; // ACTIVE | INVITED
  final List<TogetherGroupMember> members;
  final List<TogetherGroupOuting> outings;
  final int unread;
  final bool muted;
  /// Accord donné pour ce groupe : mon pseudo apparaît parmi les personnes qui viennent.
  final bool showRsvp;
  final bool membersCanPropose;
  final int openPolls;
  final int memberCount;
  final TogetherNextOuting? nextOuting;
  /// ORGANIZER | PARTICIPANT | READER : un lecteur suit le groupe sans répondre ni écrire.
  final String myRole;
  const TogetherGroup({
    required this.id, required this.name, required this.owner, required this.isOwner, required this.state, this.members = const [], this.outings = const [],
    this.unread = 0, this.muted = false, this.showRsvp = false, this.membersCanPropose = false, this.openPolls = 0, this.memberCount = 0, this.nextOuting, this.myRole = 'PARTICIPANT',
  });
  bool get reader => myRole == 'READER';
  bool get canPropose => isOwner || (membersCanPropose && !reader);
  TogetherGroupMember? get me => members.where((m) => m.mine).firstOrNull;
  factory TogetherGroup.fromJson(Map<String, dynamic> j) => TogetherGroup(
    id: j['id'] as String, name: j['name'] as String, owner: TogetherProfile.fromJson(_m(j['owner'])),
    isOwner: j['isOwner'] == true, state: j['state'] as String,
    members: _l(j['members'], TogetherGroupMember.fromJson),
    outings: _l(j['outings'], TogetherGroupOuting.fromJson),
    unread: (j['unread'] as num?)?.toInt() ?? 0, muted: j['muted'] == true, showRsvp: j['showRsvp'] == true, membersCanPropose: j['membersCanPropose'] == true,
    openPolls: (j['openPolls'] as num?)?.toInt() ?? 0, memberCount: (j['memberCount'] as num?)?.toInt() ?? 0,
    nextOuting: j['nextOuting'] == null ? null : TogetherNextOuting.fromJson(_m(j['nextOuting'])),
    myRole: j['myRole'] as String? ?? 'PARTICIPANT',
  );
}

/// Information écrite par la personne et montrée à un seul groupe, avec son accord.
class TogetherShare {
  final String key; // ABOUT | AVAILABILITY | TRANSPORT | HELPFUL | CONTACT
  final String content;
  const TogetherShare(this.key, this.content);
  factory TogetherShare.fromJson(Map<String, dynamic> j) => TogetherShare(j['key'] as String, j['content'] as String);
}

class TogetherGroupMember {
  final String id;
  final TogetherProfile profile;
  final bool mine;
  final bool isOwner;
  final String state;
  final List<TogetherShare> shared;
  final bool reader;
  const TogetherGroupMember({required this.id, required this.profile, required this.mine, required this.isOwner, required this.state, this.shared = const [], this.reader = false});
  factory TogetherGroupMember.fromJson(Map<String, dynamic> j) => TogetherGroupMember(
    id: j['id'] as String, profile: TogetherProfile.fromJson(_m(j['profile'])),
    mine: j['mine'] == true, isOwner: j['isOwner'] == true, state: j['state'] as String,
    shared: _l(j['shared'], TogetherShare.fromJson), reader: j['role'] == 'READER',
  );
}

/// Fiche de lieu liée. « Inconnu » reste inconnu.
class TogetherPlace {
  final String id;
  final String name;
  final String city;
  final bool isDemo;
  final String accessLevel;
  const TogetherPlace({required this.id, required this.name, required this.city, this.isDemo = false, this.accessLevel = 'unknown'});
  factory TogetherPlace.fromJson(Map<String, dynamic> j) => TogetherPlace(
    id: j['id'] as String, name: j['name'] as String, city: j['city'] as String, isDemo: j['isDemo'] == true, accessLevel: j['accessLevel'] as String? ?? 'unknown',
  );
}

class TogetherGroupOuting {
  final String id;
  final String title;
  final String location;
  final DateTime startAt;
  final String status; // OPEN | PAST | CANCELLED
  final String? myDecision;
  final int going;
  final int notGoing;
  final bool canManage;
  final TogetherPlace? place;
  /// Personne qui propose la sortie ; nul si c'est moi ou si elle a quitté le groupe.
  final TogetherProfile? author;
  /// La sortie a changé depuis mon oui : la question est reposée.
  final bool reconfirm;
  final int toReconfirm;
  final String? meetingPoint;
  const TogetherGroupOuting({
    required this.id, required this.title, required this.location, required this.startAt, required this.status, this.myDecision,
    required this.going, required this.notGoing, this.canManage = false, this.place, this.author, this.reconfirm = false, this.toReconfirm = 0, this.meetingPoint,
  });
  bool get open => status == 'OPEN' && startAt.isAfter(DateTime.now());
  factory TogetherGroupOuting.fromJson(Map<String, dynamic> j) => TogetherGroupOuting(
    id: j['id'] as String, title: j['title'] as String, location: j['location'] as String,
    startAt: _t(j['startAt']), status: j['status'] as String,
    myDecision: j['myDecision'] as String?, going: (j['going'] as num).toInt(), notGoing: (j['notGoing'] as num).toInt(),
    canManage: j['canManage'] == true, place: j['place'] == null ? null : TogetherPlace.fromJson(_m(j['place'])),
    author: j['author'] == null ? null : TogetherProfile.fromJson(_m(j['author'])),
    reconfirm: j['reconfirm'] == true, toReconfirm: (j['toReconfirm'] as num?)?.toInt() ?? 0, meetingPoint: j['meetingPoint'] as String?,
  );
}

/// Comparaison du lieu avec mes propres besoins : reçue pour moi seul, jamais montrée au groupe.
class TogetherAccess {
  final String address;
  final Provenance? provenance;
  final List<NeedCheck> needs;
  final int openReports;
  const TogetherAccess({required this.address, this.provenance, this.needs = const [], this.openReports = 0});
  factory TogetherAccess.fromJson(Map<String, dynamic> j, {required bool isDemo}) => TogetherAccess(
    address: j['address'] as String? ?? '', provenance: j['provenance'] == null ? null : Provenance.fromJson(_m(j['provenance']), isDemo: isDemo),
    needs: _l(j['needs'], NeedCheck.fromJson), openReports: (j['openReports'] as num?)?.toInt() ?? 0,
  );
}

class TogetherTask {
  final String id;
  final String label;
  final bool done;
  final String? assignee;
  final bool mine;
  final bool canDelete;
  /// La personne qui s'en chargeait s'est retirée.
  final bool toReassign;
  const TogetherTask({required this.id, required this.label, this.done = false, this.assignee, this.mine = false, this.canDelete = false, this.toReassign = false});
  factory TogetherTask.fromJson(Map<String, dynamic> j) => TogetherTask(
    id: j['id'] as String, label: j['label'] as String, done: j['done'] == true, assignee: j['assignee'] as String?, mine: j['mine'] == true, canDelete: j['canDelete'] == true, toReassign: j['toReassign'] == true,
  );
}

class TogetherRideRequest {
  final String id;
  final String alias;
  final String state; // PENDING | ACCEPTED | DECLINED
  final String? profileId;
  const TogetherRideRequest({required this.id, required this.alias, required this.state, this.profileId});
  factory TogetherRideRequest.fromJson(Map<String, dynamic> j) =>
      TogetherRideRequest(id: j['id'] as String, alias: j['alias'] as String? ?? '', state: j['state'] as String, profileId: j['profileId'] as String?);
}

class TogetherRide {
  final String id;
  final String kind; // OFFER | NEED | TOGETHER
  final String alias;
  final bool mine;
  final String location;
  final int seats;
  final int seatsLeft;
  final String? note;
  final String? myRequest;
  final List<TogetherRideRequest> requests;
  final String? profileId;
  const TogetherRide({
    required this.id, required this.kind, required this.alias, this.mine = false, required this.location, this.seats = 1, this.seatsLeft = 1,
    this.note, this.myRequest, this.requests = const [], this.profileId,
  });
  factory TogetherRide.fromJson(Map<String, dynamic> j) => TogetherRide(
    id: j['id'] as String, kind: j['kind'] as String, alias: j['alias'] as String? ?? '', mine: j['mine'] == true, location: j['location'] as String,
    seats: (j['seats'] as num).toInt(), seatsLeft: (j['seatsLeft'] as num).toInt(), note: j['note'] as String?, myRequest: j['myRequest'] as String?,
    requests: _l(j['requests'], TogetherRideRequest.fromJson), profileId: j['profileId'] as String?,
  );
}

class TogetherOutingDetail {
  final TogetherGroupOuting outing;
  final String groupName;
  final TogetherAccess? access;
  final List<TogetherTask> tasks;
  final List<TogetherRide> rides;
  const TogetherOutingDetail({required this.outing, required this.groupName, this.access, this.tasks = const [], this.rides = const []});
  factory TogetherOutingDetail.fromJson(Map<String, dynamic> j) {
    final outing = TogetherGroupOuting.fromJson(j);
    return TogetherOutingDetail(
      outing: outing, groupName: j['groupName'] as String,
      access: j['access'] == null ? null : TogetherAccess.fromJson(_m(j['access']), isDemo: outing.place?.isDemo ?? false),
      tasks: _l(j['tasks'], TogetherTask.fromJson), rides: _l(j['rides'], TogetherRide.fromJson),
    );
  }
}

class TogetherGroupMessage {
  final String id;
  final bool mine;
  final String author;
  final String content;
  final DateTime createdAt;
  final bool canDelete;
  /// Profil de l'auteur, pour pouvoir le bloquer depuis son message.
  final String? profileId;
  const TogetherGroupMessage({required this.id, required this.mine, required this.author, required this.content, required this.createdAt, this.canDelete = false, this.profileId});
  factory TogetherGroupMessage.fromJson(Map<String, dynamic> j) => TogetherGroupMessage(
    id: j['id'] as String, mine: j['mine'] == true, author: j['author'] as String? ?? '', content: j['content'] as String,
    createdAt: _t(j['createdAt']), canDelete: j['canDelete'] == true, profileId: j['profileId'] as String?,
  );
}

class TogetherPollOption {
  final String id;
  final String label;
  final DateTime? startAt;
  final TogetherPlace? place;
  final int votes;
  final bool mine;
  const TogetherPollOption({required this.id, required this.label, this.startAt, this.place, this.votes = 0, this.mine = false});
  factory TogetherPollOption.fromJson(Map<String, dynamic> j) => TogetherPollOption(
    id: j['id'] as String, label: j['label'] as String, startAt: j['startAt'] == null ? null : _t(j['startAt']),
    place: j['place'] == null ? null : TogetherPlace.fromJson(_m(j['place'])), votes: (j['votes'] as num).toInt(), mine: j['mine'] == true,
  );
}

class TogetherPoll {
  final String id;
  final String kind; // ACTIVITY | PLACE | DATE
  final String title;
  final bool multiple;
  final bool closed;
  final bool canManage;
  final int voters;
  final List<TogetherPollOption> options;
  const TogetherPoll({required this.id, required this.kind, required this.title, this.multiple = true, this.closed = false, this.canManage = false, this.voters = 0, required this.options});
  factory TogetherPoll.fromJson(Map<String, dynamic> j) => TogetherPoll(
    id: j['id'] as String, kind: j['kind'] as String, title: j['title'] as String, multiple: j['multiple'] == true, closed: j['closed'] == true,
    canManage: j['canManage'] == true, voters: (j['voters'] as num).toInt(), options: _l(j['options'], TogetherPollOption.fromJson),
  );
}

class TogetherActivityItem {
  final String key;
  final String kind; // MESSAGE | CONTACT_INVITE | GROUP_INVITE | GROUP_MESSAGE | OUTING | RIDE_REQUEST | POLL | MEET | HELP_ASK | HELP_CHANGE | HELP_ANSWER
  final String title;
  final int count;
  final DateTime at;
  final String? connectionId;
  final String? groupId;
  final String? outingId;
  final String? meetId, consultId;
  /// Aide humaine : demande reçue, ou besoin auquel on vient de répondre.
  final String? askId, needId;
  const TogetherActivityItem({required this.key, required this.kind, required this.title, this.count = 1, required this.at, this.connectionId, this.groupId, this.outingId, this.meetId, this.consultId, this.askId, this.needId});
  factory TogetherActivityItem.fromJson(Map<String, dynamic> j) => TogetherActivityItem(
    key: j['key'] as String, kind: j['kind'] as String, title: j['title'] as String, count: (j['count'] as num).toInt(), at: _t(j['at']),
    connectionId: j['connectionId'] as String?, groupId: j['groupId'] as String?, outingId: j['outingId'] as String?, meetId: j['meetId'] as String?, consultId: j['consultId'] as String?,
    askId: j['askId'] as String?, needId: j['needId'] as String?,
  );
  /// Écran qui permet d'agir sur cet élément.
  String get route => switch (kind) {
    'MESSAGE' => '/together/thread/$connectionId',
    'GROUP_MESSAGE' => '/together/groups/$groupId/chat',
    'OUTING' || 'RIDE_REQUEST' => '/together/groups/$groupId/outings/$outingId',
    'POLL' => '/together/groups/$groupId?section=polls',
    'CONSULT' => '/together/groups/$groupId/consults/$consultId',
    'MEET' => '/together/groups/$groupId/meets/$meetId',
    'GROUP_INVITE' => '/together/groups/$groupId',
    'HELP_ASK' || 'HELP_CHANGE' => '/help/$askId',
    'HELP_ANSWER' => '/life/help/$needId',
    _ => '/together',
  };
}

class TogetherPrefs {
  final bool messages, groupMessages, invitations, outings, polls;
  /// Afficher pseudos et titres dans les notifications (désactivé par défaut : texte générique).
  final bool showDetails;
  final String? quietStart;
  final String? quietEnd;
  const TogetherPrefs({this.messages = true, this.groupMessages = true, this.invitations = true, this.outings = true, this.polls = true, this.showDetails = false, this.quietStart, this.quietEnd});
  factory TogetherPrefs.fromJson(Map<String, dynamic> j) => TogetherPrefs(
    messages: j['messages'] == true, groupMessages: j['groupMessages'] == true, invitations: j['invitations'] == true, outings: j['outings'] == true, polls: j['polls'] == true,
    showDetails: j['showDetails'] == true, quietStart: j['quietStart'] as String?, quietEnd: j['quietEnd'] as String?,
  );
  Map<String, Object?> toJson() => {
    'messages': messages, 'groupMessages': groupMessages, 'invitations': invitations, 'outings': outings, 'polls': polls,
    'showDetails': showDetails, 'quietStart': quietStart, 'quietEnd': quietEnd,
  };

  /// Heures calmes, y compris à cheval sur minuit (22:00 → 08:00).
  bool isQuietAt(DateTime now) {
    final a = quietStart, b = quietEnd;
    if (a == null || b == null || a == b) return false;
    final t = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    return a.compareTo(b) < 0 ? t.compareTo(a) >= 0 && t.compareTo(b) < 0 : t.compareTo(a) >= 0 || t.compareTo(b) < 0;
  }
}

class TogetherActivity {
  final List<TogetherActivityItem> items;
  final int unreadMessages;
  final TogetherPrefs prefs;
  const TogetherActivity({this.items = const [], this.unreadMessages = 0, this.prefs = const TogetherPrefs()});
  factory TogetherActivity.fromJson(Map<String, dynamic> j) => TogetherActivity(
    items: _l(j['items'], TogetherActivityItem.fromJson), unreadMessages: (j['unreadMessages'] as num).toInt(), prefs: TogetherPrefs.fromJson(_m(j['prefs'])),
  );
}

/// Notifications push. [available] : le serveur et l'application savent envoyer des notifications push. [active] : acceptées sur cet appareil.
class PushState {
  final bool available, active;
  const PushState({this.available = false, this.active = false});
  factory PushState.fromJson(Map<String, dynamic> j) => PushState(available: j['available'] == true, active: j['active'] == true);
}

// ── Vague 8 : invitations, « Qui voit quoi », récapitulatif, suggestions et suivi des signalements ──
class TogetherInvite {
  final String id;
  /// Pseudo du contact, ou nom du groupe.
  final String title;
  /// Personne concernée : qui m'invite, ou qui j'ai invité.
  final TogetherProfile person;
  /// Invitation que j'ai envoyée pour un groupe : l'identifiant qui permet de l'annuler.
  final String? memberId;
  final DateTime createdAt;
  const TogetherInvite({required this.id, required this.title, required this.person, this.memberId, required this.createdAt});
  static TogetherInvite _contact(Map<String, dynamic> j) {
    final p = TogetherProfile.fromJson(_m(j['profile']));
    return TogetherInvite(id: j['id'] as String, title: p.alias, person: p, createdAt: _t(j['createdAt']));
  }
  static TogetherInvite _group(Map<String, dynamic> j) => TogetherInvite(
    id: j['id'] as String, title: j['name'] as String, person: TogetherProfile.fromJson(_m(j['owner'] ?? j['profile'])), memberId: j['memberId'] as String?, createdAt: _t(j['createdAt']),
  );
}

class TogetherInvitations {
  final List<TogetherInvite> receivedContacts, receivedGroups, sentContacts, sentGroups;
  const TogetherInvitations({this.receivedContacts = const [], this.receivedGroups = const [], this.sentContacts = const [], this.sentGroups = const []});
  int get received => receivedContacts.length + receivedGroups.length;
  int get sent => sentContacts.length + sentGroups.length;
  factory TogetherInvitations.fromJson(Map<String, dynamic> j) {
    final r = _m(j['received']), s = _m(j['sent']);
    return TogetherInvitations(
      receivedContacts: _l(r['contacts'], TogetherInvite._contact), receivedGroups: _l(r['groups'], TogetherInvite._group),
      sentContacts: _l(s['contacts'], TogetherInvite._contact), sentGroups: _l(s['groups'], TogetherInvite._group),
    );
  }
}

typedef TogetherGroupVisibility = ({String id, String name, int memberCount, bool showRsvp, List<TogetherShare> shared});

/// Calculée par le serveur avec les mêmes données que celles envoyées aux autres.
class TogetherVisibility {
  final TogetherProfile preview;
  /// Choix fait, et résultat réel (le profil peut rester masqué, par exemple avant 18 ans).
  final bool directoryChosen, directoryListed;
  final List<String> contacts;
  final int pending;
  final List<TogetherGroupVisibility> groups;
  final String reviewName;
  final int reviewCount;
  const TogetherVisibility({required this.preview, this.directoryChosen = false, this.directoryListed = false, this.contacts = const [], this.pending = 0, this.groups = const [], required this.reviewName, this.reviewCount = 0});
  factory TogetherVisibility.fromJson(Map<String, dynamic> j) => TogetherVisibility(
    preview: TogetherProfile.fromJson(_m(j['preview'])), directoryChosen: _m(j['directory'])['chosen'] == true, directoryListed: _m(j['directory'])['listed'] == true,
    contacts: (j['contacts'] as List).cast<String>(), pending: (j['pending'] as num).toInt(),
    groups: _l(j['groups'], (g) => (id: g['id'] as String, name: g['name'] as String, memberCount: (g['memberCount'] as num).toInt(), showRsvp: g['showRsvp'] == true, shared: _l(g['shared'], TogetherShare.fromJson))),
    reviewName: _m(j['placeReviews'])['name'] as String, reviewCount: (_m(j['placeReviews'])['count'] as num).toInt(),
  );
}

/// Suivi d'un signalement : reçu, en cours ou traité. Rien sur la mesure ni sur l'autre personne.
class MyReport {
  final String id;
  /// Motif (membre) ou type (lieu).
  final String subject;
  final String? place;
  final String state; // RECEIVED | IN_PROGRESS | DONE
  final DateTime createdAt;
  final DateTime? closedAt;
  /// Lieux seulement : VISIBLE | EXPIRED | CLOSED | NOT_KEPT | IN_REVIEW.
  final String? outcome;
  final bool canResolve, canAppeal;
  const MyReport({required this.id, required this.subject, this.place, required this.state, required this.createdAt, this.closedAt, this.outcome, this.canResolve = false, this.canAppeal = false});
  factory MyReport.fromJson(Map<String, dynamic> j) => MyReport(
    id: j['id'] as String, subject: (j['reason'] ?? j['type']) as String, place: j['place'] == null ? null : _m(j['place'])['name'] as String,
    state: j['state'] as String, createdAt: _t(j['createdAt']), closedAt: j['closedAt'] == null ? null : _t(j['closedAt']),
    outcome: j['outcome'] as String?, canResolve: j['canResolve'] == true, canAppeal: j['canAppeal'] == true,
  );
}

typedef TogetherWaiting = ({String kind, String id, String title, DateTime? startAt});
typedef TogetherPollResult = ({String id, String title, int voters, List<TogetherPollOption> winners});

class TogetherSummaryOuting {
  final TogetherGroupOuting outing;
  /// Pseudos des personnes qui ont accepté d'être montrées, sans moi.
  final List<String> attendees;
  final int others;
  final List<TogetherTask> tasks;
  final List<TogetherRide> rides;
  const TogetherSummaryOuting({required this.outing, this.attendees = const [], this.others = 0, this.tasks = const [], this.rides = const []});
  factory TogetherSummaryOuting.fromJson(Map<String, dynamic> j) => TogetherSummaryOuting(
    outing: TogetherGroupOuting.fromJson(j), attendees: (j['attendees'] as List? ?? const []).cast<String>(), others: (j['others'] as num?)?.toInt() ?? 0,
    tasks: _l(j['tasks'], TogetherTask.fromJson), rides: _l(j['rides'], TogetherRide.fromJson),
  );
}

class TogetherSummary {
  final String groupName;
  final List<TogetherWaiting> waiting;
  final List<TogetherSummaryOuting> confirmed, upcoming, cancelled;
  final List<TogetherPollResult> closedPolls;
  const TogetherSummary({required this.groupName, this.waiting = const [], this.confirmed = const [], this.upcoming = const [], this.cancelled = const [], this.closedPolls = const []});
  factory TogetherSummary.fromJson(Map<String, dynamic> j) => TogetherSummary(
    groupName: j['groupName'] as String,
    waiting: _l(j['waiting'], (w) => (kind: w['kind'] as String, id: w['id'] as String, title: w['title'] as String, startAt: w['startAt'] == null ? null : _t(w['startAt']))),
    confirmed: _l(j['confirmed'], TogetherSummaryOuting.fromJson), upcoming: _l(j['upcoming'], TogetherSummaryOuting.fromJson), cancelled: _l(j['cancelled'], TogetherSummaryOuting.fromJson),
    closedPolls: _l(j['closedPolls'], (p) => (id: p['id'] as String, title: p['title'] as String, voters: (p['voters'] as num).toInt(),
      winners: _l(p['winners'], (o) => TogetherPollOption(id: '', label: o['label'] as String, startAt: o['startAt'] == null ? null : _t(o['startAt']), votes: (o['votes'] as num).toInt())))),
  );
}

class TogetherIdea {
  final String id;
  final String kind; // PLACE | EVENT
  final String why;
  final String title;
  final String location;
  final DateTime? startAt;
  /// Date sans heure publiée : l'heure reste à choisir.
  final bool allDay;
  final TogetherPlace? place;
  final bool isDemo;
  const TogetherIdea({required this.id, required this.kind, required this.why, required this.title, required this.location, this.startAt, this.allDay = false, this.place, this.isDemo = false});
  factory TogetherIdea.fromJson(Map<String, dynamic> j) => TogetherIdea(
    id: j['id'] as String, kind: j['kind'] as String, why: j['why'] as String, title: j['title'] as String, location: j['location'] as String? ?? '',
    startAt: j['startAt'] == null ? null : _t(j['startAt']), allDay: j['allDay'] == true, place: j['place'] == null ? null : TogetherPlace.fromJson(_m(j['place'])), isDemo: j['isDemo'] == true,
  );
}

class TogetherIdeas {
  final bool canPropose;
  final String? city;
  final String? cityFrom; // GROUP | PROFILE
  final String? missing; // INTERESTS | CITY
  final List<TogetherIdea> items;
  const TogetherIdeas({this.canPropose = false, this.city, this.cityFrom, this.missing, this.items = const []});
  factory TogetherIdeas.fromJson(Map<String, dynamic> j) => TogetherIdeas(
    canPropose: j['canPropose'] == true, city: j['city'] as String?, cityFrom: j['cityFrom'] as String?, missing: j['missing'] as String?, items: _l(j['items'], TogetherIdea.fromJson),
  );
}
