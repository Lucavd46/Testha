/// Contrats des frais d'une sortie de groupe (/together/groups/:id/outings/:outingId/costs).
/// Parts, soldes, règlements et textes d'argent viennent du serveur ; l'app n'en calcule aucun.
library;

import 'outing_check.dart' show Json;

List<T> _l<T>(Object? v, T Function(Json) f) => [for (final x in v as List? ?? const []) f((x as Map).cast<String, dynamic>())];
Json? _m(Object? v) => (v as Map?)?.cast<String, dynamic>();

class CostPerson {
  final String id, name, balanceText;
  final bool me, guest, out, gone, canLeave;
  final String? sponsor;
  /// now : accord sur les comptes actuels. before : accord sur une version d'avant.
  final String? approved;
  CostPerson.fromJson(Json j)
      : id = j['id'] as String,
        name = j['name'] as String,
        balanceText = j['balanceText'] as String,
        me = j['me'] as bool,
        guest = j['guest'] as bool,
        out = j['out'] as bool,
        gone = j['gone'] as bool,
        canLeave = j['canLeave'] as bool,
        sponsor = j['sponsor'] as String?,
        approved = j['approved'] as String?;
}

/// Membre du groupe qui n'est pas encore dans les comptes.
typedef CostMember = ({String id, String name, bool me, bool going});

class CostShare {
  final String personId, name, text;
  final int cents;
  final bool exempt;
  CostShare.fromJson(Json j) : personId = j['personId'] as String, name = j['name'] as String, text = j['text'] as String, cents = j['cents'] as int, exempt = j['exempt'] as bool;
}

class CostRevision {
  final int n, cents;
  final String kind, label, currency, text, mode, by;
  final String? originalText, payerId, payer, reason, originalCurrency;
  final int? originalCents;
  final DateTime at;
  final List<CostShare> shares;
  CostRevision.fromJson(Json j)
      : n = j['n'] as int,
        cents = j['cents'] as int,
        kind = j['kind'] as String,
        label = j['label'] as String,
        currency = j['currency'] as String,
        text = j['text'] as String,
        mode = j['mode'] as String,
        by = j['by'] as String,
        originalText = j['originalText'] as String?,
        originalCents = _m(j['original'])?['cents'] as int?,
        originalCurrency = _m(j['original'])?['currency'] as String?,
        payerId = j['payerId'] as String?,
        payer = j['payer'] as String?,
        reason = j['reason'] as String?,
        at = DateTime.parse(j['at'] as String).toLocal(),
        shares = _l(j['shares'], CostShare.fromJson);
  bool get planned => kind == 'planned';
}

class CostExpense {
  final String id;
  final bool canEdit;
  final ({String by, DateTime at, String? reason})? cancelled;
  final CostRevision current;
  final List<CostRevision> history;
  CostExpense.fromJson(Json j)
      : id = j['id'] as String,
        canEdit = j['canEdit'] as bool,
        cancelled = switch (_m(j['cancelled'])) { null => null, final c => (by: c['by'] as String, at: DateTime.parse(c['at'] as String).toLocal(), reason: c['reason'] as String?) },
        current = CostRevision.fromJson(_m(j['current'])!),
        history = _l(j['history'], CostRevision.fromJson);
}

class CostPayment {
  final String id, from, to, text, on;
  final bool confirmed, cancelled, canConfirm, canCancel;
  CostPayment.fromJson(Json j)
      : id = j['id'] as String,
        from = j['from'] as String,
        to = j['to'] as String,
        text = j['text'] as String,
        on = j['on'] as String,
        confirmed = j['confirmed'] as bool,
        cancelled = j['cancelled'] as bool,
        canConfirm = j['canConfirm'] as bool,
        canCancel = j['canCancel'] as bool;
}

class CostTransfer {
  final String fromId, toId, from, to, currency, text;
  final int cents;
  final bool mine;
  CostTransfer.fromJson(Json j)
      : fromId = j['fromId'] as String,
        toId = j['toId'] as String,
        from = j['from'] as String,
        to = j['to'] as String,
        currency = j['currency'] as String,
        text = j['text'] as String,
        cents = j['cents'] as int,
        mine = j['mine'] as bool;
}

