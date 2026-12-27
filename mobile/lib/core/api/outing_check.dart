/// Contrats de « Vérifier ma sortie » (POST /planner/outing-checks).
/// Une durée `null` est inconnue ; 0 est une réponse de la personne.
library;

typedef Json = Map<String, dynamic>;

/// Heure du lieu de la sortie : avec un décalage écrit (« …+01:00 »), on garde l'heure affichée au mur là-bas,
/// même si le téléphone est réglé sur un autre fuseau.
DateTime? wallClock(Object? v) {
  if (v == null) return null;
  final s = v as String;
  return RegExp(r'T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$').hasMatch(s) ? DateTime.parse(s.substring(0, 19)) : DateTime.parse(s).toLocal();
}

/// Ce que l'on vérifie : un lieu, un événement ou un plan, toujours par son identifiant exact.
class OutingSubject {
  final String? placeId, eventId, cultureEventId, planId;
  /// Jour (AAAA-MM-JJ) et heure (HH:MM) déjà choisis, par une idée de sortie par exemple. Restent modifiables.
  final String? date, time;
  const OutingSubject({this.placeId, this.eventId, this.cultureEventId, this.planId, this.date, this.time});
  OutingSubject.fromQuery(Map<String, String> q) : placeId = q['placeId'], eventId = q['eventId'], cultureEventId = q['cultureEventId'], planId = q['planId'], date = q['date'], time = q['time'];

  Json toJson() => {'placeId': ?placeId, 'eventId': ?eventId, 'cultureEventId': ?cultureEventId, 'planId': ?planId};
  bool get isEmpty => placeId == null && cultureEventId == null && planId == null;
  /// Un lieu seul n'a pas d'horaire : le jour et l'heure sont à choisir avant tout calcul.
  bool get needsTime => placeId != null && eventId == null;

  static String route({String? placeId, String? eventId, String? cultureEventId, String? planId}) =>
      Uri(path: '/outing-check', queryParameters: {'placeId': ?placeId, 'eventId': ?eventId, 'cultureEventId': ?cultureEventId, 'planId': ?planId}).toString();
}

/// Réglages envoyés au serveur. Une clé absente laisse la valeur du plan, du profil ou de la dernière fois.
typedef DoorSettings = Map<String, Object?>;
const doorKeys = ['leaveAt', 'homeToStopMinutes', 'stopToHomeMinutes', 'tripMinutes', 'settleMinutes', 'connectionMinutes', 'comfortMinutes', 'arriveBy', 'returnBy'];

/// Réglages transmis d'un écran à l'autre : jamais dans l'adresse, qui peut être affichée ou gardée.
class OutingStart {
  final DoorSettings door;
  final String? transport;
  const OutingStart({required this.door, this.transport});
}

/// Propres à une sortie : absentes, la valeur habituelle s'applique ; `null` veut dire « inconnu ».
const ownDoorKeys = ['tripBackMinutes', 'prepMinutes', 'departStopId', 'returnStopId', 'departLabel', 'returnLabel'];

class DoorChange {
  final String label;
  final DoorSettings door;
  DoorChange.fromJson(Json j) : label = j['label'] as String, door = (j['door'] as Map).cast<String, Object?>();
}

class OutingIssue {
  final String level, text;
  final DoorChange? change;
  OutingIssue.fromJson(Json j) : level = j['level'] as String, text = j['text'] as String, change = j['change'] == null ? null : DoorChange.fromJson((j['change'] as Map).cast());
}

class DoorSegment {
  final String kind, way, label, basis;
  final DateTime? from, to;
  final int? minutes;
  DoorSegment.fromJson(Json j)
      : kind = j['kind'] as String,
        way = j['way'] as String,
        label = j['label'] as String,
        basis = j['basis'] as String,
        from = wallClock(j['from']),
        to = wallClock(j['to']),
        minutes = j['minutes'] as int?;
}

