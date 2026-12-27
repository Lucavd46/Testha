/// Modèles Phase 3 : Freedom Life (agenda, routines, aides, partages) et Freedom Pass.
DateTime _d(Object? v) => DateTime.parse(v as String).toLocal();
DateTime? _dn(Object? v) => v == null ? null : _d(v);
List<int> _il(Object? v) => (v as List? ?? const []).map((e) => (e as num).toInt()).toList();
List<String> _sl(Object? v) => (v as List? ?? const []).map((e) => e.toString()).toList();

class AgendaItem {
  final String id;
  /// event | occurrence | profile_routine | prep | help
  final String kind;
  final String title;
  final String category;
  final DateTime startAt;
  final DateTime endAt;
  final bool isFixed;
  final bool prescribed;
  final String? helperId;
  final String? helperName;
  final int prepMinutes;
  final List<int> reminderMinutes;
  final String? location;
  final String? notes;
  final String? routineId;
  final String? occurrenceDate;
  final bool moved;
  final String? parentId;
  /// Aide humaine : besoin d'origine, et état tant que personne ne vient (TO_COVER | PENDING | PROPOSED).
  final String? needId, toCover;

  AgendaItem.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        kind = j['kind'] as String,
        title = j['title'] as String,
        category = j['category'] as String,
        startAt = _d(j['startAt']),
        endAt = _d(j['endAt']),
        isFixed = j['isFixed'] as bool? ?? false,
        prescribed = j['prescribed'] as bool? ?? false,
        helperId = j['helperId'] as String?,
        helperName = j['helperName'] as String?,
        prepMinutes = (j['prepMinutes'] as num?)?.toInt() ?? 0,
        reminderMinutes = _il(j['reminderMinutes']),
        location = j['location'] as String?,
        notes = j['notes'] as String?,
        routineId = j['routineId'] as String?,
        occurrenceDate = j['occurrenceDate'] as String?,
        moved = j['moved'] as bool? ?? false,
        parentId = j['parentId'] as String?,
        needId = j['needId'] as String?,
        toCover = j['toCover'] as String?;

  bool get isPrep => kind == 'prep';
  bool get isEvent => kind == 'event';
}

class LifeResolution {
  final Map<String, dynamic> target;
  final String title;
  final DateTime startAt;
  final DateTime endAt;
  LifeResolution.fromJson(Map<String, dynamic> j)
      : target = (j['target'] as Map).cast<String, dynamic>(),
        title = j['title'] as String,
        startAt = _d(j['startAt']),
        endAt = _d(j['endAt']);
}

class LifeConflict {
  final String kind;
  final String message;
  final String aTitle;
  final String bTitle;
  final LifeResolution? resolution;
  LifeConflict.fromJson(Map<String, dynamic> j)
      : kind = j['kind'] as String,
        message = j['message'] as String,
        aTitle = (j['a'] as Map)['title'] as String,
        bTitle = (j['b'] as Map)['title'] as String,
        resolution = j['resolution'] == null ? null : LifeResolution.fromJson((j['resolution'] as Map).cast<String, dynamic>());
}

class LifeIssue {
  final String kind;
  final String? itemId;
  final String date;
  final String message;
  LifeIssue.fromJson(Map<String, dynamic> j)
      : kind = j['kind'] as String,
        itemId = j['itemId'] as String?,
        date = j['date'] as String,
        message = j['message'] as String;
}

class LifeSettings {
  final String dayStart;
  final String dayEnd;
  final int minBreakMinutes;
  final int? maxActivitiesPerDay;
  final List<int> defaultReminderMinutes;
  final String? quietStart;
  final String? quietEnd;
  final bool lockScreenDetails;
  const LifeSettings({
    this.dayStart = '08:00',
    this.dayEnd = '22:00',
    this.minBreakMinutes = 0,
    this.maxActivitiesPerDay,
    this.defaultReminderMinutes = const [60],
    this.quietStart = '22:00',
    this.quietEnd = '07:30',
    this.lockScreenDetails = false,
  });
  factory LifeSettings.fromJson(Map<String, dynamic>? j) => j == null
      ? const LifeSettings()
      : LifeSettings(
          dayStart: j['dayStart'] as String? ?? '08:00',
          dayEnd: j['dayEnd'] as String? ?? '22:00',
          minBreakMinutes: (j['minBreakMinutes'] as num?)?.toInt() ?? 0,
          maxActivitiesPerDay: (j['maxActivitiesPerDay'] as num?)?.toInt(),
          defaultReminderMinutes: j['defaultReminderMinutes'] == null ? const [60] : _il(j['defaultReminderMinutes']),
          quietStart: j['quietStart'] as String?,
          quietEnd: j['quietEnd'] as String?,
          lockScreenDetails: j['lockScreenDetails'] as bool? ?? false,
        );
  Map<String, dynamic> toJson() => {
        'dayStart': dayStart,
        'dayEnd': dayEnd,
        'minBreakMinutes': minBreakMinutes,
        'maxActivitiesPerDay': maxActivitiesPerDay,
        'defaultReminderMinutes': defaultReminderMinutes,
        'quietStart': quietStart,
        'quietEnd': quietEnd,
        'lockScreenDetails': lockScreenDetails,
      };
}

