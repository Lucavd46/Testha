/// Modèles de la vague 3 : Freedom Admin (démarches) et Freedom Copilot 3.0 (permissions, mémoire, résumé).
library;

import 'pieces.dart';

typedef Json = Map<String, dynamic>;

class AdminSource {
  final String label, url, readOn;
  final String? publisherCheckedOn;
  const AdminSource({required this.label, required this.url, required this.readOn, this.publisherCheckedOn});
  factory AdminSource.fromJson(Json j) =>
      AdminSource(label: j['label'] as String, url: j['url'] as String, readOn: j['readOn'] as String, publisherCheckedOn: j['publisherCheckedOn'] as String?);
}

class AdminGuideEntry {
  final String kind, name, short;
  final List<String> facts;
  final List<AdminSource> sources;
  const AdminGuideEntry({required this.kind, required this.name, required this.short, required this.facts, required this.sources});
  factory AdminGuideEntry.fromJson(Json j) => AdminGuideEntry(
        kind: j['kind'] as String,
        name: j['name'] as String,
        short: j['short'] as String,
        facts: (j['facts'] as List).cast<String>(),
        sources: (j['sources'] as List).map((e) => AdminSource.fromJson((e as Map).cast())).toList(),
      );
}

class AdminGuide {
  final List<AdminGuideEntry> items;
  final List<({String key, String label})> statuses;
  final bool documentStorageEnabled;
  final String documentStorageReason;
  const AdminGuide({required this.items, required this.statuses, required this.documentStorageEnabled, required this.documentStorageReason});
  factory AdminGuide.fromJson(Json j) => AdminGuide(
        items: (j['items'] as List).map((e) => AdminGuideEntry.fromJson((e as Map).cast())).toList(),
        statuses: (j['statuses'] as List).map((e) => (key: (e as Map)['key'] as String, label: e['label'] as String)).toList(),
        documentStorageEnabled: (j['documentStorage'] as Map)['enabled'] as bool,
        documentStorageReason: (j['documentStorage'] as Map)['reason'] as String,
      );
}

class AdminDeadline {
  final String id, label, dueOn;
  final bool auto;
  final DateTime? doneAt;
  final List<int> remindDays;
  const AdminDeadline({required this.id, required this.label, required this.dueOn, required this.auto, this.doneAt, this.remindDays = const []});
  factory AdminDeadline.fromJson(Json j) => AdminDeadline(
        id: j['id'] as String,
        label: j['label'] as String,
        dueOn: j['dueOn'] as String,
        auto: j['auto'] as bool? ?? false,
        doneAt: j['doneAt'] == null ? null : DateTime.parse(j['doneAt'] as String),
        remindDays: ((j['remindDays'] as List?) ?? const []).cast<int>(),
      );
  bool get done => doneAt != null;
}

class AdminChecklistItem {
  final String key, label;
  final String? hint;
  final bool required, done;
  final SlotPiece? piece;
  const AdminChecklistItem({required this.key, required this.label, this.hint, required this.required, required this.done, this.piece});
  factory AdminChecklistItem.fromJson(Json j) =>
      AdminChecklistItem(key: j['key'] as String, label: j['label'] as String, hint: j['hint'] as String?, required: j['required'] as bool, done: j['done'] as bool, piece: j['piece'] == null ? null : SlotPiece.fromJson((j['piece'] as Map).cast()));
}

class AdminHistoryEntry {
  final String kind, note;
  final DateTime createdAt;
  const AdminHistoryEntry({required this.kind, required this.note, required this.createdAt});
  factory AdminHistoryEntry.fromJson(Json j) => AdminHistoryEntry(kind: j['kind'] as String, note: j['note'] as String, createdAt: DateTime.parse(j['createdAt'] as String));
}

class AdminCaseSummary {
  final String id, kind, title, status, statusLabel;
  final AdminDeadline? nextDeadline;
  const AdminCaseSummary({required this.id, required this.kind, required this.title, required this.status, required this.statusLabel, this.nextDeadline});
  factory AdminCaseSummary.fromJson(Json j) => AdminCaseSummary(
        id: j['id'] as String,
        kind: j['kind'] as String,
        title: j['title'] as String,
        status: j['status'] as String,
        statusLabel: j['statusLabel'] as String,
        nextDeadline: j['nextDeadline'] == null ? null : AdminDeadline.fromJson((j['nextDeadline'] as Map).cast()),
      );
}

