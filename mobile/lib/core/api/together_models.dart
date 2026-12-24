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
  const TogetherConnection({required this.id, required this.state, required this.profile});
  factory TogetherConnection.fromJson(Map<String, dynamic> j) => TogetherConnection(
    id: j['id'] as String, state: j['state'] as String,
    profile: TogetherProfile.fromJson((j['profile'] as Map).cast<String, dynamic>()),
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
  const TogetherDashboard({this.me, this.connections = const [], this.blocks = const []});
  factory TogetherDashboard.fromJson(Map<String, dynamic> j) => TogetherDashboard(
    me: j['me'] == null ? null : TogetherProfile.fromJson((j['me'] as Map).cast<String, dynamic>()),
    connections: (j['connections'] as List).map((v) => TogetherConnection.fromJson((v as Map).cast<String, dynamic>())).toList(),
    blocks: (j['blocks'] as List).map((v) => TogetherBlock.fromJson((v as Map).cast<String, dynamic>())).toList(),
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


class TogetherGroup {
  final String id;
  final String name;
  final TogetherProfile owner;
  final bool isOwner;
  final String state;
  final List<TogetherGroupMember> members;
  final List<TogetherGroupOuting> outings;
  const TogetherGroup({required this.id, required this.name, required this.owner, required this.isOwner, required this.state, this.members = const [], this.outings = const []});
  factory TogetherGroup.fromJson(Map<String, dynamic> j) => TogetherGroup(
    id: j['id'] as String, name: j['name'] as String, owner: TogetherProfile.fromJson((j['owner'] as Map).cast<String, dynamic>()),
    isOwner: j['isOwner'] == true, state: j['state'] as String,
    members: (j['members'] as List? ?? const []).map((v) => TogetherGroupMember.fromJson((v as Map).cast<String, dynamic>())).toList(),
    outings: (j['outings'] as List? ?? const []).map((v) => TogetherGroupOuting.fromJson((v as Map).cast<String, dynamic>())).toList(),
  );
}

class TogetherGroupMember {
  final String id;
  final TogetherProfile profile;
  final bool mine;
  final bool isOwner;
  final String state;
  const TogetherGroupMember({required this.id, required this.profile, required this.mine, required this.isOwner, required this.state});
  factory TogetherGroupMember.fromJson(Map<String, dynamic> j) => TogetherGroupMember(
    id: j['id'] as String, profile: TogetherProfile.fromJson((j['profile'] as Map).cast<String, dynamic>()),
    mine: j['mine'] == true, isOwner: j['isOwner'] == true, state: j['state'] as String,
  );
}

class TogetherGroupOuting {
  final String id;
  final String title;
  final String location;
  final DateTime startAt;
  final String status;
  final String? myDecision;
  final int going;
  final int notGoing;
  const TogetherGroupOuting({required this.id, required this.title, required this.location, required this.startAt, required this.status, this.myDecision, required this.going, required this.notGoing});
  factory TogetherGroupOuting.fromJson(Map<String, dynamic> j) => TogetherGroupOuting(
    id: j['id'] as String, title: j['title'] as String, location: j['location'] as String,
    startAt: DateTime.parse(j['startAt'] as String), status: j['status'] as String,
    myDecision: j['myDecision'] as String?, going: (j['going'] as num).toInt(), notGoing: (j['notGoing'] as num).toInt(),
  );
}
