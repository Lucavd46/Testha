/// Contrats du carnet de logements (/homes). Verdicts, totaux et questions viennent du serveur ; l'app n'en calcule aucun.
library;

import 'outing_check.dart' show Json;

List<Json> _list(Object? v) => [for (final x in v as List) (x as Map).cast<String, dynamic>()];

class HomeReason {
  final String kind, label, why;
  final List<String> works;
  HomeReason.fromJson(Json j) : kind = j['kind'] as String, label = j['label'] as String, why = j['why'] as String, works = (j['works'] as List).cast();
}

class HomeCriterion {
  final String key, group, kind, label, level;
  final bool custom;
  final int? want;
  HomeCriterion.fromJson(Json j)
      : key = j['key'] as String,
        group = j['group'] as String,
        kind = j['kind'] as String,
        label = j['label'] as String,
        level = j['level'] as String,
        custom = j['custom'] as bool,
        want = j['want'] as int?;
  bool get measure => kind != 'yes';
}

typedef HomeDestination = ({String id, String label, int? maxMinutes, bool must});

class HomeSearch {
  final int version, marginMm;
  final int? maxCents;
  final bool budgetMust;
  final String? budgetText, moveIn;
  final String marginText;
  final List<HomeDestination> destinations;
  final List<HomeCriterion> criteria;
  HomeSearch.fromJson(Json j)
      : version = j['version'] as int,
        marginMm = j['marginMm'] as int,
        maxCents = (j['budget'] as Map)['maxCents'] as int?,
        budgetMust = (j['budget'] as Map)['must'] as bool,
        budgetText = j['budgetText'] as String?,
        moveIn = j['moveIn'] as String?,
        marginText = j['marginText'] as String,
        destinations = [for (final d in _list(j['destinations'])) (id: d['id'] as String, label: d['label'] as String, maxMinutes: d['maxMinutes'] as int?, must: d['must'] as bool)],
        criteria = [for (final c in _list(j['criteria'])) HomeCriterion.fromJson(c)];
}

class HomeBrief {
  final String id, name, status, verdict, monthlyText, availableText;
  final String? area, floorText, worksText, visited;
  final List<HomeReason> blocked;
  final List<String> toCheck, less;
  final int questions;
  final bool priceUnknown;
  HomeBrief.fromJson(Json j)
      : id = j['id'] as String,
        name = j['name'] as String,
        status = j['status'] as String,
        verdict = j['verdict'] as String,
        monthlyText = j['monthlyText'] as String,
        availableText = j['availableText'] as String,
        area = j['area'] as String?,
        floorText = j['floorText'] as String?,
        worksText = j['worksText'] as String?,
        visited = j['visited'] as String?,
        blocked = [for (final r in _list(j['blocked'])) HomeReason.fromJson(r)],
        toCheck = (j['toCheck'] as List).cast(),
        less = (j['less'] as List).cast(),
        questions = j['questions'] as int,
        priceUnknown = j['priceUnknown'] as bool? ?? false;
}

class HomeList {
  final HomeSearch search;
  final List<HomeBrief> items;
  /// Logements masqués par le filtre de montant.
  final int hidden;
  /// Copie du téléphone, montrée sans réseau.
  final DateTime? savedAt;
  HomeList.fromJson(Json j, {this.savedAt}) : search = HomeSearch.fromJson((j['search'] as Map).cast()), items = [for (final h in _list(j['items'])) HomeBrief.fromJson(h)], hidden = j['hidden'] as int;
}

class HomeRow {
  final String key, group, kind, label, level, state, text;
  final String? why, wantText, remark;
  final List<String> works;
  /// Mesure plausible, en millimètres.
  final (int, int)? range;
  HomeRow.fromJson(Json j)
      : key = j['key'] as String,
        group = j['group'] as String,
        kind = j['kind'] as String,
        label = j['label'] as String,
        level = j['level'] as String,
        state = (j['cell'] as Map)['state'] as String,
        text = (j['cell'] as Map)['text'] as String,
        why = (j['cell'] as Map)['why'] as String?,
        wantText = j['wantText'] as String?,
        remark = j['remark'] as String?,
        works = (j['works'] as List).cast(),
        range = switch (j['range']) { [final int a, final int b] => (a, b), _ => null };
  bool get measure => kind != 'yes';
}

