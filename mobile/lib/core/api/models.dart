import 'outing_check.dart';

// Modèles de données échangés avec l'API UNLIMITED.

DateTime _d(Object? v) => DateTime.parse(v as String).toLocal();
List<String> _sl(Object? v) => (v as List? ?? const []).map((e) => e.toString()).toList();

class NeedCheck {
  final String need;
  final String label;
  final String result; // met | unmet | unknown
  final String? status; // VERIFIED | DECLARED | null
  /// Besoin indispensable : jamais compensé par d'autres points positifs.
  final bool essential;
  /// Pourquoi l'information est inconnue : missing | contested | outdated | reported_issue.
  final String? reason;
  NeedCheck.fromJson(Map<String, dynamic> j)
      : need = j['need'] as String,
        label = j['label'] as String,
        result = j['result'] as String,
        status = j['status'] as String?,
        essential = j['essential'] as bool? ?? true,
        reason = j['reason'] as String?;
}

/// Provenance d'un lieu : réel (source ouverte, licence) ou fictif (démonstration). Jamais inventée côté app.
class Provenance {
  final String kind; // real | demo
  final String label;
  final String? source;
  final String? license;
  final String? attribution;
  final String? sourceUrl;
  final DateTime? sourceUpdatedAt;
  /// Ce que date [sourceUpdatedAt] (jeu de données entier ou objet précis).
  final String? sourceDateLabel;
  final DateTime? importedAt;
  /// Dernière vérification sur place (null = jamais vérifié sur place).
  final DateTime? lastVerifiedAt;
  const Provenance({required this.kind, required this.label, this.source, this.license, this.attribution, this.sourceUrl, this.sourceUpdatedAt, this.sourceDateLabel, this.importedAt, this.lastVerifiedAt});
  bool get isReal => kind == 'real';
  factory Provenance.fromJson(Map<String, dynamic>? j, {required bool isDemo}) {
    if (j == null) return Provenance(kind: isDemo ? 'demo' : 'real', label: isDemo ? 'Lieu fictif (démonstration)' : 'Données réelles');
    DateTime? d(Object? v) => v == null ? null : _d(v);
    return Provenance(
      kind: j['kind'] as String,
      label: j['label'] as String,
      source: j['source'] as String?,
      license: j['license'] as String?,
      attribution: j['attribution'] as String?,
      sourceUrl: j['sourceUrl'] as String?,
      sourceUpdatedAt: d(j['sourceUpdatedAt']),
      sourceDateLabel: j['sourceDateLabel'] as String?,
      importedAt: d(j['importedAt']),
      lastVerifiedAt: d(j['lastVerifiedAt']),
    );
  }
}

/// Freedom Score : compatibilité avec les besoins + niveau de confiance dans les données.
class FreedomScore {
  final String compatibility; // compatible | uncertain | incompatible | no_needs
  final int? compatibilityScore;
  final int confidence;
  final String confidenceLabel;
  final String summary;
  FreedomScore.fromJson(Map<String, dynamic> j)
      : compatibility = j['compatibility'] as String,
        compatibilityScore = (j['compatibilityScore'] as num?)?.toInt(),
        confidence = (j['confidence'] as num).toInt(),
        confidenceLabel = j['confidenceLabel'] as String,
        summary = j['summary'] as String;
}

class PlaceSummary {
  final String id;
  final String name;
  final String category;
  final String address;
  final String city;
  final double latitude;
  final double longitude;
  final bool isDemo;
  /// DEMO | IMPORTED | COMMUNITY | PARTNER
  final String origin;
  final String? sourceName;
  /// false si un besoin indispensable est explicitement non satisfait.
  final bool compatible;
  final String accessLevel;
  final List<NeedCheck> needs;
  final double? distanceKm;
  final String? photoUrl;
  final Provenance provenance;
  final FreedomScore? freedomScore;

