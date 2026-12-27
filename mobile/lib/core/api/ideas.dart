/// Contrats de « Trouver une sortie qui rentre dans ma journée » (POST /ideas/search).
/// Les montants sont en centimes. `null` est inconnu, 0 est une réponse : l'app n'additionne rien elle-même.
library;

import 'outing_check.dart' show Json, wallClock;

/// « 28 € », « 3,50 € ».
String euros(int cents) {
  final c = cents.abs();
  return '${cents < 0 ? '-' : ''}${c ~/ 100}${c % 100 == 0 ? '' : ',${'${c % 100}'.padLeft(2, '0')}'} €';
}

/// Saisie « 28 », « 28,5 » ou « 28.50 » en centimes. Vide : null. Texte non compris : -1.
int? centsOf(String text) {
  final t = text.trim().replaceAll('€', '').replaceAll(' ', '');
  if (t.isEmpty) return null;
  final m = RegExp(r'^(\d{1,4})(?:[.,](\d{1,2}))?$').firstMatch(t);
  if (m == null) return -1;
  final v = int.parse(m[1]!) * 100 + int.parse((m[2] ?? '0').padRight(2, '0'));
  return v > 200000 ? -1 : v;
}

class BudgetLine {
  final String line, label, source;
  final int? cents;
  BudgetLine.fromJson(Json j) : line = j['line'] as String, label = j['label'] as String, source = j['source'] as String, cents = j['cents'] as int?;
}

class BudgetView {
  /// within | over | incomplete | no_cap
  final String state, text;
  final List<BudgetLine> lines;
  final int knownCents;
  final int? capCents, leftCents, overCents;
  BudgetView.fromJson(Json j)
      : state = j['state'] as String,
        text = j['text'] as String,
        lines = [for (final l in j['lines'] as List) BudgetLine.fromJson((l as Map).cast())],
        knownCents = j['knownCents'] as int,
        capCents = j['capCents'] as int?,
        leftCents = j['leftCents'] as int?,
        overCents = j['overCents'] as int?;
}

class Idea {
  final String key, title, venue, city, date, startTime, transport, openingText, openingState, accessLevel;
  final String? placeId, eventId, cultureEventId, returnText;
  final double? lat, lon;
  final bool isDemo, favorite, ok, dismissed;
  final DateTime startsAt;
  final DateTime? leaveHome, leaveStop, backAtStop, home;
  final int? tripMinutes;
  final List<String> reasons, toCheck;
  final BudgetView budget;

  Idea.fromJson(Json j)
      : key = j['key'] as String,
        title = j['title'] as String,
        venue = j['venue'] as String,
        city = j['city'] as String,
        date = j['date'] as String,
        startTime = j['startTime'] as String,
        transport = j['transport'] as String,
        accessLevel = j['accessLevel'] as String,
        openingText = (j['opening'] as Map)['text'] as String,
        openingState = (j['opening'] as Map)['state'] as String,
        placeId = j['placeId'] as String?,
        eventId = j['eventId'] as String?,
        cultureEventId = j['cultureEventId'] as String?,
        returnText = j['returnText'] as String?,
        lat = (j['lat'] as num?)?.toDouble(),
        lon = (j['lon'] as num?)?.toDouble(),
        isDemo = j['isDemo'] as bool,
        favorite = j['favorite'] as bool,
        ok = j['verdict'] == 'ok',
        dismissed = j['dismissed'] as bool,
        startsAt = wallClock(j['startsAt'])!,
        leaveHome = wallClock(j['leaveHome']),
        leaveStop = wallClock(j['leaveStop']),
        backAtStop = wallClock(j['backAtStop']),
        home = wallClock(j['home']),
        tripMinutes = j['tripMinutes'] as int?,
        reasons = (j['reasons'] as List).cast(),
        toCheck = (j['toCheck'] as List).cast(),
        budget = BudgetView.fromJson((j['budget'] as Map).cast());

  /// « Vérifier ma sortie », avec le jour et l'heure de l'idée pour un lieu sans horaire imposé.
  String get checkRoute => cultureEventId != null
      ? OutingSubjectRoute.of(cultureEventId: cultureEventId)
      : eventId != null
          ? OutingSubjectRoute.of(placeId: placeId, eventId: eventId)
          : OutingSubjectRoute.of(placeId: placeId, date: date, time: startTime);
}