class AdminCase {
  final String id, kind, title, status, statusLabel;
  final String? organism, reference, notes, submittedOn, decidedOn, rightsEndOn;
  final List<AdminChecklistItem> checklist;
  final List<AdminDeadline> deadlines;
  final List<AdminHistoryEntry> history;
  final String guideName, guideShort, renewalText;
  final List<String> facts;
  final List<AdminSource> sources;
  final List<MyItem> mine;
  final List<Deposit> deposits;
  const AdminCase({
    required this.id, required this.kind, required this.title, required this.status, required this.statusLabel,
    this.organism, this.reference, this.notes, this.submittedOn, this.decidedOn, this.rightsEndOn,
    required this.checklist, required this.deadlines, required this.history,
    required this.guideName, required this.guideShort, required this.renewalText, required this.facts, required this.sources,
    this.mine = const [], this.deposits = const [],
  });
  factory AdminCase.fromJson(Json j) {
    final g = (j['guide'] as Map).cast<String, dynamic>();
    return AdminCase(
      id: j['id'] as String,
      kind: j['kind'] as String,
      title: j['title'] as String,
      status: j['status'] as String,
      statusLabel: j['statusLabel'] as String,
      organism: j['organism'] as String?,
      reference: j['reference'] as String?,
      notes: j['notes'] as String?,
      submittedOn: j['submittedOn'] as String?,
      decidedOn: j['decidedOn'] as String?,
      rightsEndOn: j['rightsEndOn'] as String?,
      checklist: (j['checklist'] as List).map((e) => AdminChecklistItem.fromJson((e as Map).cast())).toList(),
      deadlines: (j['deadlines'] as List).map((e) => AdminDeadline.fromJson((e as Map).cast())).toList(),
      history: (j['history'] as List).map((e) => AdminHistoryEntry.fromJson((e as Map).cast())).toList(),
      guideName: g['name'] as String,
      guideShort: g['short'] as String,
      renewalText: (g['renewal'] as Map)['text'] as String,
      mine: [for (final e in j['mine'] as List? ?? const []) MyItem.fromJson((e as Map).cast())],
      deposits: [for (final e in j['deposits'] as List? ?? const []) Deposit.fromJson((e as Map).cast())],
      facts: (g['facts'] as List).cast<String>(),
      sources: (g['sources'] as List).map((e) => AdminSource.fromJson((e as Map).cast())).toList(),
    );
  }
  int get requiredCount => checklist.where((i) => i.required).length;
  int get requiredDone => checklist.where((i) => i.required && i.done).length;
}

class AdminLetter {
  final String subject, body, notice;
  final List<String> checks;
  const AdminLetter({required this.subject, required this.body, required this.notice, required this.checks});
  factory AdminLetter.fromJson(Json j) =>
      AdminLetter(subject: j['subject'] as String, body: j['body'] as String, notice: j['notice'] as String, checks: (j['checks'] as List).cast<String>());
}

class CopilotModuleInfo {
  final String key, label, reads;
  const CopilotModuleInfo({required this.key, required this.label, required this.reads});
}

class CopilotSettings {
  final Map<String, bool> permissions;
  final bool memoryOn;
  final List<CopilotModuleInfo> modules;
  const CopilotSettings({required this.permissions, required this.memoryOn, required this.modules});
  factory CopilotSettings.fromJson(Json j) => CopilotSettings(
        permissions: (j['permissions'] as Map).map((k, v) => MapEntry(k as String, v as bool)),
        memoryOn: j['memoryOn'] as bool,
        modules: ((j['modules'] as List?) ?? const [])
            .map((e) => CopilotModuleInfo(key: (e as Map)['key'] as String, label: e['label'] as String, reads: e['reads'] as String))
            .toList(),
      );
}

class CopilotMemoryItem {
  final String id, content, kind;
  const CopilotMemoryItem({required this.id, required this.content, required this.kind});
  factory CopilotMemoryItem.fromJson(Json j) => CopilotMemoryItem(id: j['id'] as String, content: j['content'] as String, kind: j['kind'] as String);
}

/// Élément de planning préparé par le Copilot. Il pré-remplit un formulaire : rien n'est écrit sans « Enregistrer ».
class CopilotDraft {
  /// Présent : déplacer cet élément existant. Absent : nouvel élément.
  final String? eventId;
  final String title;
  final String? category, location;
  final DateTime startAt, endAt;
  CopilotDraft.fromJson(Json j)
      : eventId = j['eventId'] as String?,
        title = j['title'] as String,
        category = j['category'] as String?,
        location = j['location'] as String?,
        startAt = DateTime.parse(j['startAt'] as String).toLocal(),
        endAt = DateTime.parse(j['endAt'] as String).toLocal();
}

class BriefingSuggestion {
  final String module, kind, text;
  final int priority;
  final List<String> alternatives;
  final List<({String label, String route, CopilotDraft? draft})> actions;
  const BriefingSuggestion({required this.module, required this.kind, required this.text, required this.priority, required this.alternatives, required this.actions});
  factory BriefingSuggestion.fromJson(Json j) => BriefingSuggestion(
        module: j['module'] as String,
        kind: j['kind'] as String,
        text: j['text'] as String,
        priority: j['priority'] as int,
        alternatives: ((j['alternatives'] as List?) ?? const []).cast<String>(),
        actions: (j['actions'] as List).map((e) => (label: (e as Map)['label'] as String, route: e['route'] as String, draft: e['draft'] == null ? null : CopilotDraft.fromJson((e['draft'] as Map).cast()))).toList(),
      );
}

class Briefing {
  final String date;
  final List<String> modulesUsed;
  final List<({String module, String text})> lines;
  final List<BriefingSuggestion> suggestions;
  const Briefing({required this.date, required this.modulesUsed, required this.lines, required this.suggestions});
  factory Briefing.fromJson(Json j) => Briefing(
        date: j['date'] as String,
        modulesUsed: (j['modulesUsed'] as List).cast<String>(),
        lines: (j['lines'] as List).map((e) => (module: (e as Map)['module'] as String, text: e['text'] as String)).toList(),
        suggestions: (j['suggestions'] as List).map((e) => BriefingSuggestion.fromJson((e as Map).cast())).toList(),
      );
}