class DoorToDoor {
  final List<DoorSegment> segments;
  final DateTime? leaveHome, leaveStop, arriveVenue, latestExit, backAtStop, home, deadline;
  final DateTime leaveVenue;
  final int? marginMinutes, comfortMinutes, missingMinutes, overrunMinutes;
  final String state;
  /// Lieux choisis à la main ; null : chez soi.
  final String? leaveFrom, returnTo;
  DoorToDoor.fromJson(Json j)
      : leaveFrom = j['leaveFrom'] as String?,
        returnTo = j['returnTo'] as String?,
        segments = [for (final s in j['segments'] as List) DoorSegment.fromJson((s as Map).cast())],
        leaveHome = wallClock(j['leaveHome']),
        leaveStop = wallClock(j['leaveStop']),
        arriveVenue = wallClock(j['arriveVenue']),
        leaveVenue = wallClock(j['leaveVenue'])!,
        latestExit = wallClock(j['latestExit']),
        backAtStop = wallClock(j['backAtStop']),
        home = wallClock(j['home']),
        deadline = wallClock(j['deadline']),
        marginMinutes = j['marginMinutes'] as int?,
        comfortMinutes = j['comfortMinutes'] as int?,
        missingMinutes = j['missingMinutes'] as int?,
        overrunMinutes = j['overrunMinutes'] as int?,
        state = j['state'] as String;
}

class OutingProposal {
  final String id, title, mode, verdict, costMissing;
  final String? returnText, costKnown;
  final DoorToDoor door;
  final List<OutingIssue> issues;
  final List<String> toConfirm;
  OutingProposal.fromJson(Json j)
      : id = j['id'] as String,
        title = j['title'] as String,
        mode = j['mode'] as String,
        verdict = j['verdict'] as String,
        returnText = j['returnText'] as String?,
        costKnown = (j['cost'] as Map)['known'] as String?,
        costMissing = (j['cost'] as Map)['missing'] as String,
        door = DoorToDoor.fromJson((j['door'] as Map).cast()),
        issues = [for (final i in j['issues'] as List) OutingIssue.fromJson((i as Map).cast())],
        toConfirm = [for (final x in j['toConfirm'] as List? ?? const []) x as String];
}

class OutingCheck {
  final String title, placeName, city, accessLevel, date, startTime, note;
  final bool isDemo, fixedTime, reused, marginApplied, returnByFromProfile;
  final DateTime startsAt;
  final int defaultSettle;
  final String? planId, planStatus, headline, noTransit, assumedLeaveAt;
  final DoorSettings settings;
  final List<({String field, String text, String? route})> questions;
  final List<OutingProposal> proposals;
  final List<({String topic, String state, String text, String? source, String? phone, String? route, String? action})> access;

  OutingCheck.fromJson(Json j)
      : title = j['title'] as String,
        placeName = (j['place'] as Map)['name'] as String,
        city = (j['place'] as Map)['city'] as String? ?? '',
        accessLevel = (j['place'] as Map)['accessLevel'] as String,
        isDemo = (j['place'] as Map)['isDemo'] as bool? ?? false,
        planId = j['planId'] as String?,
        planStatus = j['planStatus'] as String?,
        date = j['date'] as String,
        startTime = j['startTime'] as String,
        startsAt = wallClock(j['startsAt'])!,
        fixedTime = j['fixedTime'] as bool,
        note = j['note'] as String,
        headline = j['headline'] as String?,
        noTransit = j['noTransit'] as String?,
        reused = (j['settings'] as Map)['reused'] as bool? ?? false,
        marginApplied = (j['settings'] as Map)['marginApplied'] as bool? ?? false,
        returnByFromProfile = (j['settings'] as Map)['returnByFromProfile'] as bool? ?? false,
        defaultSettle = (j['settings'] as Map)['defaultSettleMinutes'] as int? ?? 30,
        assumedLeaveAt = (j['settings'] as Map)['assumedLeaveAt'] as String?,
        settings = {for (final k in doorKeys) k: (j['settings'] as Map)[k], for (final k in ownDoorKeys) if ((j['settings'] as Map).containsKey(k)) k: (j['settings'] as Map)[k]},
        questions = [for (final q in (j['questions'] as List).cast<Map>()) (field: q['field'] as String, text: q['text'] as String, route: q['route'] as String?)],
        proposals = [for (final p in j['proposals'] as List) OutingProposal.fromJson((p as Map).cast())],
        access = [
          for (final a in (j['access'] as List).cast<Map>())
            (
              topic: a['topic'] as String,
              state: a['state'] as String,
              text: a['text'] as String,
              source: a['source'] as String?,
              phone: (a['action'] as Map?)?['phone'] as String?,
              route: (a['action'] as Map?)?['route'] as String?,
              action: (a['action'] as Map?)?['label'] as String?
            ),
        ];
}
