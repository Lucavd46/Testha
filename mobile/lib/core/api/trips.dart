/// Contrats des voyages (/trips). Le serveur calcule et contrôle ; l'app affiche.
/// Une durée `null` est inconnue, jamais comptée à zéro.
library;

import 'package:intl/intl.dart';
import 'lodgings.dart';
import 'outing_check.dart' show Json, wallClock;

DateTime dayOf(String s) => DateTime.parse(s);
String dayKey(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String dayText(String s) => DateFormat('EEEE d MMMM', 'fr_FR').format(dayOf(s)).replaceFirst(' 1 ', ' 1er ');
String dayTitle(String s) => toBeginningOfSentenceCase(dayText(s));
String nextDay(String s, [int n = 1]) => dayKey(DateTime.utc(dayOf(s).year, dayOf(s).month, dayOf(s).day + n));

/// « Du vendredi 15 au dimanche 17 janvier »
String spanDays(String a, String b) {
  if (a == b) return dayTitle(a);
  final same = a.substring(0, 7) == b.substring(0, 7);
  return 'Du ${same ? dayText(a).substring(0, dayText(a).lastIndexOf(' ')) : dayText(a)} au ${dayText(b)}';
}

class TripBrief {
  final String id, title, startsOn, endsOn;
  TripBrief.fromJson(Json j) : id = j['id'] as String, title = j['title'] as String, startsOn = j['startsOn'] as String, endsOn = j['endsOn'] as String;
}

class TripIssue {
  final String id, code, level, date, text;
  final List<String> itemIds;
  TripIssue.fromJson(Json j) : id = j['id'] as String, code = j['code'] as String, level = j['level'] as String, date = j['date'] as String, text = j['text'] as String, itemIds = (j['itemIds'] as List).cast();
  bool get blocking => level == 'blocking';
  bool get missing => level == 'missing';
}

class TripStep {
  final String kind, title;
  final String? itemId, travelText;
  final DateTime? startAt, endAt;
  final bool hasTravel;
  final int? travelMinutes;
  final bool published;
  TripStep.fromJson(Json j)
      : kind = j['kind'] as String,
        title = j['title'] as String,
        itemId = j['itemId'] as String?,
        startAt = wallClock(j['startAt']),
        endAt = wallClock(j['endAt']),
        hasTravel = j['travel'] != null,
        travelMinutes = (j['travel'] as Map?)?['minutes'] as int?,
        travelText = (j['travel'] as Map?)?['text'] as String?,
        published = (j['travel'] as Map?)?['basis'] == 'published';
}

class TripDay {
  final String date;
  final String? stayId;
  final List<TripStep> steps;
  TripDay.fromJson(Json j) : date = j['date'] as String, stayId = j['stayId'] as String?, steps = [for (final s in j['steps'] as List) TripStep.fromJson((s as Map).cast())];
}

/// Une étape : trajet, hébergement, activité ou aide. [json] garde la réponse entière, pour la renvoyer sans rien perdre.
class TripItem {
  final Json json;
  TripItem(this.json);
  String get id => json['id'] as String;
  String get kind => json['kind'] as String;
  String get title => json['title'] as String;
  String get date => json['date'] as String;
  String get start => json['start'] as String;
  String get end => json['end'] as String;
  String get endDate => json['endDate'] as String? ?? date;
  bool get fixed => json['fixed'] as bool;
  int? get travelMinutes => json['travelMinutes'] as int?;
  String? get address => json['address'] as String?;
  String? get note => json['note'] as String?;
  String? get until => json['until'] as String?;
  String? get who => json['who'] as String?;
  ({String name, String? phone})? get contact => switch (json['contact']) { final Map c => (name: c['name'] as String, phone: c['phone'] as String?), _ => null };
  Map? get _booking => json['booking'] as Map?;
  bool get booked => _booking?['state'] == 'booked';
  bool get toBook => _booking?['state'] == 'to_book';
  String? get refMasked => _booking?['refMasked'] as String?;
  /// Seulement dans le dossier.
  String? get ref => _booking?['ref'] as String?;
  Json? get original => (_booking?['original'] as Map?)?.cast();

  /// Corps d'un changement : la référence gardée sur le serveur n'est ni relue ni effacée.
  Json get body => {
        for (final e in json.entries) if (e.key != 'id' && e.key != 'booking') e.key: e.value,
        'booking': _booking == null ? null : {'state': _booking!['state'], 'keepRef': true},
      };
}

class TripDocument {
  final String id, name, mime;
  final String? itemId;
  final int size;
  TripDocument.fromJson(Json j) : id = j['id'] as String, name = j['name'] as String, mime = j['mime'] as String, itemId = j['itemId'] as String?, size = j['size'] as int;
  bool get image => mime.startsWith('image/');
  String get about => '${image ? 'Image' : 'PDF'}, ${size < 1024 * 1024 ? '${(size / 1024).ceil()} Ko' : '${(size / 1024 / 1024).toStringAsFixed(1).replaceFirst('.', ',')} Mo'}';
}

class Trip {
  final String id, title, startsOn, endsOn;
  final int version, marginMinutes;
  final int? homeMinutes;
  final bool inCalendar;
  final List<TripItem> items;
  final List<TripDay> days;
  final List<TripIssue> issues;
  final List<TripDocument> documents;
  final DateTime? leaveHome, home;
  /// Chambres vérifiées des nuits de ce voyage.
  final List<RoomSummary> rooms;
  Trip.fromJson(Json j)
      : id = j['id'] as String,
        title = j['title'] as String,
        startsOn = j['startsOn'] as String,
        endsOn = j['endsOn'] as String,
        version = j['version'] as int,
        marginMinutes = j['marginMinutes'] as int,
        homeMinutes = j['homeMinutes'] as int?,
        inCalendar = j['inCalendar'] as bool,
        items = [for (final i in j['items'] as List) TripItem((i as Map).cast())],
        days = [for (final d in j['days'] as List) TripDay.fromJson((d as Map).cast())],
        issues = [for (final i in j['issues'] as List) TripIssue.fromJson((i as Map).cast())],
        documents = [for (final d in j['documents'] as List) TripDocument.fromJson((d as Map).cast())],
        rooms = [for (final r in j['rooms'] as List? ?? const []) RoomSummary.fromJson((r as Map).cast())],
        leaveHome = wallClock(j['leaveHome']),
        home = wallClock(j['home']);
  RoomSummary? room(String itemId) => rooms.where((r) => r.brief.itemId == itemId).firstOrNull;
  TripItem? item(String? id) => items.where((i) => i.id == id).firstOrNull;
}

/// Effet d'un changement : ce qui apparaît, ce qui est réglé, ce qui a été recalculé et ce qui n'a pas bougé.
class TripChange {
  final bool applied;
  final Trip trip;
  final List<TripIssue> added, solved;
  final int recalculated, kept;
  final List<String> notes;
  TripChange.fromJson(Json j)
      : applied = j['applied'] as bool,
        trip = Trip.fromJson((j['trip'] as Map).cast()),
        added = [for (final i in (j['change'] as Map)['added'] as List) TripIssue.fromJson((i as Map).cast())],
        solved = [for (final i in (j['change'] as Map)['solved'] as List) TripIssue.fromJson((i as Map).cast())],
        recalculated = (j['change'] as Map)['recalculated'] as int,
        kept = (j['change'] as Map)['kept'] as int,
        notes = ((j['change'] as Map)['notes'] as List).cast();
}

class LateArrival {
  final String text, note;
  final ({String name, String? phone})? contact;
  LateArrival.fromJson(Json j)
      : text = j['text'] as String,
        note = j['note'] as String,
        contact = switch (j['contact']) { final Map c => (name: c['name'] as String, phone: c['phone'] as String?), _ => null };
}

class TripSummary {
  final String text;
  final List<String> left;
  TripSummary.fromJson(Json j) : text = j['text'] as String, left = (j['left'] as List).cast();
}
