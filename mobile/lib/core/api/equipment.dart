/// Contrats des équipements (/equipment). Les critères, distances et prises sont jugés par le serveur.
library;

import 'outing_check.dart' show Json;

List<T> _list<T>(Object? v, T Function(Json) f) => [for (final x in v as List) f((x as Map).cast())];

const equipmentKinds = {'electric_wheelchair': 'Fauteuil électrique', 'manual_wheelchair': 'Fauteuil manuel', 'scooter': 'Scooter', 'walking_aid': 'Aide à la marche', 'other': 'Autre équipement'};

typedef ItemDate = ({String label, String on, String onText, bool past});
typedef ItemProvider = ({String name, String? phone, String? hours});

class EquipmentItem {
  final String id, kind, kindText, name;
  final String? model, charger, sizeText;
  final num? widthCm, lengthCm, heightCm, weightKg, rangeKm;
  final int? passageCm, stepCm;
  final List<String> accessories;
  final List<({String label, String? where})> documents;
  final ItemProvider? provider;
  final List<ItemDate> dates;
  EquipmentItem.fromJson(Json j)
      : id = j['id'] as String,
        kind = j['kind'] as String,
        kindText = j['kindText'] as String,
        name = j['name'] as String,
        model = j['model'] as String?,
        charger = j['charger'] as String?,
        sizeText = j['sizeText'] as String?,
        widthCm = j['widthCm'] as num?,
        lengthCm = j['lengthCm'] as num?,
        heightCm = j['heightCm'] as num?,
        weightKg = j['weightKg'] as num?,
        rangeKm = j['rangeKm'] as num?,
        passageCm = j['passageCm'] as int?,
        stepCm = j['stepCm'] as int?,
        accessories = (j['accessories'] as List).cast(),
        documents = _list(j['documents'], (d) => (label: d['label'] as String, where: d['where'] as String?)),
        provider = j['provider'] == null ? null : (name: (j['provider'] as Map)['name'] as String, phone: (j['provider'] as Map)['phone'] as String?, hours: (j['provider'] as Map)['hours'] as String?),
        dates = _list(j['dates'], (d) => (label: d['label'] as String, on: d['on'] as String, onText: d['onText'] as String, past: d['past'] as bool));
}

typedef Kit = ({String type, String label, List<String> lines, bool custom});

class Equipment {
  final int version;
  final String? currentId;
  /// L'équipement utilisé ne correspond plus aux critères du profil.
  final bool outOfSync;
  final List<EquipmentItem> items;
  final List<Kit> kits;
  Equipment.fromJson(Json j)
      : version = j['version'] as int,
        currentId = j['currentId'] as String?,
        outOfSync = j['outOfSync'] as bool,
        items = _list(j['items'], EquipmentItem.fromJson),
        kits = _list(j['kits'], (k) => (type: k['type'] as String, label: k['label'] as String, lines: (k['lines'] as List).cast<String>(), custom: k['custom'] as bool));
  EquipmentItem? item(String? id) => items.where((i) => i.id == id).firstOrNull;
}

typedef Criterion = ({String label, String before, String after, bool changed, String? note});
typedef PlanEffect = ({String id, String title, String place, String dateText, bool confirmed, bool worse, List<String> lines});

class EquipmentPreview {
  final int version, checked;
  final String id, name, kindText, note, token;
  final List<Criterion> criteria;
  final List<PlanEffect> plans;
  EquipmentPreview.fromJson(Json j)
      : version = j['version'] as int,
        checked = j['checked'] as int,
        id = (j['item'] as Map)['id'] as String,
        name = (j['item'] as Map)['name'] as String,
        kindText = (j['item'] as Map)['kindText'] as String,
        note = j['note'] as String,
        token = j['token'] as String,
        criteria = _list(j['criteria'], (c) => (label: c['label'] as String, before: c['before'] as String, after: c['after'] as String, changed: c['changed'] as bool, note: c['note'] as String?)),
        plans = _list(j['plans'], (p) => (id: p['id'] as String, title: p['title'] as String, place: p['place'] as String, dateText: p['dateText'] as String, confirmed: p['status'] == 'CONFIRMED', worse: p['state'] == 'worse', lines: (p['lines'] as List).cast<String>()));
}

