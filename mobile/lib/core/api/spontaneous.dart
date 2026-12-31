/// Contrats de « J'ai 2 heures » (POST /ideas/spontaneous).
/// Une durée `null` est inconnue ; 0 est une réponse. L'app affiche, elle ne calcule rien.
library;

import 'ideas.dart' show BudgetView, OutingSubjectRoute;
import 'outing_check.dart' show Json, OutingStart, wallClock;

/// « 2 heures », « 1 h 30 », « 45 minutes ».
String spanText(int m) => m < 60 ? '$m minutes' : m % 60 == 0 ? '${m ~/ 60} heure${m == 60 ? '' : 's'}' : '${m ~/ 60} h ${'${m % 60}'.padLeft(2, '0')}';

/// Une hypothèse du calcul et sa provenance.
class TimeAssumption {
  final String field, label, source;
  final int? minutes;
  TimeAssumption.fromJson(Json j) : field = j['field'] as String, label = j['label'] as String, source = j['source'] as String, minutes = j['minutes'] as int?;
}

class TimeOption {
  final String key, title, venue, transport;
  final bool isDemo, ok;
  final DateTime startsAt;
  final DateTime? leaveHome, leaveStop, leaveBy, home;
  final int? onSiteMinutes;
  final String? returnText;
  final List<String> toCheck;
  final BudgetView budget;
  final Json check;
  TimeOption.fromJson(Json j)
      : key = j['key'] as String,
        title = j['title'] as String,
        venue = j['venue'] as String,
        transport = j['transport'] as String,
        isDemo = j['isDemo'] as bool,
        ok = j['verdict'] == 'ok',
        startsAt = wallClock(j['startsAt'])!,
        leaveHome = wallClock(j['leaveHome']),
        leaveStop = wallClock(j['leaveStop']),
        leaveBy = wallClock(j['leaveBy']),
        home = wallClock(j['home']),
        onSiteMinutes = j['onSiteMinutes'] as int?,
        returnText = j['returnText'] as String?,
        toCheck = (j['toCheck'] as List).cast(),
        budget = BudgetView.fromJson((j['budget'] as Map).cast()),
        check = (j['check'] as Map).cast();

  /// « Vérifier ma sortie » avec la même demande : ni l'heure ni les durées ne sont à ressaisir.
  String get route => OutingSubjectRoute.of(placeId: check['placeId'] as String?, eventId: check['eventId'] as String?, cultureEventId: check['cultureEventId'] as String?, date: check['date'] as String?, time: check['startTime'] as String?);
  OutingStart get start => OutingStart(door: (check['door'] as Map).cast(), transport: check['transport'] as String?);
}

/// Un seul changement, et ce qu'il débloque d'après un nouveau calcul du serveur.
class TimeUnlock {
  final String field, label;
  final Json change;
  final int count;
  final List<String> titles;
  TimeUnlock.fromJson(Json j) : field = j['field'] as String, label = j['label'] as String, change = (j['change'] as Map).cast(), count = j['count'] as int, titles = (j['titles'] as List).cast();
}

class Spontaneous {
  final String city, transport, note;
  final bool demo, demoAvailable, usualDepart, sameBack, withCompanion;
  final DateTime from, to;
  final DateTime? startsAt, leaveBy, homeBy;
  final int minutes, askedMinutes;
  final int? onSiteMinutes, capCents;
  final String? departLabel, departStop, backLabel, backStop;
  final List<String> notices;
  final List<TimeAssumption> assumptions;
  final List<({String field, String text, bool blocking})> questions;
  final List<TimeOption> options, toCheck;
  final List<({String title, String text})> excluded;
  final List<TimeUnlock> unlocks;

  Spontaneous.fromJson(Json j)
      : city = j['city'] as String,
        transport = j['transport'] as String,
        note = j['note'] as String,
        demo = j['dataset'] == 'demo',
        demoAvailable = j['demoAvailable'] as bool,
        from = wallClock((j['window'] as Map)['from'])!,
        to = wallClock((j['window'] as Map)['to'])!,
        minutes = (j['window'] as Map)['minutes'] as int,
        askedMinutes = (j['window'] as Map)['askedMinutes'] as int,
        onSiteMinutes = (j['window'] as Map)['onSiteMinutes'] as int?,
        startsAt = wallClock((j['window'] as Map)['startsAt']),
        leaveBy = wallClock((j['window'] as Map)['leaveBy']),
        homeBy = wallClock((j['window'] as Map)['homeBy']),
        usualDepart = (j['depart'] as Map)['usual'] as bool,
        departLabel = (j['depart'] as Map)['label'] as String?,
        departStop = (j['depart'] as Map)['stop'] as String?,
        sameBack = (j['back'] as Map)['same'] as bool,
        backLabel = (j['back'] as Map)['label'] as String?,
        backStop = (j['back'] as Map)['stop'] as String?,
        capCents = (j['budget'] as Map)['capCents'] as int?,
        withCompanion = (j['budget'] as Map)['withCompanion'] as bool,
        notices = (j['notices'] as List).cast(),
        assumptions = [for (final a in j['assumptions'] as List) TimeAssumption.fromJson((a as Map).cast())],
        questions = [for (final q in (j['questions'] as List).cast<Map>()) (field: q['field'] as String, text: q['text'] as String, blocking: q['blocking'] as bool)],
        options = [for (final o in j['options'] as List) TimeOption.fromJson((o as Map).cast())],
        toCheck = [for (final o in j['toCheck'] as List) TimeOption.fromJson((o as Map).cast())],
        excluded = [for (final e in (j['excluded'] as List).cast<Map>()) (title: e['title'] as String, text: e['text'] as String)],
        unlocks = [for (final u in j['unlocks'] as List) TimeUnlock.fromJson((u as Map).cast())];
}