abstract final class OutingSubjectRoute {
  static String of({String? placeId, String? eventId, String? cultureEventId, String? date, String? time}) =>
      Uri(path: '/outing-check', queryParameters: {'placeId': ?placeId, 'eventId': ?eventId, 'cultureEventId': ?cultureEventId, 'date': ?date, 'time': ?time}).toString();
}

/// Ce qu'un filtre écarte, et le seul changement que la personne peut choisir. Null : rien à assouplir ici.
class IdeaBlocker {
  final String filter, label;
  final int count, aloneCount;
  final String? relaxLabel, fixedText;
  final Json? relax;
  IdeaBlocker.fromJson(Json j)
      : filter = j['filter'] as String,
        label = j['label'] as String,
        count = j['count'] as int,
        aloneCount = j['aloneCount'] as int,
        fixedText = j['fixedText'] as String?,
        relaxLabel = (j['relax'] as Map?)?['label'] as String?,
        relax = ((j['relax'] as Map?)?['change'] as Map?)?.cast();
}

class IdeaExcluded {
  final String key, title, venue;
  final bool isDemo;
  final List<String> reasons;
  IdeaExcluded.fromJson(Json j)
      : key = j['key'] as String,
        title = j['title'] as String,
        venue = j['venue'] as String,
        isDemo = j['isDemo'] as bool,
        reasons = [for (final r in j['reasons'] as List) (r as Map)['text'] as String];
}

class IdeasResult {
  final String city, note;
  final bool demo, demoAvailable, withCompanion;
  final String? untilTitle, departStop, returnBy;
  final DateTime? untilAt;
  final int? budgetCents, maxTripMinutes;
  final List<Idea> ideas;
  final List<IdeaExcluded> excluded;
  final List<IdeaBlocker> blockers;
  IdeasResult.fromJson(Json j)
      : city = j['city'] as String,
        note = j['note'] as String,
        demo = j['dataset'] == 'demo',
        demoAvailable = j['demoAvailable'] as bool,
        untilTitle = (j['until'] as Map?)?['title'] as String?,
        untilAt = wallClock((j['until'] as Map?)?['at']),
        departStop = j['departStop'] as String?,
        budgetCents = (j['applied'] as Map)['budgetCents'] as int?,
        maxTripMinutes = (j['applied'] as Map)['maxTripMinutes'] as int?,
        withCompanion = (j['applied'] as Map)['withCompanion'] as bool,
        returnBy = (j['applied'] as Map)['returnBy'] as String?,
        ideas = [for (final i in j['ideas'] as List) Idea.fromJson((i as Map).cast())],
        excluded = [for (final i in j['excluded'] as List) IdeaExcluded.fromJson((i as Map).cast())],
        blockers = [for (final i in j['blockers'] as List) IdeaBlocker.fromJson((i as Map).cast())];
}

class IdeaSettings {
  final int? budgetCents, reserveCents, maxTripMinutes;
  final Map<String, int?> costs;
  /// Raccourci « J'ai 2 heures » ; null : masqué.
  final int? quickMinutes;
  const IdeaSettings({this.quickMinutes = 120, this.budgetCents, this.reserveCents, this.maxTripMinutes, this.costs = const {}});
  IdeaSettings.fromJson(Json j)
      : budgetCents = j['budgetCents'] as int?,
        reserveCents = j['reserveCents'] as int?,
        maxTripMinutes = j['maxTripMinutes'] as int?,
        quickMinutes = j.containsKey('quickMinutes') ? j['quickMinutes'] as int? : 120,
        costs = (j['costs'] as Map).cast();
  Json toJson() => {'budgetCents': budgetCents, 'reserveCents': reserveCents, 'maxTripMinutes': maxTripMinutes, 'costs': costs, 'quickMinutes': quickMinutes};
}

class DismissedIdea {
  final String key, title, reason, reasonLabel;
  final String? note;
  DismissedIdea.fromJson(Json j) : key = j['key'] as String, title = j['title'] as String, reason = j['reason'] as String, reasonLabel = j['reasonLabel'] as String, note = j['note'] as String?;
}

/// Raisons d'écarter une idée ; mêmes identifiants que le serveur.
const dismissReasons = {
  'NOT_INTERESTED': 'Ça ne m’intéresse pas',
  'TOO_FAR': 'Trop loin',
  'TOO_EXPENSIVE': 'Trop cher',
  'NOT_ADAPTED': 'Pas adapté pour moi',
  'ALREADY_DONE': 'Déjà fait',
  'OTHER': 'Autre raison',
};