typedef CostItem = ({String id, String label, int cents, String currency, String text});

/// Mon plafond et mes frais personnels : le serveur ne les rend qu'à leur auteur.
class CostPrivate {
  final int? capCents;
  final String? capText;
  final List<CostItem> items;
  const CostPrivate({this.capCents, this.capText, this.items = const []});
  CostPrivate.fromJson(Json j)
      : capCents = j['capCents'] as int?,
        capText = j['capText'] as String?,
        items = _l(j['items'], (i) => (id: i['id'] as String, label: i['label'] as String, cents: i['cents'] as int, currency: i['currency'] as String, text: i['text'] as String));
  /// Corps à renvoyer entier : [cap] vaut (null,) pour retirer le plafond.
  Json body({(int?,)? cap, List<Json>? items}) =>
      {'capCents': cap == null ? capCents : cap.$1, 'items': items ?? [for (final i in this.items) itemJson(i.id, i.label, i.cents, i.currency)]};
  static Json itemJson(String id, String label, int cents, String currency) => {'id': id, 'label': label, 'cents': cents, 'currency': currency};
}

class OutingCosts {
  final String title;
  final String? meId;
  final bool canWrite, started, sees, isOwner;
  final int count, rev, currencies;
  /// Pseudos des personnes qui lisent ces montants.
  final List<String> audience;
  final List<CostPerson> people;
  final List<CostMember> members;
  final List<CostExpense> expenses;
  final List<CostPayment> payments;
  final List<CostTransfer> settle;
  final List<String> plannedTotals, actualTotals;
  final CostPrivate own;
  final ({String spentText, bool over, String gapText})? cap;
  final ({String? state, String? beforeText, String nowText})? approval;
  OutingCosts.fromJson(Json j)
      : title = j['title'] as String,
        meId = j['meId'] as String?,
        canWrite = j['canWrite'] as bool,
        started = j['started'] as bool,
        sees = j['sees'] as bool,
        isOwner = j['isOwner'] == true,
        count = j['count'] as int,
        rev = j['rev'] as int? ?? 0,
        currencies = j['currencies'] as int? ?? 0,
        audience = (j['audience'] as List).cast(),
        people = _l(j['people'], CostPerson.fromJson),
        members = _l(j['members'], (m) => (id: m['id'] as String, name: m['name'] as String, me: m['me'] == true, going: m['going'] == true)),
        expenses = _l(j['expenses'], CostExpense.fromJson),
        payments = _l(j['payments'], CostPayment.fromJson),
        settle = _l(j['settle'], CostTransfer.fromJson),
        plannedTotals = _l(_m(j['totals'])?['planned'], (t) => t['text'] as String),
        actualTotals = _l(_m(j['totals'])?['actual'], (t) => t['text'] as String),
        own = j['private'] == null ? const CostPrivate() : CostPrivate.fromJson(_m(j['private'])!),
        cap = switch (_m(j['cap'])) { null => null, final c => (spentText: c['spentText'] as String, over: c['over'] as bool, gapText: c['gapText'] as String) },
        approval = switch (_m(j['approval'])) { null => null, final a => (state: a['state'] as String?, beforeText: a['beforeText'] as String?, nowText: a['nowText'] as String) };
  CostPerson? get me => people.where((p) => p.me).firstOrNull;
  CostExpense? expense(String id) => expenses.where((e) => e.id == id).firstOrNull;
}

/// Parts calculées avant validation. [approved] : accords qui seront à redonner.
typedef CostPreview = ({List<CostShare> shares, String totalText, List<String> audience, List<String> approved});
CostPreview costPreviewOf(Json j) => (shares: _l(j['shares'], CostShare.fromJson), totalText: j['totalText'] as String, audience: (j['audience'] as List).cast<String>(), approved: (j['approved'] as List).cast<String>());
