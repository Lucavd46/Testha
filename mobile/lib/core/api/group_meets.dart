/// Contrats de « Trouver un créneau ensemble » (/together/groups/:id/meets) et des liens d'invitation.
/// L'app affiche : états, totaux et faisabilité viennent du serveur.
library;

import 'outing_check.dart' show Json;
import 'together_models.dart';

DateTime _t(Object? v) => DateTime.parse(v as String).toLocal();
List<T> _l<T>(Object? v, T Function(Json) f) => [for (final x in v as List? ?? const []) f((x as Map).cast<String, dynamic>())];

/// Créneau à envoyer : un lieu (fiche ou nom libre), un début, une fin si elle est connue.
class MeetSlot {
  final DateTime startAt;
  final DateTime? endAt;
  final String label;
  final TogetherPlace? place;
  const MeetSlot({required this.startAt, this.endAt, required this.label, this.place});
  Json toJson() => {
        'startAt': startAt.toUtc().toIso8601String(), 'endAt': ?endAt?.toUtc().toIso8601String(),
        if (place != null) 'placeId': place!.id else 'label': label,
      };
  bool same(MeetSlot o) => o.startAt == startAt && (place != null || o.place != null ? place?.id == o.place?.id : label.toLowerCase() == o.label.toLowerCase());
}

class MeetOption extends MeetSlot {
  final String id;
  /// COMMON : tout le monde peut. CONFLICT : au moins une personne ne peut pas. WAITING : il manque des réponses.
  final String state;
  final bool suggested, past;
  final bool? mine;
  final int yes, waiting;
  /// Pseudos des personnes disponibles qui ont accepté de se montrer.
  final List<String> names;
  MeetOption.fromJson(Json j)
      : id = j['id'] as String,
        state = j['state'] as String,
        suggested = j['suggested'] == true,
        past = j['past'] == true,
        mine = j['mine'] as bool?,
        yes = j['yes'] as int,
        waiting = j['waiting'] as int,
        names = (j['names'] as List).cast<String>(),
        super(
          startAt: _t(j['startAt']), endAt: j['endAt'] == null ? null : _t(j['endAt']), label: j['label'] as String,
          place: j['place'] == null ? null : TogetherPlace.fromJson((j['place'] as Map).cast<String, dynamic>()),
        );
}

class GroupMeet {
  final String id, title, status, myAnswer, groupName;
  final TogetherProfile? author;
  final bool canManage, canAnswer, share;
  final String? planId, outingId, chosenOptionId;
  final int people, declined;
  final List<MeetOption> options;
  final List<({String text, String alias, bool mine})> meetingPoints;
  GroupMeet.fromJson(Json j)
      : id = j['id'] as String,
        title = j['title'] as String,
        status = j['status'] as String,
        myAnswer = j['myAnswer'] as String,
        groupName = j['groupName'] as String? ?? '',
        author = j['author'] == null ? null : TogetherProfile.fromJson((j['author'] as Map).cast<String, dynamic>()),
        canManage = j['canManage'] == true,
        canAnswer = j['canAnswer'] == true,
        share = j['share'] == true,
        planId = j['planId'] as String?,
        outingId = j['outingId'] as String?,
        chosenOptionId = j['chosenOptionId'] as String?,
        people = j['people'] as int,
        declined = j['declined'] as int,
        options = _l(j['options'], MeetOption.fromJson),
        meetingPoints = _l(j['meetingPoints'], (p) => (text: p['text'] as String, alias: p['alias'] as String, mine: p['mine'] == true));

  bool get open => status == 'OPEN';
  bool get waitsForMe => canAnswer && myAnswer != 'DECLINED' && options.any((o) => o.mine == null && !o.past);
}

typedef MeetPreview = ({GroupMeet meet, List<String> readers});
MeetPreview meetPreview(Json j) => (meet: GroupMeet.fromJson((j['meet'] as Map).cast<String, dynamic>()), readers: (j['readers'] as List).cast<String>());

/// Faisabilité reçue pour moi seul, gardée en mémoire le temps de l'écran.
class MeetFeasibility {
  final String verdict; // ok | to_confirm | refused | unknown
  final List<String> reasons, questions;
  final String? returnText;
  MeetFeasibility.fromJson(Json j)
      : verdict = j['verdict'] as String,
        reasons = (j['reasons'] as List? ?? const []).cast<String>(),
        questions = (j['questions'] as List? ?? const []).cast<String>(),
        returnText = j['returnText'] as String?;
}

typedef MeetFeasibilities = ({Map<String, MeetFeasibility> byOption, String note});
MeetFeasibilities meetFeasibilities(Json j) => (
      byOption: {for (final x in j['items'] as List) (x as Map)['optionId'] as String: MeetFeasibility.fromJson(x.cast<String, dynamic>())},
      note: j['note'] as String,
    );

/// Autres créneaux possibles pour moi. `checked` faux : lieu sans fiche, rien ne peut être vérifié.
typedef MeetAlternatives = ({List<({MeetSlot slot, MeetFeasibility result})> items, bool checked});
MeetAlternatives meetAlternatives(Json j, MeetOption base) => (
      items: _l(j['items'], (x) => (
        slot: MeetSlot(startAt: _t(x['startAt']), endAt: x['endAt'] == null ? null : _t(x['endAt']), label: base.label, place: base.place),
        result: MeetFeasibility.fromJson(x),
      )),
      checked: j['checked'] == true,
    );

class GroupLink {
  final String id, role;
  final DateTime expiresAt;
  final int uses;
  /// Lisible une seule fois, à la création.
  final String? code;
  GroupLink.fromJson(Json j) : id = j['id'] as String, role = j['role'] as String, expiresAt = _t(j['expiresAt']), uses = j['uses'] as int, code = j['code'] as String?;
}

class GroupLinkPreview {
  final String groupName, role;
  final TogetherProfile owner;
  final DateTime expiresAt;
  /// Connu seulement si je suis déjà membre.
  final String? groupId;
  GroupLinkPreview.fromJson(Json j)
      : groupName = j['groupName'] as String,
        role = j['role'] as String,
        owner = TogetherProfile.fromJson((j['owner'] as Map).cast<String, dynamic>()),
        expiresAt = _t(j['expiresAt']),
        groupId = j['groupId'] as String?;
}
