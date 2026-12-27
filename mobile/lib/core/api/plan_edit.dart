/// Contrats de « Modifier ce plan » (/planner/plans/{id}/edit).
/// Tout est calculé et comparé par le serveur : l'application montre l'aperçu et renvoie des opérations typées.
library;

import 'outing_check.dart' show Json;

class EditRow {
  final String field, label, before, after;
  final bool changed, locked;
  /// Nom du champ que l'on peut garder, sinon null.
  final String? lock;
  EditRow.fromJson(Json j)
      : field = j['field'] as String,
        label = j['label'] as String,
        before = j['before'] as String,
        after = j['after'] as String,
        changed = j['changed'] as bool,
        locked = j['locked'] as bool,
        lock = j['lock'] as String?;
}

typedef EditPoint = ({String text, bool isNew});
List<EditPoint> _points(Object? v) => [for (final p in v as List? ?? const []) (text: (p as Map)['text'] as String, isNew: p['isNew'] as bool)];
List<String> _texts(Object? v) => (v as List? ?? const []).cast<String>();

class PlanEdit {
  final String id, planId, planTitle, planStatus;
  final int revision;
  final List<String> steps;
  /// Le plan a changé depuis cet aperçu : à recalculer, rien d'autre n'est montré.
  final bool stale;
  final String? message, previewId;
  /// ok | to_confirm | refused
  final String? verdict;
  final List<EditRow> rows;
  final List<String> blocking, notes;
  final List<EditPoint> conflicts, uncertain;
  final int friends;

  PlanEdit.fromJson(Json j)
      : id = j['id'] as String,
        planId = j['planId'] as String,
        planTitle = j['planTitle'] as String,
        planStatus = j['planStatus'] as String,
        revision = j['revision'] as int,
        steps = _texts(j['steps']),
        stale = j['stale'] as bool,
        message = j['message'] as String?,
        previewId = j['previewId'] as String?,
        verdict = j['verdict'] as String?,
        rows = [for (final r in j['rows'] as List? ?? const []) EditRow.fromJson((r as Map).cast())],
        blocking = _texts(j['blocking']),
        notes = _texts(j['notes']),
        conflicts = _points(j['conflicts']),
        uncertain = _points(j['uncertain']),
        friends = j['friends'] as int? ?? 0;
}

/// Valeurs de l'aperçu en cours, sinon du plan : ce que les boutons affichent au départ.
class EditValues {
  /// AAAA-MM-JJ, HH:MM : heure du lieu.
  final String day, startTime, leaveAt, place;
  final bool fixedTime;
  final String? transport;
  final int friends;
  final List<String> locks;
  final List<({String placeId, String name})> alternatives;
  EditValues.fromJson(Json j)
      : day = j['day'] as String,
        startTime = j['startTime'] as String,
        leaveAt = j['leaveAt'] as String,
        fixedTime = j['fixedTime'] as bool,
        transport = j['transport'] as String?,
        place = j['place'] as String,
        friends = j['friends'] as int,
        locks = _texts(j['locks']),
        alternatives = [for (final a in j['alternatives'] as List) (placeId: (a as Map)['placeId'] as String, name: a['name'] as String)];
}

/// Question à trancher : rien ne change tant que la personne n'a pas choisi.
class EditChoice {
  final String question;
  final List<({String label, List<Json> ops})> options;
  EditChoice.fromJson(Json j)
      : question = j['question'] as String,
        options = [for (final o in j['options'] as List) (label: (o as Map)['label'] as String, ops: [for (final x in o['ops'] as List) (x as Map).cast<String, dynamic>()])];
}

class PlanEditAnswer {
  final PlanEdit? edit;
  final EditChoice? choice;
  /// La dernière modification appliquée peut encore être annulée.
  final bool canUndoApplied;
  final EditValues current;
  const PlanEditAnswer._(this.edit, this.choice, this.canUndoApplied, this.current);
  /// « Ne rien changer » : la question disparaît, l'aperçu en cours reste.
  PlanEditAnswer withoutChoice() => PlanEditAnswer._(edit, null, canUndoApplied, current);
  PlanEditAnswer.fromJson(Json j)
      : edit = j['edit'] == null ? null : PlanEdit.fromJson((j['edit'] as Map).cast()),
        choice = j['choice'] == null ? null : EditChoice.fromJson((j['choice'] as Map).cast()),
        canUndoApplied = j['canUndoApplied'] as bool,
        current = EditValues.fromJson((j['current'] as Map).cast());
}