  PlaceSummary.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = j['name'] as String,
        category = j['category'] as String,
        address = j['address'] as String,
        city = j['city'] as String,
        latitude = (j['latitude'] as num).toDouble(),
        longitude = (j['longitude'] as num).toDouble(),
        isDemo = j['isDemo'] as bool? ?? false,
        origin = j['origin'] as String? ?? ((j['isDemo'] as bool? ?? false) ? 'DEMO' : 'COMMUNITY'),
        sourceName = j['sourceName'] as String?,
        compatible = j['compatible'] as bool? ?? true,
        accessLevel = j['accessLevel'] as String,
        needs = (j['needs'] as List? ?? const []).map((e) => NeedCheck.fromJson(e as Map<String, dynamic>)).toList(),
        distanceKm = (j['distanceKm'] as num?)?.toDouble(),
        photoUrl = j['photoUrl'] as String?,
        provenance = Provenance.fromJson((j['provenance'] as Map?)?.cast<String, dynamic>(), isDemo: j['isDemo'] as bool? ?? false),
        freedomScore = j['freedomScore'] == null ? null : FreedomScore.fromJson((j['freedomScore'] as Map).cast<String, dynamic>());

  String? get freedomLabel => freedomScore?.summary;

  int get unknownCount => needs.where((n) => n.result == 'unknown').length;
  int get unmetCount => needs.where((n) => n.result == 'unmet').length;
}

class AccessAttribute {
  final DateTime? collectedAt;
  final DateTime? expiresAt;
  final String? evidenceReason;
  final String confidence;

  bool expiredAt(DateTime now) => stale || (expiresAt != null && !now.isBefore(expiresAt!));

  String confidenceAt(DateTime now) {
    // Déclaré sans date par la source (Acceslibre) : montré comme tel, jamais confirmé ni vérifié.
    final undated = status == 'DECLARED' && confidence == 'DECLARED' && collectedAt == null && expiresAt == null;
    final date = undated ? now : status == 'VERIFIED' ? verifiedAt : collectedAt;
    if (contested || expiredAt(now) || unknownReason != null || evidenceReason != null ||
        date == null || date.isAfter(now) || (expiresAt == null && !undated) ||
        (source ?? '').trim().isEmpty || (value ?? '').trim().isEmpty ||
        value!.trim().toLowerCase() == 'unknown') {
      return 'UNKNOWN';
    }
    if (status == 'VERIFIED' && confidence == 'VERIFIED') return 'VERIFIED';
    if (status == 'DECLARED' && (confidence == 'DECLARED' || confidence == 'CONFIRMED')) return confidence;
    return 'UNKNOWN';
  }

  final String key;
  final String label;
  final String? value;
  final String status;
  final String? source;
  final DateTime? verifiedAt;
  final bool stale;
  final bool contested;
  /// Raison lisible d'un statut inconnu (ex. « information contredite, à revérifier »).
  final String? unknownReason;
  AccessAttribute.fromJson(Map<String, dynamic> j)
      : collectedAt = DateTime.tryParse('${j['collectedAt']}')?.toLocal(),
        expiresAt = DateTime.tryParse('${j['expiresAt']}')?.toLocal(),
        evidenceReason = j['evidenceReason'] as String?,
        confidence = j['confidence'] as String? ?? 'UNKNOWN',
        key = j['key'] as String,
        label = j['label'] as String,
        value = j['value'] as String?,
        status = j['status'] as String,
        source = j['source'] as String?,
        verifiedAt = DateTime.tryParse('${j['verifiedAt']}')?.toLocal(),
        stale = j['stale'] as bool? ?? false,
        contested = j['contested'] as bool? ?? false,
        unknownReason = j['unknownReason'] as String?;
}

class Review {
  final String id;
  final int rating;
  final int? accessibilityRating;
  final String? comment;
  final String author;
  final DateTime createdAt;
  final bool mine;
  /// Pour mon avis seulement : PENDING | APPROVED | REJECTED, et le motif d'un refus.
  final String? textStatus, textReason;
  Review.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        rating = j['rating'] as int,
        accessibilityRating = j['accessibilityRating'] as int?,
        comment = j['comment'] as String?,
        author = j['author'] as String,
        createdAt = _d(j['createdAt']),
        textStatus = j['textStatus'] as String?,
        textReason = j['textReason'] as String?,
        mine = j['mine'] as bool? ?? false;
}

class PlaceDetail {
  final PlaceSummary summary;
  final String? description;
  final String? phone;
  final String? website;
  final String? source;
  final List<AccessAttribute> attributes;
  final bool isFavorite;
  final double? rating;
  final int reviewCount;
  final List<Review> reviews;
  final List<Map<String, dynamic>> openReports;
  final List<Map<String, dynamic>> upcomingEvents;
  final List<String> photoUrls;
  /// Crédit de la photo (auteur, licence, page source) : affiché à chaque fois que la photo l'est.
  final PhotoCredit? photoCredit;
  final List<({String key, String? oldValue, String newValue, String cause, DateTime changedAt})> history;

