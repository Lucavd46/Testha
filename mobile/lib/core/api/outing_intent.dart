/// Contrats de « Préparer une sortie » (POST /planner/outing-intents) : écrans 1 à 3 du parcours SEUIL.
library;

import 'outing_check.dart' show Json;



/// Ce que l'app a compris. [assumed] : ce que la personne n'a pas dit, montré comme supposé.
class Understood {
  final String? activity, companions, city, returnBy;
  final String date, dateLabel, startTime;
  final int? budgetCents;
  final Set<String> assumed;
  Understood.fromJson(Json j)
      : activity = j['activity'] as String?,
        companions = j['companions'] as String?,
        city = j['city'] as String?,
        returnBy = j['returnBy'] as String?,
        date = j['date'] as String,
        dateLabel = j['dateLabel'] as String,
        startTime = j['startTime'] as String,
        budgetCents = j['budgetCents'] as int?,
        assumed = {for (final a in j['assumed'] as List) a as String};
}

class OutingFact {
  final String label;
  /// verified | declared | unknown | unmet. Toute autre valeur est lue comme inconnue.
  final String level;
  OutingFact.fromJson(Json j)
      : label = j['label'] as String,
        level = const {'verified', 'declared', 'unmet'}.contains(j['level']) ? j['level'] as String : 'unknown';
}

class OutingChoice {
  final String key, title, venue, address, startTime, weakest, price;
  final String? placeId, cultureEventId, warning;
  final bool isDemo, published;
  final List<OutingFact> facts;
  OutingChoice.fromJson(Json j)
      : key = j['key'] as String,
        placeId = j['placeId'] as String?,
        cultureEventId = j['cultureEventId'] as String?,
        title = j['title'] as String,
        venue = j['venue'] as String,
        address = j['address'] as String,
        isDemo = j['isDemo'] as bool? ?? false,
        startTime = j['startTime'] as String,
        published = j['schedule'] == 'published',
        warning = j['warning'] as String?,
        weakest = j['weakest'] as String,
        price = j['price'] as String,
        facts = [for (final f in j['facts'] as List) OutingFact.fromJson((f as Map).cast())];

  /// Un spectacle garde son horaire publié ; un lieu prend le jour et l'heure demandés.
  String checkRoute(String date) => Uri(path: '/outing-check', queryParameters: cultureEventId != null ? {'cultureEventId': cultureEventId} : {'placeId': placeId, 'date': date, 'time': startTime}).toString();
  String get detailRoute => placeId != null ? '/places/$placeId' : '/events/$cultureEventId';
}

typedef LaterDate = ({String id, String title, String venue, String dateLabel, String startTime});

class OutingIntent {
  final Understood understood;
  final List<({String id, String label})> kinds;
  final List<OutingChoice> choices;
  final List<LaterDate> later;
  final String? message;
  final bool needsDeclared;
  final String note;
  OutingIntent.fromJson(Json j)
      : understood = Understood.fromJson((j['understood'] as Map).cast()),
        kinds = [for (final k in (j['kinds'] as List).cast<Map>()) (id: k['id'] as String, label: k['label'] as String)],
        choices = [for (final c in (j['choices'] as List).take(3)) OutingChoice.fromJson((c as Map).cast())],
        later = [for (final e in (j['later'] as List).cast<Map>()) (id: e['cultureEventId'] as String, title: e['title'] as String, venue: e['venue'] as String, dateLabel: e['dateLabel'] as String, startTime: e['startTime'] as String)],
        message = j['message'] as String?,
        needsDeclared = j['needsDeclared'] as bool,
        note = j['note'] as String;
}
