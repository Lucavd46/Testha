/// Contrats de « Que demander au lieu ? » (GET /planner/plans/{id}/questions) et des notes privées.
library;

typedef Json = Map<String, dynamic>;

class VenueQuestion {
  final String topic, label, question, why;
  final bool essential;
  VenueQuestion.fromJson(Json j)
      : topic = j['topic'] as String,
        label = j['label'] as String,
        question = j['question'] as String,
        why = j['why'] as String? ?? '',
        essential = j['essential'] as bool? ?? false;
}

class VenueContact {
  final String? name, phone, email, website;
  VenueContact.fromJson(Json j) : name = j['name'] as String?, phone = j['phone'] as String?, email = j['email'] as String?, website = j['website'] as String?;
}

/// Sujet d'une note : « oui / non / en partie », ou une mesure en centimètres.
class AnswerTopic {
  final String topic, label;
  /// Mesure en centimètres.
  final bool cm;
  /// Ne vaut que pour le jour de la sortie (billet, place, transport).
  final bool oneDay;
  /// Peut concerner une autre entrée.
  final bool access;
  AnswerTopic.fromJson(Json j) : topic = j['topic'] as String, label = j['label'] as String, cm = j['input'] == 'cm', oneDay = j['oneDay'] as bool, access = j['access'] as bool;
}

class VenueNote {
  final String id, topic, label, text, status, source, scope;
  final String? access, value, conditions, note, outingDay, answeredOn;
  final bool opposed;
  final DateTime? validUntil, remindAt;
  VenueNote.fromJson(Json j)
      : id = j['id'] as String,
        topic = j['topic'] as String,
        label = j['label'] as String,
        text = j['text'] as String,
        status = j['status'] as String,
        source = j['source'] as String,
        scope = j['scope'] as String,
        access = j['access'] as String?,
        value = j['value'] as String?,
        conditions = j['conditions'] as String?,
        note = j['note'] as String?,
        outingDay = j['outingDay'] as String?,
        answeredOn = j['answeredOn'] as String?,
        opposed = j['opposed'] as bool? ?? false,
        validUntil = j['validUntil'] == null ? null : DateTime.parse(j['validUntil'] as String).toLocal(),
        remindAt = j['remindAt'] == null ? null : DateTime.parse(j['remindAt'] as String).toLocal();
}

class PlanQuestions {
  final String title, when, outingDay, note;
  final VenueContact? contact;
  final List<VenueQuestion> questions, more;
  final String? message;
  final VenueQuestion? transport;
  final VenueContact? transportContact;
  final List<({String topic, String label, String state, String? answerId})> bookings;
  final List<VenueNote> answers;
  final List<AnswerTopic> topics;

  static List<T> _list<T>(Object? v, T Function(Json) f) => [for (final e in v as List? ?? const []) f((e as Map).cast())];

  PlanQuestions.fromJson(Json j)
      : title = (j['place'] as Map)['title'] as String,
        when = j['when'] as String,
        outingDay = j['outingDay'] as String,
        note = j['note'] as String,
        contact = j['contact'] == null ? null : VenueContact.fromJson((j['contact'] as Map).cast()),
        questions = _list(j['questions'], VenueQuestion.fromJson),
        more = _list(j['more'], VenueQuestion.fromJson),
        message = j['message'] as String?,
        transport = j['transport'] == null ? null : VenueQuestion.fromJson((j['transport'] as Map).cast()),
        transportContact = (j['transport'] as Map?)?['contact'] == null ? null : VenueContact.fromJson(((j['transport'] as Map)['contact'] as Map).cast()),
        bookings = _list(j['bookings'], (b) => (topic: b['topic'] as String, label: b['label'] as String, state: b['state'] as String, answerId: b['answerId'] as String?)),
        answers = _list(j['answers'], VenueNote.fromJson),
        topics = _list(j['topics'], AnswerTopic.fromJson);

  AnswerTopic topic(String key) => topics.firstWhere((t) => t.topic == key);
}
