/// Contrats de « Quand est-ce qu'on peut tous sortir ? » (/together/groups/:id/consults).
/// Le serveur compare ; l'app affiche. Seul le calcul de mes plages libres se fait ici, sur l'appareil, à partir de mon planning.
library;

import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'outing_check.dart' show Json, wallClock;
import 'together_models.dart';

List<T> _l<T>(Object? v, T Function(Json) f) => [for (final x in v as List? ?? const []) f((x as Map).cast<String, dynamic>())];
String _two(int n) => n.toString().padLeft(2, '0');
String _iso(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

/// Plage libre : un jour, une heure de début, une heure de fin. Une fin égale ou antérieure au début est le lendemain.
class FreeRange implements Comparable<FreeRange> {
  final String date, from, to;
  const FreeRange(this.date, this.from, this.to);
  FreeRange.fromJson(Json j) : this(j['date'] as String, j['from'] as String, j['to'] as String);
  Json toJson() => {'date': date, 'from': from, 'to': to};
  bool get overnight => to.compareTo(from) <= 0;
  String get hours => overnight ? 'De $from à $to le lendemain' : 'De $from à $to';
  @override
  bool operator ==(Object other) => other is FreeRange && other.date == date && other.from == from && other.to == to;
  @override
  int get hashCode => Object.hash(date, from, to);
  @override
  int compareTo(FreeRange o) => '$date$from$to'.compareTo('${o.date}${o.from}${o.to}');
}

class FreeAnswer {
  final bool declined;
  final List<FreeRange> ranges;
  final int? travelMin;
  final String validFrom, validTo;
  FreeAnswer.fromJson(Json j)
      : declined = j['declined'] == true,
        ranges = _l(j['ranges'], FreeRange.fromJson),
        travelMin = j['travelMin'] as int?,
        validFrom = j['validFrom'] as String,
        validTo = j['validTo'] as String;
}

class CommonSlot {
  /// Instant exact envoyé par le serveur, renvoyé tel quel pour confirmer.
  final String instant;
  /// Heures du fuseau de mon profil, comme mes plages.
  final DateTime startAt, endAt;
  /// Fin de la plage commune.
  final DateTime until;
  /// ALL : tout le monde peut. REQUIRED : les personnes indispensables peuvent. WAITING : il manque une réponse. PARTIAL : une personne indispensable ne peut pas.
  final String kind;
  final String tradeOff;
  final int yes, total;
  final bool canConfirm;
  CommonSlot.fromJson(Json j)
      : instant = j['startAt'] as String,
        startAt = wallClock(j['startAt'])!,
        endAt = wallClock(j['endAt'])!,
        until = wallClock(j['until'])!,
        kind = j['kind'] as String,
        tradeOff = j['tradeOff'] as String,
        yes = j['yes'] as int,
        total = j['total'] as int,
        canConfirm = j['canConfirm'] == true;
}

typedef ConsultGuest = ({String memberId, String alias, bool me, bool required, String state});

class Consult {
  final String id, title, status, fromDay, toDay, groupName, myTimeZone;
  final int durationMin, people, waiting, declined;
  final TogetherProfile? author;
  final bool canManage, canAnswer, required;
  /// ALL_ANSWERED | WAITING | NO_COMMON ; nul une fois la consultation terminée.
  final String? state;
  final List<CommonSlot> proposals;
  final FreeAnswer? mine;
  /// Seulement pour la personne qui organise : qui a répondu, jamais quand elle est libre.
  final List<ConsultGuest>? guests;
  final String? outingId;
  Consult.fromJson(Json j)
      : id = j['id'] as String,
        title = j['title'] as String,
        status = j['status'] as String,
        fromDay = j['fromDay'] as String,
        toDay = j['toDay'] as String,
        groupName = j['groupName'] as String? ?? '',
        myTimeZone = j['myTimeZone'] as String,
        durationMin = j['durationMin'] as int,
        people = j['people'] as int,
        waiting = j['waiting'] as int,
        declined = j['declined'] as int,
        author = j['author'] == null ? null : TogetherProfile.fromJson((j['author'] as Map).cast<String, dynamic>()),
        canManage = j['canManage'] == true,
        canAnswer = j['canAnswer'] == true,
        required = j['required'] == true,
        state = j['state'] as String?,
        proposals = _l(j['proposals'], CommonSlot.fromJson),
        mine = j['mine'] == null ? null : FreeAnswer.fromJson((j['mine'] as Map).cast<String, dynamic>()),
        guests = j['guests'] == null ? null : _l(j['guests'], (g) => (memberId: g['memberId'] as String, alias: g['alias'] as String, me: g['me'] == true, required: g['required'] == true, state: g['state'] as String)),
        outingId = j['outingId'] as String?;
  bool get open => status == 'OPEN';
  bool get waitsForMe => canAnswer && mine == null;
  /// Jours de la période, du premier au dernier.
  List<DateTime> get days => daysOf(fromDay, toDay);
}

List<DateTime> daysOf(String from, String to) {
  final a = DateTime.parse(from), b = DateTime.parse(to);
  return [for (var d = a; !d.isAfter(b); d = DateTime(d.year, d.month, d.day + 1)) d];
}

bool _zones = false;
/// Heure affichée par une horloge du fuseau donné. Le téléphone peut être réglé ailleurs que le profil, en voyage par exemple.
DateTime wallIn(DateTime instant, String zone) {
  if (!_zones) { tzdata.initializeTimeZones(); _zones = true; }
  final t = tz.TZDateTime.from(instant, tz.getLocation(zone));
  return DateTime(t.year, t.month, t.day, t.hour, t.minute);
}

/// Plages libres d'après mon planning, calculées sur l'appareil. Ne rend que des heures : ni titre, ni lieu, ni catégorie n'en sortent.
/// [from] et [to] bornent la journée ; une plage plus courte que [minMinutes] n'aiderait personne et est écartée.
List<FreeRange> freeFromBusy(List<({DateTime start, DateTime end})> busy, List<DateTime> days, {required String from, required String to, required int minMinutes, DateTime? now}) {
  DateTime at(DateTime d, String hm, [int plus = 0]) => DateTime(d.year, d.month, d.day + plus, int.parse(hm.substring(0, 2)), int.parse(hm.substring(3)));
  // Quart d'heure : une heure ronde se lit mieux et dit moins de choses sur ce qui l'entoure.
  DateTime up(DateTime t) => t.minute % 15 == 0 && t.second == 0 && t.millisecond == 0 && t.microsecond == 0 ? t : DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % 15 + 15);
  DateTime down(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % 15);
  final sorted = [...busy]..sort((a, b) => a.start.compareTo(b.start));
  final out = <FreeRange>[];
  for (final d in days) {
    var cursor = at(d, from);
    final end = at(d, to, to.compareTo(from) <= 0 ? 1 : 0);
    if (now != null && now.isAfter(cursor)) cursor = now;
    void add(DateTime until) {
      final a = up(cursor), b = down(until);
      // Une plage appartient au jour où elle commence.
      if (b.difference(a).inMinutes >= minMinutes) out.add(FreeRange(_iso(a), '${_two(a.hour)}:${_two(a.minute)}', '${_two(b.hour)}:${_two(b.minute)}'));
    }
    for (final x in sorted) {
      if (!x.end.isAfter(cursor) || !x.start.isBefore(end)) continue;
      if (x.start.isAfter(cursor)) add(x.start);
      if (x.end.isAfter(cursor)) cursor = x.end;
    }
    if (cursor.isBefore(end)) add(end);
  }
  return out;
}