  PlaceDetail.fromJson(Map<String, dynamic> j)
      : summary = PlaceSummary.fromJson(j),
        description = j['description'] as String?,
        phone = j['phone'] as String?,
        website = j['website'] as String?,
        source = j['source'] as String?,
        attributes = (j['attributes'] as List).map((e) => AccessAttribute.fromJson(e as Map<String, dynamic>)).toList(),
        isFavorite = j['isFavorite'] as bool? ?? false,
        rating = (j['rating'] as num?)?.toDouble(),
        reviewCount = j['reviewCount'] as int? ?? 0,
        reviews = (j['reviews'] as List).map((e) => Review.fromJson(e as Map<String, dynamic>)).toList(),
        openReports = (j['openReports'] as List).cast<Map<String, dynamic>>(),
        upcomingEvents = (j['upcomingEvents'] as List).cast<Map<String, dynamic>>(),
        photoUrls = _sl(j['photoUrls']),
        photoCredit = j['photoCredit'] == null ? null : PhotoCredit.fromJson((j['photoCredit'] as Map).cast<String, dynamic>()),
        history = (j['history'] as List? ?? const [])
            .map((e) => (
                  key: (e as Map)['key'] as String,
                  oldValue: e['oldValue'] as String?,
                  newValue: e['newValue'] as String,
                  cause: e['cause'] as String,
                  changedAt: _d(e['changedAt']),
                ))
            .toList();
}

class PhotoCredit {
  final String author;
  final String license;
  final String? pageUrl;
  final String source;
  PhotoCredit.fromJson(Map<String, dynamic> j)
      : author = (j['author'] as String? ?? '').trim(),
        license = j['license'] as String? ?? '',
        pageUrl = j['pageUrl'] as String?,
        source = j['source'] as String? ?? 'Wikimedia Commons';
  String get text => '${author.isEmpty ? 'Auteur inconnu' : author} · $license · $source';
}

class ChecklistItem {
  final String id;
  final String stepId;
  final String label;
  final String kind; // action | prepare
  final bool done;
  const ChecklistItem({required this.id, required this.stepId, required this.label, required this.kind, required this.done});
  ChecklistItem.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        stepId = j['stepId'] as String,
        label = j['label'] as String,
        kind = j['kind'] as String,
        done = j['done'] as bool? ?? false;
  ChecklistItem copyWith({bool? done}) => ChecklistItem(id: id, stepId: stepId, label: label, kind: kind, done: done ?? this.done);
}

class CalendarEvent {
  final String id;
  final String title;
  final String category;
  final DateTime startAt;
  final DateTime endAt;
  final String? location;
  final String? notes;
  final bool isFixed;
  final bool routine;
  final String? planId;

  CalendarEvent({
    required this.id,
    required this.title,
    required this.category,
    required this.startAt,
    required this.endAt,
    this.location,
    this.notes,
    this.isFixed = false,
    this.routine = false,
    this.planId,
  });

  factory CalendarEvent.fromJson(Map<String, dynamic> j, {bool routine = false}) => CalendarEvent(
        id: j['id'] as String,
        title: j['title'] as String,
        category: j['category'] as String,
        startAt: _d(j['startAt']),
        endAt: _d(j['endAt']),
        location: j['location'] as String?,
        notes: j['notes'] as String?,
        isFixed: j['isFixed'] as bool? ?? false,
        routine: routine || (j['routine'] as bool? ?? false),
        planId: j['planId'] as String?,
      );
}

class Conflict {
  final String suggestion;
  final String aTitle;
  final String bTitle;
  final ({String eventId, DateTime startAt, DateTime endAt})? proposed;
  Conflict.fromJson(Map<String, dynamic> j)
      : suggestion = j['suggestion'] as String,
        aTitle = (j['a'] as Map)['title'] as String,
        bTitle = (j['b'] as Map)['title'] as String,
        proposed = j['proposedSlot'] == null
            ? null
            : (
                eventId: (j['proposedSlot'] as Map)['eventId'] as String,
                startAt: _d((j['proposedSlot'] as Map)['startAt']),
                endAt: _d((j['proposedSlot'] as Map)['endAt']),
              );
}

