/// Contrats de F14 : bilans privés, signalements relus avant envoi, sorties réutilisables.
library;

import 'outing_check.dart' show DoorSettings, Json;

List<String> _texts(Object? v) => (v as List? ?? const []).cast<String>();

/// Bilan d'une sortie : toutes les réponses sont facultatives. `extraMinutes` à 0 veut dire « comme prévu ».
class OutingReview {
  final String planId, place, day;
  final Set<String> worked;
  final String? obstacle, note;
  final int? extraMinutes;
  OutingReview.fromJson(Json j)
      : planId = j['planId'] as String,
        place = j['place'] as String,
        day = j['day'] as String,
        worked = _texts(j['worked']).toSet(),
        obstacle = j['obstacle'] as String?,
        note = j['note'] as String?,
        extraMinutes = j['extraMinutes'] as int?;
}

class ReviewContext {
  final String planId, place, day;
  /// Null : lieu d'un événement, sans fiche UNLIMITED.
  final String? placeId;
  final OutingReview? review;
  /// Écart mesuré avec accord, à confirmer.
  final int? measuredMinutes;
  final List<({String id, String name})> stops;
  ReviewContext.fromJson(Json j)
      : planId = j['planId'] as String,
        place = j['place'] as String,
        day = j['day'] as String,
        placeId = j['placeId'] as String?,
        review = j['review'] == null ? null : OutingReview.fromJson((j['review'] as Map).cast()),
        measuredMinutes = j['measuredMinutes'] as int?,
        stops = [for (final s in j['stops'] as List? ?? const []) (id: (s as Map)['id'] as String, name: s['name'] as String)];
}

class ReviewSettings {
  final bool askReview, marginConsent;
  final int? marginMinutes, suggestion;
  final String explanation;
  ReviewSettings.fromJson(Json j)
      : askReview = j['askReview'] as bool,
        marginConsent = j['marginConsent'] as bool,
        marginMinutes = j['marginMinutes'] as int?,
        suggestion = j['suggestion'] as int?,
        explanation = j['explanation'] as String;
}

/// Ce qui sera publié, mot pour mot.
class ReportPreview {
  final String? description, zone, visibleLater;
  final String type, observedOn, visibleNow;
  final List<String> removed;
  final DateTime expiresAt;
  ReportPreview.fromJson(Json j)
      : type = j['type'] as String,
        zone = j['zone'] as String?,
        description = j['description'] as String?,
        removed = _texts(j['removed']),
        observedOn = j['observedOn'] as String,
        expiresAt = DateTime.parse(j['expiresAt'] as String).toLocal(),
        visibleNow = j['visibleNow'] as String,
        visibleLater = j['visibleLater'] as String?;
}

/// Sortie à refaire ou modèle : des préférences, jamais un horaire de bus ni un prix.
class OutingTemplate {
  final String? id, startTime, transport;
  final String name, placeId, placeName;
  final DoorSettings door;
  final bool available;
  final List<String> notCopied, notes;
  OutingTemplate.fromJson(Json j)
      : id = j['id'] as String?,
        name = j['name'] as String,
        placeId = j['placeId'] as String,
        placeName = j['placeName'] as String,
        startTime = j['startTime'] as String?,
        transport = j['transport'] as String?,
        door = (j['door'] as Map).cast(),
        available = j['available'] as bool,
        notCopied = _texts(j['notCopied']),
        notes = _texts(j['notes']);
}
