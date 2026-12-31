/// Contrats de l'aide humaine : `/life/help` (mes besoins) et `/together/help` (demander, répondre).
/// Couverture, trous, chevauchements et effet sur le départ viennent du serveur : l'app les affiche.
library;

import 'outing_check.dart' show Json;

DateTime _t(Object? v) => DateTime.parse(v as String).toLocal();
DateTime? _tn(Object? v) => v == null ? null : _t(v);
Json _m(Object? v) => (v as Map).cast<String, dynamic>();
List<T> _l<T>(Object? v, T Function(Json) f) => [for (final x in v as List? ?? const []) f(_m(x))];

/// Une date d'aide. COVERED : quelqu'un vient. Tout autre état laisse le créneau à couvrir.
class HelpSlot {
  final String date;
  final DateTime startAt, endAt;
  /// Plage dans laquelle l'heure reste à choisir.
  final DateTime from, to;
  final bool moved;
  final String state; // COVERED | PROPOSED | PENDING | TO_COVER | SKIPPED
  final String? gap; // QUIT | ABSENT | MOVED
  final String? who, askId;
  /// Seulement dans la vue d'ensemble : besoin d'origine.
  final String? needId, title;
  HelpSlot.fromJson(Json j)
      : date = j['date'] as String, startAt = _t(j['startAt']), endAt = _t(j['endAt']), from = _t(j['from']), to = _t(j['to']), moved = j['moved'] as bool? ?? false,
        state = j['state'] as String? ?? 'PENDING', gap = j['gap'] as String?, who = (j['who'] as Map?)?['name'] as String?, askId = (j['who'] as Map?)?['askId'] as String?,
        needId = j['needId'] as String?, title = j['title'] as String?;
  bool get covered => state == 'COVERED';
  bool get flexible => to.difference(from) > endAt.difference(startAt);
  bool get past => !endAt.isAfter(DateTime.now());
}

/// Horaire proposé par la personne sollicitée. [lateMinutes] : l'aide finirait après le départ prévu.
class HelpProposal {
  final DateTime startAt, endAt, originalStartAt;
  final String? planId, planTitle;
  final DateTime? departure, suggested;
  final int lateMinutes;
  HelpProposal.fromJson(Json j)
      : startAt = _t(j['startAt']), endAt = _t(j['endAt']), originalStartAt = _t(j['originalStartAt']),
        planId = (j['departure'] as Map?)?['planId'] as String?, planTitle = (j['departure'] as Map?)?['title'] as String?,
        departure = _tn((j['departure'] as Map?)?['departure']), suggested = _tn((j['departure'] as Map?)?['suggested']), lateMinutes = ((j['departure'] as Map?)?['lateMinutes'] as num?)?.toInt() ?? 0;
}

class HelpAskInfo {
  final String id, name, state, connectionId;
  /// Nul : toute la série.
  final String? date;
  final DateTime replyBy;
  final HelpProposal? proposal;
  HelpAskInfo.fromJson(Json j)
      : id = j['id'] as String, name = j['name'] as String, connectionId = j['connectionId'] as String, state = j['state'] as String, date = j['date'] as String?, replyBy = _t(j['replyBy']),
        proposal = j['proposal'] == null ? null : HelpProposal.fromJson(_m(j['proposal']));
}

class HelpNeed {
  final String id, mode; // ASKED | NOTED
  final String? title, note, helperId, helperName, planId, planTitle, freq, recurrenceLabel, endsOn;
  final int interval, durationMinutes;
  final int? byMonthDay;
  final List<int> byWeekday;
  final String startsOn, windowStart, windowEnd;
  /// La sortie liée a été annulée : l'aide, elle, reste prévue tant que la personne ne l'annule pas.
  final bool past, planCancelled;
  final List<HelpSlot> slots;
  final List<HelpAskInfo> asks;
  HelpNeed.fromJson(Json j)
      : planCancelled = (j['plan'] as Map?)?['cancelled'] as bool? ?? false, id = j['id'] as String, mode = j['mode'] as String, title = j['title'] as String?, note = j['note'] as String?,
        helperId = (j['helper'] as Map?)?['id'] as String?, helperName = (j['helper'] as Map?)?['name'] as String?, planId = (j['plan'] as Map?)?['id'] as String?, planTitle = (j['plan'] as Map?)?['title'] as String?,
        freq = j['freq'] as String?, recurrenceLabel = j['recurrenceLabel'] as String?, endsOn = j['endsOn'] as String?, interval = (j['interval'] as num).toInt(), durationMinutes = (j['durationMinutes'] as num).toInt(),
        byMonthDay = (j['byMonthDay'] as num?)?.toInt(), byWeekday = [for (final d in j['byWeekday'] as List) (d as num).toInt()], startsOn = j['startsOn'] as String, windowStart = j['windowStart'] as String, windowEnd = j['windowEnd'] as String,
        past = j['past'] as bool? ?? false, slots = _l(j['slots'], HelpSlot.fromJson), asks = _l(j['asks'], HelpAskInfo.fromJson);
  String get label => title ?? 'Aide humaine';
  bool get noted => mode == 'NOTED';
}

class HelpOverview {
  final List<HelpNeed> items;
  final List<HelpSlot> gaps;
  final List<(HelpSlot, HelpSlot)> overlaps;
  HelpOverview.fromJson(Json j)
      : items = _l(j['items'], HelpNeed.fromJson), gaps = _l(_m(j['coverage'])['gaps'], HelpSlot.fromJson),
        overlaps = _l(_m(j['coverage'])['overlaps'], (o) => (HelpSlot.fromJson(_m(o['a'])), HelpSlot.fromJson(_m(o['b']))));
}

/// Demande telle que la lit la personne sollicitée : jamais la note, la sortie ni les autres demandes.
class ReceivedHelp {
  final String id, from, state;
  final String? task, recurrenceLabel, endsOn, windowStart, windowEnd, startTime;
  final bool series, cancelled;
  final int durationMinutes;
  final DateTime replyBy;
  final DateTime? startAt;
  final List<HelpSlot> slots;
  /// Mes propres engagements aux mêmes heures : calculés pour moi, jamais transmis.
  final List<({String date, String title, DateTime startAt, DateTime endAt})> clashes;
  ReceivedHelp.fromJson(Json j)
      : id = j['id'] as String, from = j['from'] as String, state = j['state'] as String, task = j['task'] as String?, recurrenceLabel = j['recurrenceLabel'] as String?, endsOn = j['endsOn'] as String?,
        windowStart = j['windowStart'] as String?, windowEnd = j['windowEnd'] as String?, startTime = j['startTime'] as String?, series = j['series'] as bool, cancelled = j['cancelled'] as bool? ?? false,
        durationMinutes = (j['durationMinutes'] as num).toInt(), replyBy = _t(j['replyBy']), startAt = _tn(j['startAt']), slots = _l(j['slots'], HelpSlot.fromJson),
        clashes = _l(j['clashes'], (c) => (date: c['date'] as String, title: c['title'] as String, startAt: _t(c['startAt']), endAt: _t(c['endAt'])));
  bool get waiting => state == 'PENDING' || state == 'PROPOSED';
}