class CalendarRange {
  final List<CalendarEvent> events;
  final List<CalendarEvent> routines;
  final List<Conflict> conflicts;
  CalendarRange.fromJson(Map<String, dynamic> j)
      : events = (j['events'] as List).map((e) => CalendarEvent.fromJson(e as Map<String, dynamic>)).toList(),
        routines = (j['routines'] as List).map((e) => CalendarEvent.fromJson(e as Map<String, dynamic>, routine: true)).toList(),
        conflicts = (j['conflicts'] as List).map((e) => Conflict.fromJson(e as Map<String, dynamic>)).toList();

  List<CalendarEvent> get all => [...events, ...routines]..sort((a, b) => a.startAt.compareTo(b.startAt));
}

class PlanStep {
  final String id;
  final String title;
  final String status; // ok | warning | action_required | info
  final String summary;
  final List<String> details;
  final List<String> userActions;
  PlanStep.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        title = j['title'] as String,
        status = j['status'] as String,
        summary = j['summary'] as String,
        details = _sl(j['details']),
        userActions = _sl(j['userActions']);
}

class PlanPlace {
  final String placeId;
  final String name;
  final String address;
  final String accessLevel;
  final bool isDemo;
  final String? eventTitle;
  final List<NeedCheck> needs;
  /// Lieu d'un événement non référencé : pas de fiche UNLIMITED.
  final bool virtualVenue;
  PlanPlace.fromJson(Map<String, dynamic> j)
      : placeId = j['placeId'] as String,
        name = j['name'] as String,
        address = j['address'] as String,
        accessLevel = j['accessLevel'] as String,
        isDemo = j['isDemo'] as bool? ?? false,
        eventTitle = (j['event'] as Map?)?['title'] as String?,
        needs = (j['needs'] as List? ?? const []).map((e) => NeedCheck.fromJson(e as Map<String, dynamic>)).toList(),
        virtualVenue = j['virtualVenue'] as bool? ?? false;
}

/// Constat d'un plan : vérifié, incertain, manquant ou obstacle (jamais « accessible » dans l'ensemble).
class PlanFinding {
  final String state; // verified | uncertain | missing | obstacle
  final String topic;
  final String text;
  final String? source;
  final bool essential;
  final ({String label, String? route, String? phone})? action;
  PlanFinding.fromJson(Map<String, dynamic> j)
      : state = j['state'] as String,
        topic = j['topic'] as String,
        text = j['text'] as String,
        source = j['source'] as String?,
        essential = j['essential'] as bool? ?? false,
        action = j['action'] == null
            ? null
            : (label: (j['action'] as Map)['label'] as String, route: (j['action'] as Map)['route'] as String?, phone: (j['action'] as Map)['phone'] as String?);
}

/// Solution de repli proposée après un imprévu. Rien n'est appliqué sans choix explicite.
class PlanFallback {
  final String id;
  final String kind;
  final String title;
  final List<String> changes;
  final List<String> toConfirm;
  final List<({String name, String phone, String source})> contacts;
  PlanFallback.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        kind = j['kind'] as String,
        title = j['title'] as String,
        changes = _sl(j['changes']),
        toConfirm = _sl(j['toConfirm']),
        contacts = (j['contacts'] as List? ?? const []).map((e) => (name: (e as Map)['name'] as String, phone: e['phone'] as String, source: e['source'] as String)).toList();
}

class PlanFallbacks {
  final List<PlanFallback> solutions;
  final List<String> excluded;
  final String note;
  final bool placeGone;
  PlanFallbacks.fromJson(Map<String, dynamic> j)
      : solutions = (j['solutions'] as List).map((e) => PlanFallback.fromJson(e as Map<String, dynamic>)).toList(),
        excluded = _sl(j['excluded']),
        note = j['note'] as String,
        placeGone = j['placeGone'] as bool? ?? false;
}

