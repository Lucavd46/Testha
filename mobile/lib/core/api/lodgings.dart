/// Contrats des fiches de chambres (/lodgings). Les verdicts viennent du serveur ; l'app n'en déduit aucun.
library;

import 'outing_check.dart' show Json;

class LodgingBrief {
  final String id, name;
  final String? placeId, tripId, itemId, chosen, review;
  final int rooms;
  final List<String> problems, toAsk;
  LodgingBrief.fromJson(Json j)
      : id = j['id'] as String,
        name = j['name'] as String,
        placeId = j['placeId'] as String?,
        tripId = j['tripId'] as String?,
        itemId = j['itemId'] as String?,
        chosen = j['chosen'] as String?,
        review = j['review'] as String?,
        rooms = j['rooms'] as int,
        problems = (j['problems'] as List).cast(),
        toAsk = (j['toAsk'] as List).cast();
}

/// Résumé d'une chambre dans un dossier de voyage, lisible hors ligne.
class RoomSummary {
  final LodgingBrief brief;
  final List<({String label, String state, String text, String? why})> lines;
  RoomSummary.fromJson(Json j)
      : brief = LodgingBrief.fromJson(j),
        lines = [for (final l in (j['lines'] as List).cast<Map>()) (label: l['label'] as String, state: l['state'] as String, text: l['text'] as String, why: l['why'] as String?)];
}

class LodgingRoom {
  final String id, label;
  final List<String> problems, tight, toAsk;
  LodgingRoom.fromJson(Json j) : id = j['id'] as String, label = j['label'] as String, problems = (j['problems'] as List).cast(), tight = (j['tight'] as List).cast(), toAsk = (j['toAsk'] as List).cast();
}

class RoomCell {
  /// ok, tight, no, noted, unknown, old, photo, opposed.
  final String state, text;
  final String? why;
  final List<String> factIds;
  RoomCell.fromJson(Json j) : state = j['state'] as String, text = j['text'] as String, why = j['why'] as String?, factIds = (j['factIds'] as List).cast();
}

class RoomRow {
  final String key, kind, label;
  final bool building, custom, ignored;
  final Object? want;
  final String? wantText;
  final Map<String, RoomCell> cells;
  RoomRow.fromJson(Json j)
      : key = j['key'] as String,
        kind = j['kind'] as String,
        label = j['label'] as String,
        building = j['scope'] == 'building',
        custom = j['custom'] as bool,
        ignored = j['ignored'] as bool,
        want = j['want'],
        wantText = j['wantText'] as String?,
        cells = {for (final e in (j['cells'] as Map).entries) e.key as String: RoomCell.fromJson((e.value as Map).cast())};
  bool get measure => kind == 'min' || kind == 'max';
}

class RoomFact {
  final String id, key, text, sourceText, dayText;
  final String? roomId, by, note;
  final bool aside, old, readOnly;
  RoomFact.fromJson(Json j)
      : id = j['id'] as String,
        key = j['key'] as String,
        text = j['text'] as String,
        sourceText = j['sourceText'] as String,
        dayText = j['dayText'] as String,
        roomId = j['roomId'] as String?,
        by = j['by'] as String?,
        note = j['note'] as String?,
        aside = j['aside'] as bool,
        old = j['old'] as bool,
        readOnly = j['readOnly'] as bool;
}

class Lodging {
  final String id, name, note, marginText;
  final int version, marginMm;
  final String? placeId, tripId, chosenId, review, message;
  final List<LodgingRoom> rooms;
  final List<RoomRow> rows;
  final List<RoomFact> facts;
  final int questions;
  final ({String? phone, String? website})? contact;
  final bool isDemo;
  Lodging.fromJson(Json j)
      : id = j['id'] as String,
        name = j['name'] as String,
        note = j['note'] as String,
        marginText = j['marginText'] as String,
        version = j['version'] as int,
        marginMm = j['marginMm'] as int,
        placeId = j['placeId'] as String?,
        tripId = j['tripId'] as String?,
        chosenId = j['chosenId'] as String?,
        review = j['review'] as String?,
        message = j['message'] as String?,
        rooms = [for (final r in j['rooms'] as List) LodgingRoom.fromJson((r as Map).cast())],
        rows = [for (final r in j['rows'] as List) RoomRow.fromJson((r as Map).cast())],
        facts = [for (final f in j['facts'] as List) RoomFact.fromJson((f as Map).cast())],
        questions = (j['questions'] as List).length,
        contact = switch (j['contact']) { final Map c => (phone: c['phone'] as String?, website: c['website'] as String?), _ => null },
        isDemo = j['isDemo'] as bool;
  LodgingRoom? get chosen => rooms.where((r) => r.id == chosenId).firstOrNull;
  RoomRow? row(String key) => rows.where((r) => r.key == key).firstOrNull;
}
