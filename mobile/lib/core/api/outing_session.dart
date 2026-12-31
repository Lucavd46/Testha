/// Contrats du mode « En sortie » (/outing-sessions). L'app affiche : elle ne calcule aucun horaire.
library;

import 'outing_check.dart' show DoorSegment, Json;

/// Heure affichée au mur là où se passe la sortie, même si le téléphone est réglé ailleurs.
DateTime? _date(Object? v) => v == null ? null : DateTime.parse((v as String).substring(0, 19));
List<String> _texts(Object? v) => (v as List? ?? const []).cast<String>();

/// Étape du déroulé : même contrat que la vérification avant le départ, avec la ligne à prendre.
class LiveStep extends DoorSegment {
  final String? line;
  LiveStep.fromJson(super.j) : line = j['line'] as String?, super.fromJson();
}

typedef Contact = ({String name, String phone, String source});
List<Contact> _contacts(Object? v) => [for (final c in v as List? ?? const []) (name: (c as Map)['name'] as String, phone: c['phone'] as String, source: c['source'] as String)];

class OutingSession {
  final String id, planId, state, place, reason, returnState, dataText, note;
  final int step, version;
  final bool remindersOn;
  final List<LiveStep> steps;
  final DateTime? home, deadline, dataAt, servedAt;
  /// Dernière heure pour quitter le lieu ; null : inconnue.
  final DateTime? exitBy;
  final int? marginMinutes;
  final num? costEuros;
  final List<({String kind, String text, DateTime? at})> incidents;
  final List<Contact> contacts;
  final List<({String id, String name})> elevators;
  final List<({int number, String reason, DateTime? home, String? problem})> revisions;

  OutingSession.fromJson(Json j)
      : id = j['id'] as String,
        planId = j['planId'] as String,
        state = j['state'] as String,
        place = j['place'] as String,
        reason = j['reason'] as String,
        returnState = j['returnState'] as String,
        dataText = (j['data'] as Map)['text'] as String,
        dataAt = _date((j['data'] as Map)['at']),
        servedAt = _date(j['servedAt']),
        note = j['note'] as String,
        step = j['step'] as int,
        version = j['version'] as int,
        remindersOn = j['remindersOn'] as bool,
        steps = [for (final s in j['steps'] as List) LiveStep.fromJson((s as Map).cast())],
        home = _date(j['home']),
        deadline = _date(j['deadline']),
        exitBy = _date(j['exitBy']),
        marginMinutes = j['marginMinutes'] as int?,
        costEuros = j['costEuros'] as num?,
        incidents = [for (final i in j['incidents'] as List? ?? const []) (kind: (i as Map)['kind'] as String, text: i['text'] as String, at: _date(i['at']))],
        contacts = _contacts(j['contacts']),
        elevators = [for (final e in j['elevators'] as List? ?? const []) (id: (e as Map)['id'] as String, name: e['name'] as String)],
        revisions = [for (final r in j['revisions'] as List? ?? const []) (number: (r as Map)['number'] as int, reason: r['reason'] as String, home: _date(r['home']), problem: r['problem'] as String?)];

  bool get active => state == 'ACTIVE';
  bool get finished => step >= steps.length;
  LiveStep? get current => finished ? null : steps[step];
  LiveStep? get next => step + 1 < steps.length ? steps[step + 1] : null;
}

class OutingProposal {
  final String id, title, mode, state, costText;
  final List<LiveStep> steps;
  final DateTime? home;
  final int? marginMinutes, deltaMinutes;
  final List<String> accessibility, redo, toConfirm;
  OutingProposal.fromJson(Json j)
      : id = j['id'] as String,
        title = j['title'] as String,
        mode = j['mode'] as String,
        state = j['state'] as String,
        costText = j['costText'] as String,
        steps = [for (final s in j['steps'] as List) LiveStep.fromJson((s as Map).cast())],
        home = _date(j['home']),
        marginMinutes = j['marginMinutes'] as int?,
        deltaMinutes = j['deltaMinutes'] as int?,
        accessibility = _texts(j['accessibility']),
        redo = _texts(j['redo']),
        toConfirm = _texts(j['toConfirm']);
}

class Replan {
  final String what;
  final int version;
  final DateTime? at, beforeHome;
  final int? beforeMargin;
  final bool stillHome;
  final List<OutingProposal> proposals;
  final List<String> excluded, unknowns, manual;
  final List<Contact> contacts;
  Replan.fromJson(Json j)
      : what = j['what'] as String,
        version = j['version'] as int,
        at = _date(j['at']),
        beforeHome = _date((j['before'] as Map)['home']),
        beforeMargin = (j['before'] as Map)['marginMinutes'] as int?,
        stillHome = j['stillHome'] as bool? ?? false,
        proposals = [for (final p in j['proposals'] as List) OutingProposal.fromJson((p as Map).cast())],
        excluded = _texts(j['excluded']),
        unknowns = _texts(j['unknowns']),
        manual = _texts(j['manual']),
        contacts = _contacts(j['contacts']);
}