class Plan {
  final String id;
  final String intent;
  final String status; // DRAFT | CONFIRMED | CANCELLED
  final String title;
  final DateTime date;
  final String feasibility;
  final List<String> feasibilityReasons;
  final PlanPlace? place;
  final List<PlanPlace> alternatives;
  final List<PlanStep> steps;
  final List<({String time, String label, String kind})> timeline;
  final List<String> disclaimers;
  final List<ChecklistItem> checklist;
  /// Freedom Move : trajet calculé ou forfaitaire (structure brute de l'API).
  final Map<String, dynamic>? travel;
  /// Freedom Night : événement à l'origine du plan.
  final Map<String, dynamic>? cultureEvent;
  final DateTime? returnDeadline;
  /// Plan validé : ce qui s'est dégradé depuis la validation (vide sinon).
  final List<String> alerts;
  /// Vide pour un plan enregistré avant la vague 8 : l'écran montre alors les raisons d'origine.
  final List<PlanFinding> findings;
  final String? headline;
  /// Plan d'origine que ce brouillon remplacera s'il est validé.
  final String? replacesId;
  /// Chronologie porte à porte, si la sortie a été vérifiée.
  final DoorToDoor? door;
  /// Seulement en réponse à une annulation : aides encore prévues pour cette sortie.
  final List<({String needId, String title, DateTime startAt, String? who, bool waiting})> helpLeft;

  Plan.fromJson(Map<String, dynamic> j)
      : helpLeft = [for (final h in (j['helpLeft'] as List? ?? const []).cast<Map>()) (needId: h['needId'] as String, title: h['title'] as String, startAt: _d(h['startAt']), who: h['who'] as String?, waiting: h['waiting'] as bool? ?? false)],
        id = j['id'] as String,
        intent = j['intent'] as String,
        status = j['status'] as String,
        title = j['title'] as String,
        date = _d(j['date']),
        alerts = _sl(j['alerts']),
        findings = ((j['content'] as Map)['findings'] as List? ?? const []).map((e) => PlanFinding.fromJson(e as Map<String, dynamic>)).toList(),
        headline = (j['content'] as Map)['headline'] as String?,
        replacesId = j['replacesId'] as String?,
        door = (j['content'] as Map)['door'] == null ? null : DoorToDoor.fromJson(((j['content'] as Map)['door'] as Map).cast()),
        feasibility = (j['content'] as Map)['feasibility'] as String,
        feasibilityReasons = _sl((j['content'] as Map)['feasibilityReasons']),
        place = (j['content'] as Map)['place'] == null ? null : PlanPlace.fromJson((j['content'] as Map)['place'] as Map<String, dynamic>),
        alternatives = ((j['content'] as Map)['alternatives'] as List).map((e) => PlanPlace.fromJson(e as Map<String, dynamic>)).toList(),
        steps = ((j['content'] as Map)['steps'] as List).map((e) => PlanStep.fromJson(e as Map<String, dynamic>)).toList(),
        timeline = ((j['content'] as Map)['timeline'] as List)
            .map((e) => (time: (e as Map)['time'] as String, label: e['label'] as String, kind: e['kind'] as String))
            .toList(),
        disclaimers = _sl((j['content'] as Map)['disclaimers']),
        checklist = (j['checklist'] as List? ?? const []).map((e) => ChecklistItem.fromJson(e as Map<String, dynamic>)).toList(),
        travel = ((j['content'] as Map)['travel'] as Map?)?.cast<String, dynamic>(),
        cultureEvent = ((j['content'] as Map)['cultureEvent'] as Map?)?.cast<String, dynamic>(),
        returnDeadline = (j['content'] as Map)['returnDeadline'] == null ? null : _d((j['content'] as Map)['returnDeadline']);
}

class Routine {
  final String label;
  final String startTime;
  final String endTime;
  final List<int> days;
  final bool fixed;
  const Routine({required this.label, required this.startTime, required this.endTime, required this.days, this.fixed = true});
  Routine.fromJson(Map<String, dynamic> j)
      : label = j['label'] as String,
        startTime = j['startTime'] as String,
        endTime = j['endTime'] as String,
        days = (j['days'] as List).cast<int>(),
        fixed = j['fixed'] as bool? ?? true;
  Map<String, dynamic> toJson() => {'label': label, 'startTime': startTime, 'endTime': endTime, 'days': days, 'fixed': fixed};
}

class Profile {
  final String displayName;
  final String email;
  final String? city;
  final List<String> mobilityModes;
  final List<String> transportPrefs;
  final List<String> interests;
  final Map<String, dynamic> interactionPrefs;
  final List<String> accessNeeds;
  final int? minDoorWidthCm;
  final int? maxStepCm;
  final bool needsCompanion;
  final String? companionNotes;
  final List<Routine> routines;
  final int? prepTimeMinutes;
  final bool onboardingCompleted;
  /// USER | MODERATOR (le rôle est attribué hors application).
  final String role;
  final DateTime? privacyAcceptedAt;
  /// Version de « Vos données » lue à l'inscription ; null pour un compte plus ancien.
  final String? privacyVersion;
  /// Seuil d'âge déclaré à l'inscription (jamais l'âge) ; null pour un compte plus ancien.
  final int? ageThreshold;
  final String timeZone;
  /// null = tous les besoins déclarés sont indispensables.
  final List<String>? essentialNeeds;
  final bool aiExternalConsent;
  /// Accord explicite pour les besoins d'accessibilité (version courante du texte), et sa date.
  final bool needsConsent;
  final DateTime? needsConsentAt;
  final String? homeStopId;
  final int maxWalkMinutes;
  final String? returnBy;
  final int transferBufferMinutes;

