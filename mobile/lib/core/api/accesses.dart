/// Contrats des portes d'un lieu (/accesses). L'aller et le retour sont jugés par le serveur, chacun à son heure.
library;

import 'outing_check.dart' show Json;

List<T> _list<T>(Object? v, T Function(Json) f) => [for (final x in v as List) f((x as Map).cast())];

/// ok, unknown ou no.
typedef PathLine = ({String state, String text, int? minutes, String? landmark, String kind});

class DoorOption {
  final String doorId, door, state;
  final List<String> reasons;
  final List<PathLine> lines;
  final int? minutes;
  DoorOption.fromJson(Json j)
      : doorId = j['doorId'] as String,
        door = j['door'] as String,
        state = j['state'] as String,
        reasons = (j['reasons'] as List).cast(),
        minutes = j['minutes'] as int?,
        lines = _list(j['lines'], (l) => (state: l['state'] as String, text: l['text'] as String, minutes: l['minutes'] as int?, landmark: l['landmark'] as String?, kind: l['kind'] as String));
}

class DoorRoute {
  final String way, state, title, text;
  final DoorOption? best;
  final List<DoorOption> options;
  DoorRoute.fromJson(Json j)
      : way = j['way'] as String,
        state = j['state'] as String,
        title = j['title'] as String,
        text = j['text'] as String,
        best = j['best'] == null ? null : DoorOption.fromJson((j['best'] as Map).cast()),
        options = _list(j['options'], DoorOption.fromJson);
}

class PathSection {
  final String text;
  final int? minutes;
  /// yes, no ou null (inconnu).
  final String? stepFree, landmark;
  final bool indoor;
  const PathSection({required this.text, this.minutes, this.stepFree, this.landmark, this.indoor = false});
  PathSection.fromJson(Json j) : text = j['text'] as String, minutes = j['minutes'] as int?, stepFree = j['stepFree'] as String?, landmark = j['landmark'] as String?, indoor = j['indoor'] as bool? ?? false;
}

/// D'où vient une information et jusqu'à quand elle compte.
mixin Provenance {
  Json get json;
  String get source => json['source'] as String;
  String get on => json['on'] as String;
  String? get validUntil => json['validUntil'] as String?;
  String? get note => json['note'] as String?;
  bool get readOnly => json['readOnly'] as bool;
  String get sourceText => json['sourceText'] as String;
  String get onText => json['onText'] as String;
  String get untilText => json['untilText'] as String;
}

class AccessLeg with Provenance {
  @override
  final Json json;
  final List<PathSection> sections;
  AccessLeg.fromJson(this.json) : sections = _list(json['sections'], PathSection.fromJson);
  String get id => json['id'] as String;
  String get end => json['end'] as String;
  String get way => json['way'] as String;
}

class AccessDoor with Provenance {
  @override
  final Json json;
  final List<AccessLeg> legs;
  AccessDoor.fromJson(this.json) : legs = _list(json['legs'], AccessLeg.fromJson);
  String get id => json['id'] as String;
  String get label => json['label'] as String;
  String get use => json['use'] as String;
  /// null : inconnus ; vide : toujours ouverte.
  List<({List<int> days, String from, String to})>? get hours => json['hours'] == null ? null : _list(json['hours'], (h) => (days: (h['days'] as List).cast<int>(), from: h['from'] as String, to: h['to'] as String));
  int? get steps => json['steps'] as int?;
  num? get sillCm => json['sillCm'] as num?;
  num? get widthCm => json['widthCm'] as num?;
  num? get slopePct => json['slopePct'] as num?;
  String? get worksUntil => json['worksUntil'] as String?;
  String? get meeting => json['meeting'] as String?;
  String get outState => json['outState'] as String;
  String get backState => json['backState'] as String;
}

class Accesses {
  final String placeId, placeName, date, dateText, outTime, backTime, note;
  final int version;
  final bool isDemo;
  final String? message, phone;
  final DoorRoute out, back;
  final List<({String id, String label, bool readOnly})> stops;
  final List<AccessDoor> doors;
  Accesses.fromJson(Json j)
      : placeId = (j['place'] as Map)['id'] as String,
        placeName = (j['place'] as Map)['name'] as String,
        isDemo = (j['place'] as Map)['isDemo'] as bool,
        phone = (j['place'] as Map)['phone'] as String?,
        version = j['version'] as int,
        date = j['date'] as String,
        dateText = j['dateText'] as String,
        outTime = j['outTime'] as String,
        backTime = j['backTime'] as String,
        note = j['note'] as String,
        message = j['message'] as String?,
        out = DoorRoute.fromJson((j['out'] as Map).cast()),
        back = DoorRoute.fromJson((j['back'] as Map).cast()),
        stops = _list(j['stops'], (s) => (id: s['id'] as String, label: s['label'] as String, readOnly: s['readOnly'] as bool? ?? false)),
        doors = _list(j['doors'], AccessDoor.fromJson);
  AccessDoor? door(String? id) => doors.where((d) => d.id == id).firstOrNull;
}

/// Lieu et heures à vérifier. Sans heure : celles du plan, sinon 20 h et 23 h.
typedef AccessQuery = ({String placeId, String? planId, String? date, String? out, String? back});