typedef KitLine = ({String text, bool done});
/// `field` : partie que la personne peut renseigner ; null quand elle vient du trajet calculé.
typedef DistancePart = ({String label, num? km, String? field, bool estimated});

class ChargePoint {
  final Json json;
  ChargePoint(this.json);
  String get id => json['id'] as String;
  String get label => json['label'] as String;
  String? get available => json['available'] as String?;
  String? get compatible => json['compatible'] as String?;
  String get source => json['source'] as String;
  String get sourceText => json['sourceText'] as String;
  String get state => json['state'] as String;
  List<String> get reasons => (json['reasons'] as List).cast();
}

class OutingPrep {
  final int version, left;
  final String planId, title, kitType, distanceState, distanceTitle, distanceNote, chargeState, chargeTitle;
  final String? placeId, itemName, itemKind;
  final List<({String type, String label})> types;
  final List<KitLine> lines;
  final List<DistancePart> parts;
  final num knownKm;
  final num? marginKm, rangeKm;
  final List<ChargePoint> points;
  OutingPrep.fromJson(Json j) : this._(j, (j['kit'] as Map).cast(), (j['distance'] as Map).cast(), (j['charge'] as Map).cast(), (j['item'] as Map?)?.cast());
  OutingPrep._(Json j, Json k, Json d, Json c, Json? i)
      : version = j['version'] as int,
        planId = j['planId'] as String,
        title = j['title'] as String,
        placeId = j['placeId'] as String?,
        itemName = i?['name'] as String?,
        itemKind = i?['kindText'] as String?,
        kitType = k['type'] as String,
        left = k['left'] as int,
        types = _list(k['types'], (t) => (type: t['type'] as String, label: t['label'] as String)),
        lines = _list(k['lines'], (l) => (text: l['text'] as String, done: l['done'] as bool)),
        distanceState = d['state'] as String,
        distanceTitle = d['title'] as String,
        distanceNote = d['note'] as String,
        parts = _list(d['parts'], (p) => (label: p['label'] as String, km: p['km'] as num?, field: p['field'] as String?, estimated: p['estimated'] as bool)),
        knownKm = d['knownKm'] as num,
        marginKm = d['marginKm'] as num?,
        rangeKm = d['rangeKm'] as num?,
        chargeState = c['state'] as String,
        chargeTitle = c['title'] as String,
        points = _list(c['points'], ChargePoint.new);
}

typedef Contact = ({String name, String role, String? phone, String? hours});
typedef CardLine = ({String key, String label, String text, bool on});
typedef KnownReturn = ({String title, String text, bool past});

class Breakdown {
  final String? itemName, itemKind, planTitle;
  final List<Contact> contacts;
  final List<CardLine> card;
  final List<KnownReturn> returns;
  final List<({String name, String phone, String details, String source})> services;
  final String ask, note;
  Breakdown.fromJson(Json j)
      : itemName = (j['item'] as Map?)?['name'] as String?,
        itemKind = (j['item'] as Map?)?['kindText'] as String?,
        planTitle = (j['plan'] as Map?)?['title'] as String?,
        contacts = _list(j['contacts'], (c) => (name: c['name'] as String, role: c['role'] as String, phone: c['phone'] as String?, hours: c['hours'] as String?)),
        card = _list(j['card'], (c) => (key: c['key'] as String, label: c['label'] as String, text: c['text'] as String, on: c['on'] as bool)),
        returns = _list(j['returns'], (r) => (title: r['title'] as String, text: r['text'] as String, past: r['past'] as bool)),
        services = _list(j['services'], (s) => (name: s['name'] as String, phone: s['phone'] as String, details: s['details'] as String, source: s['source'] as String)),
        ask = j['ask'] as String,
        note = j['note'] as String;
}