  bool get isModerator => role == 'MODERATOR';
  bool isEssential(String need) => essentialNeeds == null ? accessNeeds.contains(need) : essentialNeeds!.contains(need);

  Profile.fromJson(Map<String, dynamic> j)
      : role = j['role'] as String? ?? 'USER',
        privacyAcceptedAt = j['privacyAcceptedAt'] == null ? null : _d(j['privacyAcceptedAt']),
        privacyVersion = j['privacyVersion'] as String?,
        ageThreshold = (j['ageDeclaration'] as Map?)?['threshold'] as int?,
        timeZone = j['timeZone'] as String? ?? 'Europe/Paris',
        essentialNeeds = (j['sensitive'] as Map)['essentialNeeds'] == null ? null : _sl((j['sensitive'] as Map)['essentialNeeds']),
        aiExternalConsent = j['aiExternalConsent'] as bool? ?? false,
        needsConsent = (j['needsConsent'] as Map?)?['granted'] as bool? ?? false,
        needsConsentAt = (j['needsConsent'] as Map?)?['acceptedAt'] == null ? null : _d((j['needsConsent'] as Map)['acceptedAt']),
        homeStopId = (j['sensitive'] as Map)['homeStopId'] as String?,
        maxWalkMinutes = (j['sensitive'] as Map)['maxWalkMinutes'] as int? ?? 10,
        returnBy = (j['sensitive'] as Map)['returnBy'] as String?,
        transferBufferMinutes = (j['sensitive'] as Map)['transferBufferMinutes'] as int? ?? 4,
        displayName = j['displayName'] as String,
        email = j['email'] as String,
        city = j['city'] as String?,
        mobilityModes = _sl(j['mobilityModes']),
        transportPrefs = _sl(j['transportPrefs']),
        interests = _sl(j['interests']),
        interactionPrefs = (j['interactionPrefs'] as Map?)?.cast<String, dynamic>() ?? {},
        accessNeeds = _sl((j['sensitive'] as Map)['accessNeeds']),
        minDoorWidthCm = (j['sensitive'] as Map)['minDoorWidthCm'] as int?,
        maxStepCm = (j['sensitive'] as Map)['maxStepCm'] as int?,
        needsCompanion = (j['sensitive'] as Map)['needsCompanion'] as bool? ?? false,
        companionNotes = (j['sensitive'] as Map)['companionNotes'] as String?,
        routines = ((j['sensitive'] as Map)['routines'] as List? ?? const []).map((e) => Routine.fromJson(e as Map<String, dynamic>)).toList(),
        prepTimeMinutes = (j['sensitive'] as Map)['prepTimeMinutes'] as int?,
        onboardingCompleted = j['onboardingCompleted'] as bool? ?? false;
}

/// Texte de l'accord demandé avant d'enregistrer des besoins d'accessibilité (écrit et versionné côté serveur).
class NeedsConsentText {
  final String version;
  final String title;
  final String intro;
  final List<String> points;
  final String checkbox;
  NeedsConsentText.fromJson(Map<String, dynamic> j)
      : version = j['version'] as String,
        title = j['title'] as String,
        intro = j['intro'] as String,
        points = _sl(j['points']),
        checkbox = j['checkbox'] as String;
}

/// « Ensuite » : la prochaine chose qui compte.
class NextUp {
  final String title;
  final String category;
  final DateTime startAt;
  final DateTime endAt;
  final bool ongoing;
  final DateTime? prepAt;
  final DateTime? departAt;
  final String? location;
  final String? planId;
  final String route;
  NextUp.fromJson(Map<String, dynamic> j)
      : title = j['title'] as String,
        category = j['category'] as String,
        startAt = _d(j['startAt']),
        endAt = _d(j['endAt']),
        ongoing = j['ongoing'] as bool? ?? false,
        prepAt = j['prepAt'] == null ? null : _d(j['prepAt']),
        departAt = j['departAt'] == null ? null : _d(j['departAt']),
        location = j['location'] as String?,
        planId = j['planId'] as String?,
        route = j['route'] as String;
}