class HomeFact {
  final String id, key, text, source, sourceText, dayText;
  final String? by, note;
  final bool aside, old;
  HomeFact.fromJson(Json j)
      : id = j['id'] as String,
        key = j['key'] as String,
        text = j['text'] as String,
        source = j['source'] as String,
        sourceText = j['sourceText'] as String,
        dayText = j['dayText'] as String,
        by = j['by'] as String?,
        note = j['note'] as String?,
        aside = j['aside'] as bool,
        old = j['old'] as bool;
}

class HomeTravel {
  final String id, label, state, text;
  final String? why, stepFree, how;
  final int? minutes;
  final bool must;
  HomeTravel.fromJson(Json j)
      : id = j['id'] as String,
        label = j['label'] as String,
        state = j['state'] as String,
        text = j['text'] as String,
        why = j['why'] as String?,
        must = j['must'] as bool,
        minutes = (j['travel'] as Map?)?['minutes'] as int?,
        stepFree = (j['travel'] as Map?)?['stepFree'] as String?,
        how = (j['travel'] as Map?)?['how'] as String?;
}

typedef HomeWork = ({String id, String label, String? key, String? about, int? costCents, String? costText, bool ask});

class Home {
  final String id, name, status, verdict, monthlyText, availableText, note;
  final String? ad, area, floorText, availableFrom, depositText, notes, worksText, message;
  final int version, questions;
  final int? floor, rentCents, chargesCents, depositCents;
  final List<HomeReason> blocked;
  final List<String> toCheck, less;
  final List<HomeRow> rows;
  final List<HomeTravel> travels;
  final List<HomeFact> facts;
  final List<HomeWork> works;
  final List<({String dayText, int answers})> visits;
  /// Jour de la copie lue sur le téléphone, faute de réseau. null : réponse du serveur.
  final DateTime? savedAt;
  Home.fromJson(Json j, {this.savedAt})
      : id = j['id'] as String,
        name = j['name'] as String,
        status = j['status'] as String,
        verdict = j['verdict'] as String,
        monthlyText = j['monthlyText'] as String,
        availableText = j['availableText'] as String,
        note = j['note'] as String,
        ad = j['ad'] as String?,
        area = j['area'] as String?,
        floorText = j['floorText'] as String?,
        availableFrom = j['availableFrom'] as String?,
        depositText = j['depositText'] as String?,
        notes = j['notes'] as String?,
        worksText = j['worksText'] as String?,
        message = j['message'] as String?,
        version = j['version'] as int,
        questions = (j['questions'] as List).length,
        floor = j['floor'] as int?,
        rentCents = (j['money'] as Map)['rentCents'] as int?,
        chargesCents = (j['money'] as Map)['chargesCents'] as int?,
        depositCents = (j['money'] as Map)['depositCents'] as int?,
        blocked = [for (final r in _list(j['blocked'])) HomeReason.fromJson(r)],
        toCheck = (j['toCheck'] as List).cast(),
        less = (j['less'] as List).cast(),
        rows = [for (final r in _list(j['rows'])) HomeRow.fromJson(r)],
        travels = [for (final t in _list(j['travels'])) HomeTravel.fromJson(t)],
        facts = [for (final f in _list(j['facts'])) HomeFact.fromJson(f)],
        works = [
          for (final w in _list(j['works'])) (id: w['id'] as String, label: w['label'] as String, key: w['key'] as String?, about: w['about'] as String?, costCents: w['costCents'] as int?, costText: w['costText'] as String?, ask: w['ask'] as bool),
        ],
        visits = [for (final v in _list(j['visits'])) (dayText: v['dayText'] as String, answers: v['answers'] as int)];
  HomeRow? row(String key) => rows.where((r) => r.key == key).firstOrNull;
}

/// Passage reconnu dans une annonce collée : une proposition, jamais une réponse enregistrée.
typedef AdFound = ({String field, Object value, String text, String excerpt});
List<AdFound> adFoundOf(Object? v) => [for (final f in _list(v)) (field: f['field'] as String, value: f['value'] as Object, text: f['text'] as String, excerpt: f['excerpt'] as String)];
