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

/// Action de l'aperçu, à cocher ou décocher : tout est recalculé par le serveur.
typedef EditAction = ({String ref, String type, String label, bool on});

/// Issue proposée quand un changement ferait manquer le retour : une étape de plus, ou des actions à décocher.
typedef EditRepair = ({String label, List<Json> ops, List<String> off});

/// Ce qui a changé ailleurs depuis l'aperçu.
typedef EditDifference = ({String label, String before, String after});

typedef MessageGroup = ({String id, String name});
List<MessageGroup> _groups(Object? v) => [for (final g in v as List? ?? const []) (id: (g as Map)['id'] as String, name: g['name'] as String)];

/// Texte préparé pour un groupe : jamais envoyé d'ici, la personne l'envoie elle-même dans la discussion.
class PendingMessage {
  /// [clientId] : même message, même identifiant ; un second envoi ne crée pas de doublon.
  final String clientId, text;
  final List<MessageGroup> groups;
  PendingMessage.fromJson(Json j)
      : clientId = j['clientId'] as String,
        text = j['text'] as String,
        groups = _groups(j['groups']);
}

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
  final List<EditAction> actions;
  /// Conséquences indirectes, puis issues possibles si le retour serait manqué.
  final List<String> effects;
  final List<EditRepair> repairs;
  final List<EditDifference> differences;
  /// Texte pour le groupe, tel qu'il sera préparé après application ; null : rien à annoncer.
  final String? groupText;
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
        actions = [for (final a in j['actions'] as List? ?? const []) (ref: (a as Map)['ref'] as String, type: a['type'] as String, label: a['label'] as String, on: a['on'] as bool)],
        effects = _texts(j['effects']),
        repairs = [for (final r in j['repairs'] as List? ?? const []) (label: (r as Map)['label'] as String, ops: [for (final x in r['ops'] as List) (x as Map).cast<String, dynamic>()], off: _texts(r['off']))],
        differences = [for (final d in j['differences'] as List? ?? const []) (label: (d as Map)['label'] as String, before: d['before'] as String, after: d['after'] as String)],
        groupText = (j['groupMessage'] as Map?)?['text'] as String?,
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
  /// Préparé avec la dernière modification appliquée, ni envoyé ni écarté.
  final PendingMessage? pending;
  const PlanEditAnswer._(this.edit, this.choice, this.canUndoApplied, this.current, this.pending);
  /// « Ne rien changer » : la question disparaît, l'aperçu en cours reste.
  PlanEditAnswer withoutChoice() => PlanEditAnswer._(edit, null, canUndoApplied, current, pending);
  PlanEditAnswer.fromJson(Json j)
      : edit = j['edit'] == null ? null : PlanEdit.fromJson((j['edit'] as Map).cast()),
        choice = j['choice'] == null ? null : EditChoice.fromJson((j['choice'] as Map).cast()),
        canUndoApplied = j['canUndoApplied'] as bool,
        pending = j['pendingMessage'] == null ? null : PendingMessage.fromJson((j['pendingMessage'] as Map).cast()),
        current = EditValues.fromJson((j['current'] as Map).cast());
}