class HomeData {
  final NextUp? next;
  /// À confirmer avant de partir : points ouverts, conflits, aides, brouillons, changements.
  final List<({String kind, String text, String? detail, String route})> toConfirm;
  /// Horaires de transport : à jour, bientôt périmés, périmés ou absents.
  final ({String state, String label})? transit;
  /// Sortie en cours, ou sortie du jour à lancer.
  final ({String planId, String place, bool active})? outing;
  /// Sortie récente dont on peut faire le bilan.
  final ({String planId, String place, String day})? review;
  final String greeting;
  final List<CalendarEvent> today;
  final List<({String id, String title, DateTime date, String status})> upcomingPlans;
  final List<PlaceSummary> recommended;
  final List<({String kind, String text})> reminders;
  final List<String> suggestions;
  final List<EventSummary> upcomingEvents;
  final List<({String id, String label, bool done, String route})> setup;
  final String? homeStopName;
  final String? returnBy;

  HomeData.fromJson(Map<String, dynamic> j)
      : next = j['next'] == null ? null : NextUp.fromJson((j['next'] as Map).cast<String, dynamic>()),
        toConfirm = j['toConfirm'] == null
            // Serveur plus ancien : les rappels d'origine.
            ? (j['reminders'] as List)
                .map((e) => (kind: (e as Map)['kind'] as String, text: e['text'] as String, detail: null as String?, route: switch (e['kind']) { 'conflict' => '/calendar', 'profile' => '/profile/needs', _ => '/planner' }))
                .toList()
            : (j['toConfirm'] as List).map((e) => (kind: (e as Map)['kind'] as String, text: e['text'] as String, detail: e['detail'] as String?, route: e['route'] as String)).toList(),
        outing = j['outing'] == null ? null : (planId: (j['outing'] as Map)['planId'] as String, place: (j['outing'] as Map)['place'] as String, active: (j['outing'] as Map)['active'] as bool),
        review = j['review'] == null ? null : (planId: (j['review'] as Map)['planId'] as String, place: (j['review'] as Map)['place'] as String, day: (j['review'] as Map)['day'] as String),
        transit = j['transit'] == null ? null : (state: (j['transit'] as Map)['state'] as String, label: (j['transit'] as Map)['label'] as String),
        upcomingEvents = (j['upcomingEvents'] as List? ?? const []).map((e) => EventSummary.fromJson(e as Map<String, dynamic>)).toList(),
        setup = (j['setup'] as List? ?? const [])
            .map((e) => (id: (e as Map)['id'] as String, label: e['label'] as String, done: e['done'] as bool, route: e['route'] as String))
            .toList(),
        homeStopName = ((j['mobility'] as Map?)?['homeStop'] as Map?)?['name'] as String?,
        returnBy = (j['mobility'] as Map?)?['returnBy'] as String?,
        greeting = j['greeting'] as String,
        today = (j['today'] as List).map((e) => CalendarEvent.fromJson(e as Map<String, dynamic>)).toList(),
        upcomingPlans = (j['upcomingPlans'] as List)
            .map((e) => (id: (e as Map)['id'] as String, title: e['title'] as String, date: _d(e['date']), status: e['status'] as String))
            .toList(),
        recommended = (j['recommended'] as List).map((e) => PlaceSummary.fromJson(e as Map<String, dynamic>)).toList(),
        reminders = (j['reminders'] as List).map((e) => (kind: (e as Map)['kind'] as String, text: e['text'] as String)).toList(),
        suggestions = _sl(j['suggestions']);
}

class ChatMessage {
  final String id;
  final String role;
  final String content;
  final Map<String, dynamic>? payload;
  final DateTime createdAt;
  ChatMessage.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        role = j['role'] as String,
        content = j['content'] as String,
        payload = (j['payload'] as Map?)?.cast<String, dynamic>(),
        createdAt = _d(j['createdAt']);
}

// ── Phase 2 ──────────────────────────────────────────────────────────────────