class HelperRef {
  final String id;
  final String name;
  final String role;
  final bool availabilityDeclared;
  HelperRef.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = j['name'] as String,
        role = j['role'] as String,
        availabilityDeclared = j['availabilityDeclared'] as bool? ?? false;
}

class Agenda {
  final List<AgendaItem> items;
  final List<LifeConflict> conflicts;
  final List<LifeIssue> issues;
  final List<HelperRef> helpers;
  final LifeSettings settings;
  /// Données servies depuis le cache hors ligne (date de la dernière synchronisation)
  final DateTime? cachedAt;
  Agenda({required this.items, required this.conflicts, required this.issues, required this.helpers, required this.settings, this.cachedAt});
  factory Agenda.fromJson(Map<String, dynamic> j, {DateTime? cachedAt}) => Agenda(
        items: (j['items'] as List).map((e) => AgendaItem.fromJson((e as Map).cast<String, dynamic>())).toList(),
        conflicts: (j['conflicts'] as List? ?? const []).map((e) => LifeConflict.fromJson((e as Map).cast<String, dynamic>())).toList(),
        issues: (j['issues'] as List? ?? const []).map((e) => LifeIssue.fromJson((e as Map).cast<String, dynamic>())).toList(),
        helpers: (j['helpers'] as List? ?? const []).map((e) => HelperRef.fromJson((e as Map).cast<String, dynamic>())).toList(),
        settings: LifeSettings.fromJson((j['settings'] as Map?)?.cast<String, dynamic>()),
        cachedAt: cachedAt,
      );

  List<AgendaItem> on(DateTime day) => items.where((i) => i.startAt.year == day.year && i.startAt.month == day.month && i.startAt.day == day.day).toList();
}

class DaySummary {
  final String date;
  final List<String> lines;
  final int conflicts;
  final int issues;
  final List<({DateTime startAt, DateTime endAt})> freeWindows;
  final DateTime? cachedAt;
  DaySummary.fromJson(Map<String, dynamic> j, {this.cachedAt})
      : date = j['date'] as String,
        lines = _sl(j['lines']),
        conflicts = ((j['counts'] as Map?)?['conflicts'] as num?)?.toInt() ?? 0,
        issues = ((j['counts'] as Map?)?['issues'] as num?)?.toInt() ?? 0,
        freeWindows = (j['freeWindows'] as List? ?? const []).map((e) => (startAt: _d((e as Map)['startAt']), endAt: _d(e['endAt']))).toList();
}

class LifeRoutine {
  final String id;
  final String title;
  final String category;
  final bool prescribed;
  final bool isFixed;
  final String freq;
  final int interval;
  final List<int> byWeekday;
  final int? byMonthDay;
  final String startTime;
  final int durationMinutes;
  final String startsOn;
  final String? endsOn;
  final String? helperId;
  final String? helperName;
  final int prepMinutes;
  final List<int> reminderMinutes;
  final String recurrenceLabel;
  final List<({String date, String kind})> exceptions;
  LifeRoutine.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        title = j['title'] as String,
        category = j['category'] as String,
        prescribed = j['prescribed'] as bool? ?? false,
        isFixed = j['isFixed'] as bool? ?? true,
        freq = j['freq'] as String,
        interval = (j['interval'] as num?)?.toInt() ?? 1,
        byWeekday = _il(j['byWeekday']),
        byMonthDay = (j['byMonthDay'] as num?)?.toInt(),
        startTime = j['startTime'] as String,
        durationMinutes = (j['durationMinutes'] as num).toInt(),
        startsOn = j['startsOn'] as String,
        endsOn = j['endsOn'] as String?,
        helperId = j['helperId'] as String?,
        helperName = j['helperName'] as String?,
        prepMinutes = (j['prepMinutes'] as num?)?.toInt() ?? 0,
        reminderMinutes = _il(j['reminderMinutes']),
        recurrenceLabel = j['recurrenceLabel'] as String? ?? '',
        exceptions = (j['exceptions'] as List? ?? const []).map((e) => (date: (e as Map)['date'] as String, kind: e['kind'] as String)).toList();
}

class HelperPerson {
  final String id;
  final String name;
  final String role;
  final String? phone;
  final String? notes;
  final List<({int weekday, String startTime, String endTime})> availabilities;
  final List<({String id, DateTime startAt, DateTime endAt, String? note})> absences;
  HelperPerson.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = j['name'] as String,
        role = j['role'] as String,
        phone = j['phone'] as String?,
        notes = j['notes'] as String?,
        availabilities = (j['availabilities'] as List? ?? const [])
            .map((e) => (weekday: ((e as Map)['weekday'] as num).toInt(), startTime: e['startTime'] as String, endTime: e['endTime'] as String))
            .toList(),
        absences = (j['absences'] as List? ?? const [])
            .map((e) => (id: (e as Map)['id'] as String, startAt: _d(e['startAt']), endAt: _d(e['endAt']), note: e['note'] as String?))
            .toList();
}

