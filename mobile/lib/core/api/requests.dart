/// Contrats du suivi des demandes de place PMR et d'assistance (/requests). États et textes viennent du serveur.
library;

import 'outing_check.dart' show Json;

class RequestBrief {
  final String id, title, kindText, state, stateText;
  final String? provider, dateText, planId, tripId, itemId;
  final int confirmed, total;
  final bool past, moved, followUpDue;
  RequestBrief.fromJson(Json j)
      : id = j['id'] as String,
        title = j['title'] as String,
        kindText = j['kindText'] as String,
        state = j['state'] as String,
        stateText = j['stateText'] as String,
        provider = j['provider'] as String?,
        dateText = j['dateText'] as String?,
        planId = j['planId'] as String?,
        tripId = j['tripId'] as String?,
        itemId = j['itemId'] as String?,
        confirmed = j['confirmed'] as int,
        total = j['total'] as int,
        past = j['past'] as bool,
        moved = j['moved'] as bool,
        followUpDue = j['followUpDue'] as bool;
}

class RequestSegment {
  /// [state] tient compte des dépendances et de l'expiration ; [stored] est ce que la personne a noté.
  final String id, key, label, state, stored, stateText;
  final String? why, on, onText, expiresOn, expiresText, detail, sourceText, quote;
  RequestSegment.fromJson(Json j)
      : id = j['id'] as String,
        key = j['key'] as String,
        label = j['label'] as String,
        state = j['state'] as String,
        stored = j['stored'] as String,
        stateText = j['stateText'] as String,
        why = j['why'] as String?,
        on = j['on'] as String?,
        onText = j['onText'] as String?,
        expiresOn = j['expiresOn'] as String?,
        expiresText = j['expiresText'] as String?,
        detail = j['detail'] as String?,
        sourceText = j['sourceText'] as String?,
        quote = (j['proof'] as Map?)?['quote'] as String?;
}

typedef RequestReply = ({String id, String text, String onText, List<String> used});
typedef RequestChannel = ({String type, String value});

class RequestFile {
  final String id, title, kind, kindText, state, stateText, note;
  final int version, confirmed, total;
  final String? provider, ref, date, backDate, dateText, followUpOn, followUpText, tripId;
  final bool past, followUpDue;
  final RequestChannel? channel;
  final List<RequestSegment> segments;
  final List<({String key, String label})> addable;
  final List<RequestReply> replies;
  final List<String> log;
  final ({String date, String? backDate, String text})? moved;
  final ({String kind, String subject, String text})? message;
  RequestFile.fromJson(Json j)
      : id = j['id'] as String,
        title = j['title'] as String,
        kind = j['kind'] as String,
        kindText = j['kindText'] as String,
        state = j['state'] as String,
        stateText = j['stateText'] as String,
        note = j['note'] as String,
        version = j['version'] as int,
        confirmed = j['confirmed'] as int,
        total = j['total'] as int,
        provider = j['provider'] as String?,
        ref = j['ref'] as String?,
        date = j['date'] as String?,
        backDate = j['backDate'] as String?,
        dateText = j['dateText'] as String?,
        followUpOn = j['followUpOn'] as String?,
        followUpText = j['followUpText'] as String?,
        tripId = j['tripId'] as String?,
        past = j['past'] as bool,
        followUpDue = j['followUpDue'] as bool,
        channel = switch (j['channel']) { final Map c => (type: c['type'] as String, value: c['value'] as String), _ => null },
        segments = [for (final s in j['segments'] as List) RequestSegment.fromJson((s as Map).cast())],
        addable = [for (final s in (j['addable'] as List).cast<Map>()) (key: s['key'] as String, label: s['label'] as String)],
        replies = [for (final r in (j['replies'] as List).cast<Map>()) (id: r['id'] as String, text: r['text'] as String, onText: r['onText'] as String, used: (r['used'] as List).cast<String>())],
        log = [for (final l in (j['log'] as List).cast<Map>()) l['text'] as String],
        moved = switch (j['moved']) { final Map m => (date: m['date'] as String, backDate: m['backDate'] as String?, text: m['text'] as String), _ => null },
        message = switch (j['message']) { final Map m => (kind: m['kind'] as String, subject: m['subject'] as String, text: m['text'] as String), _ => null };
  RequestSegment? segment(String id) => segments.where((s) => s.id == id).firstOrNull;
}

/// Un changement proposé d'après un message collé. Jamais appliqué sans validation.
class ReplyProposal {
  final String? key, segmentId, label, state, stateText, now, detail, why;
  final String quote;
  final int start;
  final bool preselect;
  ReplyProposal.fromJson(Json j)
      : key = j['key'] as String?,
        segmentId = j['segmentId'] as String?,
        label = j['label'] as String?,
        state = j['state'] as String?,
        stateText = j['stateText'] as String?,
        now = j['now'] as String?,
        detail = j['detail'] as String?,
        why = j['why'] as String?,
        quote = j['quote'] as String,
        start = j['start'] as int,
        preselect = j['preselect'] as bool;
}

class ReplyReading {
  final List<ReplyProposal> proposals;
  final String? received, ref, expiresOn;
  final bool alreadyKept;
  ReplyReading.fromJson(Json j)
      : proposals = [for (final p in j['proposals'] as List) ReplyProposal.fromJson((p as Map).cast())],
        received = j['received'] as String?,
        ref = j['ref'] as String?,
        expiresOn = j['expiresOn'] as String?,
        alreadyKept = j['alreadyKept'] as bool;
}
