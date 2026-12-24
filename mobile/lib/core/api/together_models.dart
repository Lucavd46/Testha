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
