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
        distanceKm = (j['distanceKm'] as num?)?.toDouble();

  int get unknownCount => needs.where((n) => n.result == 'unknown').length;
  int get unmetCount => needs.where((n) => n.result == 'unmet').length;
}

class AccessAttribute {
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
      : key = j['key'] as String,
        label = j['label'] as String,
        value = j['value'] as String?,
        status = j['status'] as String,
        source = j['source'] as String?,
        verifiedAt = j['verifiedAt'] == null ? null : _d(j['verifiedAt']),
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
  Review.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        rating = j['rating'] as int,
        accessibilityRating = j['accessibilityRating'] as int?,
        comment = j['comment'] as String?,
        author = j['author'] as String,
        createdAt = _d(j['createdAt']),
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
        upcomingEvents = (j['upcomingEvents'] as List).cast<Map<String, dynamic>>();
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
  PlanPlace.fromJson(Map<String, dynamic> j)
      : placeId = j['placeId'] as String,
        name = j['name'] as String,
        address = j['address'] as String,
        accessLevel = j['accessLevel'] as String,
        isDemo = j['isDemo'] as bool? ?? false,
        eventTitle = (j['event'] as Map?)?['title'] as String?,
        needs = (j['needs'] as List? ?? const []).map((e) => NeedCheck.fromJson(e as Map<String, dynamic>)).toList();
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

  Plan.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        intent = j['intent'] as String,
        status = j['status'] as String,
        title = j['title'] as String,
        date = _d(j['date']),
        feasibility = (j['content'] as Map)['feasibility'] as String,
        feasibilityReasons = _sl((j['content'] as Map)['feasibilityReasons']),
        place = (j['content'] as Map)['place'] == null ? null : PlanPlace.fromJson((j['content'] as Map)['place'] as Map<String, dynamic>),
        alternatives = ((j['content'] as Map)['alternatives'] as List).map((e) => PlanPlace.fromJson(e as Map<String, dynamic>)).toList(),
        steps = ((j['content'] as Map)['steps'] as List).map((e) => PlanStep.fromJson(e as Map<String, dynamic>)).toList(),
        timeline = ((j['content'] as Map)['timeline'] as List)
            .map((e) => (time: (e as Map)['time'] as String, label: e['label'] as String, kind: e['kind'] as String))
            .toList(),
        disclaimers = _sl((j['content'] as Map)['disclaimers']);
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
  final bool needsCompanion;
  final String? companionNotes;
  final List<Routine> routines;
  final int? prepTimeMinutes;
  final bool onboardingCompleted;

  Profile.fromJson(Map<String, dynamic> j)
      : displayName = j['displayName'] as String,
        email = j['email'] as String,
        city = j['city'] as String?,
        mobilityModes = _sl(j['mobilityModes']),
        transportPrefs = _sl(j['transportPrefs']),
        interests = _sl(j['interests']),
        interactionPrefs = (j['interactionPrefs'] as Map?)?.cast<String, dynamic>() ?? {},
        accessNeeds = _sl((j['sensitive'] as Map)['accessNeeds']),
        minDoorWidthCm = (j['sensitive'] as Map)['minDoorWidthCm'] as int?,
        needsCompanion = (j['sensitive'] as Map)['needsCompanion'] as bool? ?? false,
        companionNotes = (j['sensitive'] as Map)['companionNotes'] as String?,
        routines = ((j['sensitive'] as Map)['routines'] as List? ?? const []).map((e) => Routine.fromJson(e as Map<String, dynamic>)).toList(),
        prepTimeMinutes = (j['sensitive'] as Map)['prepTimeMinutes'] as int?,
        onboardingCompleted = j['onboardingCompleted'] as bool? ?? false;
}

class HomeData {
  final String greeting;
  final List<CalendarEvent> today;
  final List<({String id, String title, DateTime date, String status})> upcomingPlans;
  final List<PlaceSummary> recommended;
  final List<({String kind, String text})> reminders;
  final List<String> suggestions;

  HomeData.fromJson(Map<String, dynamic> j)
      : greeting = j['greeting'] as String,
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