/// Freedom Night : événement réel (DATAtourisme). Les champs absents de la source restent null.
class EventSummary {
  final String id;
  final String title;
  final List<String> types;
  final DateTime startDate;
  final DateTime? endDate;
  final bool allDay;
  final String? venueName;
  final String? city;
  final bool hasBookingLink;
  final bool hasAccessibilityInfo;
  final bool isDemo;
  final bool favorite;
  EventSummary.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        title = j['title'] as String,
        types = _sl(j['types']),
        startDate = _d(j['startDate']),
        endDate = j['endDate'] == null ? null : _d(j['endDate']),
        allDay = j['allDay'] as bool? ?? true,
        venueName = j['venueName'] as String?,
        city = j['city'] as String?,
        hasBookingLink = j['hasBookingLink'] as bool? ?? false,
        hasAccessibilityInfo = j['hasAccessibilityInfo'] as bool? ?? false,
        isDemo = j['isDemo'] as bool? ?? false,
        favorite = j['favorite'] as bool? ?? false;
  /// Plusieurs jours (exposition, marché…) : affiché comme une période.
  bool get isPeriod => endDate != null && endDate!.difference(startDate).inHours > 24;
}

class EventDetail {
  final EventSummary summary;
  final String? description;
  final String? street;
  final String? postalCode;
  final String? placeId;
  final String? email;
  final String? phone;
  final String? website;
  final String? bookingUrl;
  final String? priceText;
  final String? accessibilityText;
  final List<String> accessibilityLabels;
  final String accessibilityStatus; // published_by_source | not_published
  final String accessibilityAdvice;
  final String ticketNote;
  final String source;
  final String? sourceUrl;
  final String license;
  final DateTime? sourceUpdatedAt;
  EventDetail.fromJson(Map<String, dynamic> j)
      : summary = EventSummary.fromJson(j),
        description = j['description'] as String?,
        street = j['street'] as String?,
        postalCode = j['postalCode'] as String?,
        placeId = j['placeId'] as String?,
        email = (j['contacts'] as Map)['email'] as String?,
        phone = (j['contacts'] as Map)['phone'] as String?,
        website = (j['contacts'] as Map)['website'] as String?,
        bookingUrl = j['bookingUrl'] as String?,
        priceText = j['priceText'] as String?,
        accessibilityText = (j['accessibility'] as Map)['text'] as String?,
        accessibilityLabels = _sl((j['accessibility'] as Map)['labels']),
        accessibilityStatus = (j['accessibility'] as Map)['status'] as String,
        accessibilityAdvice = (j['accessibility'] as Map)['advice'] as String,
        ticketNote = (j['ticketAvailability'] as Map)['note'] as String,
        source = (j['provenance'] as Map)['source'] as String,
        sourceUrl = (j['provenance'] as Map)['sourceUrl'] as String?,
        license = (j['provenance'] as Map)['license'] as String,
        sourceUpdatedAt = (j['provenance'] as Map)['sourceUpdatedAt'] == null ? null : _d((j['provenance'] as Map)['sourceUpdatedAt']);
}

class EventPage {
  final List<EventSummary> items;
  final int total;
  final bool hasMore;
  EventPage.fromJson(Map<String, dynamic> j)
      : items = (j['items'] as List).map((e) => EventSummary.fromJson(e as Map<String, dynamic>)).toList(),
        total = (j['total'] as num).toInt(),
        hasMore = j['hasMore'] as bool? ?? false;
}

/// Freedom Move : arrêt d'un réseau connu du serveur (STAN, TCL…). L'accessibilité n'est affichée que si une source la déclare.
class TransitStop {
  final String id;
  final String name;
  final String accessibility; // declared_accessible_gtfs | declared_accessible_osm | declared_limited_osm | declared_not_accessible | unknown
  final String? accessibilitySource;
  /// Nom court du réseau, absent des anciens serveurs.
  final String? network;
  TransitStop.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = j['name'] as String,
        accessibility = j['accessibility'] as String? ?? 'unknown',
        accessibilitySource = j['accessibilitySource'] as String?,
        network = j['network'] as String?;
}

class SessionInfo {
  final String id;
  final String device;
  final DateTime lastUsedAt;
  final bool current;
  SessionInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        device = j['device'] as String,
        lastUsedAt = _d(j['lastUsedAt']),
        current = j['current'] as bool? ?? false;
}

class ConversationInfo {
  final String id;
  final String? title;
  final DateTime updatedAt;
  ConversationInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        title = j['title'] as String?,
        updatedAt = _d(j['updatedAt']);
}