class ShareInfo {
  final String id;
  final String kind;
  final String? label;
  final String state;
  final DateTime? expiresAt;
  final DateTime createdAt;
  final int accessCount;
  final DateTime? lastAccessAt;
  final Map<String, dynamic> scope;
  ShareInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        kind = j['kind'] as String,
        label = j['label'] as String?,
        state = j['state'] as String,
        expiresAt = _dn(j['expiresAt']),
        createdAt = _d(j['createdAt']),
        accessCount = (j['accessCount'] as num?)?.toInt() ?? 0,
        lastAccessAt = _dn(j['lastAccessAt']),
        scope = (j['scope'] as Map? ?? const {}).cast<String, dynamic>();
  bool get active => state == 'active';
}

class ReminderInfo {
  final String id;
  final DateTime at;
  final String title;
  final String publicText;
  final bool quiet;
  final bool important;
  ReminderInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        at = _d(j['at']),
        title = j['title'] as String,
        publicText = j['publicText'] as String,
        quiet = j['quiet'] as bool? ?? false,
        important = j['important'] as bool? ?? false;
}

// ── Freedom Pass ──

class PassContent {
  String? firstName;
  List<String> mobilityModes;
  String? mobilityDetails;
  List<String> accessNeeds;
  String? accessDetails;
  List<String> supportNeeds;
  String? supportDetails;
  List<String> commPrefs;
  List<String> languages;
  String? commDetails;
  List<({String label, String value})> practical;

  PassContent({
    this.firstName,
    List<String>? mobilityModes,
    this.mobilityDetails,
    List<String>? accessNeeds,
    this.accessDetails,
    List<String>? supportNeeds,
    this.supportDetails,
    List<String>? commPrefs,
    List<String>? languages,
    this.commDetails,
    List<({String label, String value})>? practical,
  })  : mobilityModes = mobilityModes ?? [],
        accessNeeds = accessNeeds ?? [],
        supportNeeds = supportNeeds ?? [],
        commPrefs = commPrefs ?? [],
        languages = languages ?? [],
        practical = practical ?? [];

  factory PassContent.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> m(String k) => (j[k] as Map? ?? const {}).cast<String, dynamic>();
    return PassContent(
      firstName: m('identity')['firstName'] as String?,
      mobilityModes: _sl(m('mobility')['modes']),
      mobilityDetails: m('mobility')['details'] as String?,
      accessNeeds: _sl(m('access')['needs']),
      accessDetails: m('access')['details'] as String?,
      supportNeeds: _sl(m('support')['needs']),
      supportDetails: m('support')['details'] as String?,
      commPrefs: _sl(m('communication')['prefs']),
      languages: _sl(m('communication')['languages']),
      commDetails: m('communication')['details'] as String?,
      practical: (m('practical')['items'] as List? ?? const []).map((e) => (label: (e as Map)['label'] as String, value: e['value'] as String)).toList(),
    );
  }

  static String? _n(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
  Map<String, dynamic> toJson() => {
        'identity': {'firstName': _n(firstName)},
        'mobility': {'modes': mobilityModes, 'details': _n(mobilityDetails)},
        'access': {'needs': accessNeeds, 'details': _n(accessDetails)},
        'support': {'needs': supportNeeds, 'details': _n(supportDetails)},
        'communication': {'prefs': commPrefs, 'languages': languages, 'details': _n(commDetails)},
        'practical': {'items': [for (final p in practical) {'label': p.label, 'value': p.value}]},
      };
}

class PassSection {
  final String key;
  final String title;
  final List<String> lines;
  PassSection.fromJson(Map<String, dynamic> j)
      : key = j['key'] as String,
        title = j['title'] as String,
        lines = _sl(j['lines']);
  Map<String, dynamic> toJson() => {'key': key, 'title': title, 'lines': lines};
}

class PassWarning {
  final String section;
  final String field;
  final List<String> categories;
  PassWarning.fromJson(Map<String, dynamic> j)
      : section = j['section'] as String,
        field = j['field'] as String,
        categories = _sl(j['categories']);
}

class PassData {
  final PassContent content;
  final DateTime? updatedAt;
  final List<PassWarning> warnings;
  PassData.fromJson(Map<String, dynamic> j)
      : content = PassContent.fromJson((j['content'] as Map).cast<String, dynamic>()),
        updatedAt = _dn(j['updatedAt']),
        warnings = (j['warnings'] as List? ?? const []).map((e) => PassWarning.fromJson((e as Map).cast<String, dynamic>())).toList();
}

class PassPreview {
  final List<PassSection> rendered;
  final List<PassWarning> warnings;
  final List<String> emptySections;
  PassPreview.fromJson(Map<String, dynamic> j)
      : rendered = (j['rendered'] as List).map((e) => PassSection.fromJson((e as Map).cast<String, dynamic>())).toList(),
        warnings = (j['warnings'] as List? ?? const []).map((e) => PassWarning.fromJson((e as Map).cast<String, dynamic>())).toList(),
        emptySections = _sl(j['emptySections']);
}

class CreatedShare {
  final String id;
  final String url;
  final DateTime expiresAt;
  CreatedShare.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        url = j['url'] as String,
        expiresAt = _d(j['expiresAt']);
}
