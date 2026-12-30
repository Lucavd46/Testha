import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show rootBundle;
import '../../design/labels.dart' show dayLabel;
import '../api/ideas.dart' show dismissReasons;

/// « Mode essai » : l'application complète sans aucun serveur, avec des données fictives embarquées.
///
/// Sert à essayer l'app (TalkBack, contacteur, grands textes, widget, rappels) avant toute mise en ligne.
/// Cet adaptateur remplace la couche réseau de Dio : aucune requête ne quitte l'appareil. Les lectures viennent
/// de réponses réelles de l'API enregistrées par `tools/demo/capture.mjs` ; les actions courantes modifient une
/// copie en mémoire, perdue à la fermeture. Toute autre action répond clairement qu'elle n'est pas disponible.
class DemoServer implements HttpClientAdapter {
  DemoServer({Future<String> Function()? load, DateTime Function()? now})
      : _load = load ?? (() => rootBundle.loadString('assets/demo/snapshot.json')),
        _now = now ?? DateTime.now;

  final Future<String> Function() _load;
  final DateTime Function() _now;
  Future<DemoData>? _data;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final data = await (_data ??= _load().then((raw) => DemoData(jsonDecode(raw) as Map<String, dynamic>, _now)));
    final uri = Uri.parse(options.path);
    final query = {...uri.queryParameters, for (final e in options.queryParameters.entries) e.key: '${e.value}'};
    final body = options.data is Map ? (options.data as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final (status, json) = data.handle(options.method.toUpperCase(), uri.path, query, body);
    // Un corps vide n'est pas du JSON : même réponse que l'API (204 sans contenu).
    return ResponseBody.fromString(json == null ? '' : jsonEncode(json), status, headers: {
      if (json != null) Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

typedef DemoReply = (int status, Object? json);
typedef DemoJson = Map<String, dynamic>;

final _isoDateTime = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$');
/// Heure écrite avec son décalage : c'est l'heure murale qui avance, le décalage reste.
final _isoOffset = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$');
final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');
const _days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
const _months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
final _frenchDate = RegExp('(${_days.join('|')}) (\\d{1,2})(?:er)? (${_months.join('|')})', caseSensitive: false);

String _date(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// État du mode essai : réponses enregistrées, décalées d'un nombre entier de semaines jusqu'à aujourd'hui
/// (les jours de la semaine et les heures locales sont conservés).
class DemoData {
  DemoData(DemoJson snapshot, this._now) {
    _monday = DateTime.parse(snapshot['monday'] as String);
    final today = _now();
    final days = DateTime.utc(today.year, today.month, today.day).difference(DateTime.utc(_monday.year, _monday.month, _monday.day)).inDays;
    _weeks = days < 0 ? 0 : days ~/ 7;
    final get = snapshot['get'] as DemoJson;
    // Faits datés (guide officiel, source de transport, version des règles) : jamais décalés.
    const facts = {'/admin/guide', '/move/source', '/together/rules', '/auth/privacy', '/me/consents/needs'};
    _get = {for (final e in get.entries) e.key: facts.contains(e.key) ? e.value : _shift(e.value)};
    // Une version de texte ressemble à une date, mais n'en est pas une.
    if ((_get['/me/profile'] as Map?)?['needsConsent'] case final Map c) c['version'] = (_get['/me/consents/needs'] as Map?)?['version'];
    // L'enregistrement contient plusieurs profils de même pseudo, dont le mien : impossibles à distinguer à l'écran.
    final seen = {((_get['/together'] as Map?)?['me'] as Map?)?['alias']};
    (((_get['/together/discover'] as Map?)?['items']) as List?)?.retainWhere((p) => seen.add((p as Map)['alias']));
    _agenda = _shift(snapshot['agenda']) as DemoJson;
    _dayByDate = {for (final e in (snapshot['days'] as DemoJson).entries) _shift(e.key) as String: _shift(e.value) as DemoJson};
    _reminders = _shift(snapshot['reminders']) as DemoJson;
    _chat = (_shift(snapshot['chat']) as List).cast<DemoJson>();
    _outingChecks = (_shift(snapshot['outingChecks'] ?? const {}) as Map).cast<String, dynamic>();
    _ideas = (_shift(snapshot['ideas']) as Map?)?.cast<String, dynamic>();
    _fallbacks = (_shift(snapshot['fallbacks'] ?? const {}) as Map).cast<String, dynamic>();
  }

  final DateTime Function() _now;
  late final DateTime _monday;
  late final int _weeks;
  late final Map<String, dynamic> _get;
  late final DemoJson _agenda;
  late final Map<String, DemoJson> _dayByDate;
  late final DemoJson _reminders;
  late final List<DemoJson> _chat;
  /// Solutions de repli enregistrées pour le plan d'essai, par imprévu.
  late final DemoJson _fallbacks;
  /// Vérifications de sortie enregistrées, par lieu ou plan d'essai.
  late final DemoJson _outingChecks;
  /// Idées du week-end enregistrées ; réglages et idées écartées pendant l'essai, en mémoire seulement.
  late final DemoJson? _ideas;
  DemoJson _ideaSettings = {'budgetCents': null, 'reserveCents': null, 'maxTripMinutes': null, 'costs': <String, dynamic>{}};
  final Map<String, DemoJson> _dismissed = {};
  int _seq = 0;
  /// Accords et retours donnés pendant l'essai : en mémoire seulement.
  late final List<DemoJson> _consents = [if (_get['/me/profile'] case {'needsConsent': {'granted': true, 'version': final v, 'acceptedAt': final at}}) {'type': 'NEEDS', 'version': v, 'granted': true, 'createdAt': at}];
  final List<DemoJson> _feedback = [];

  String _id() => 'essai-${++_seq}';
  String _stamp() => _now().toUtc().toIso8601String();

  DateTime _move(DateTime d) => DateTime(d.year, d.month, d.day + _weeks * 7, d.hour, d.minute, d.second, d.millisecond);

  Object? _shift(Object? v) {
    if (v is String) {
      if (_isoDateTime.hasMatch(v)) return _move(DateTime.parse(v).toLocal()).toUtc().toIso8601String();
      if (_isoOffset.hasMatch(v)) return '${_move(DateTime.parse(v.substring(0, 19))).toIso8601String().substring(0, 19)}${v.substring(19)}';
      if (_isoDate.hasMatch(v)) return _date(_move(DateTime.parse(v)));
      return v.replaceAllMapped(_frenchDate, (m) {
        final month = _months.indexOf(m[3]!.toLowerCase()) + 1;
        // L'année n'est pas écrite : la plus proche de la semaine enregistrée.
        final year = month < _monday.month - 6 ? _monday.year + 1 : _monday.year;
        final d = _move(DateTime(year, month, int.parse(m[2]!)));
        final day = _days[d.weekday - 1];
        final upper = m[1]![0] == m[1]![0].toUpperCase();
        return '${upper ? day[0].toUpperCase() + day.substring(1) : day} ${d.day == 1 ? '1er' : d.day} ${_months[d.month - 1]}';
      });
    }
    if (v is List) return [for (final e in v) _shift(e)];
    if (v is Map) {
      return <String, dynamic>{
        // « guide » : faits officiels recopiés dans une démarche, avec leurs dates de vérification.
        for (final e in v.entries) e.key as String: e.key == 'guide' ? e.value : _shift(e.value),
      };
    }
    return v;
  }

  static const DemoReply _noContent = (204, null);
  static DemoReply _error(int status, String code, String message) => (status, {'error': {'code': code, 'message': message}});
  static DemoReply _unavailable() => _error(409, 'demo_unavailable', 'Cette action n’est pas disponible en mode essai : il n’y a pas de serveur.');

  DemoReply handle(String method, String path, Map<String, String> query, DemoJson body) =>
      (method == 'GET' ? _read(path, query) : _write(method, path, body)) ?? _unavailable();

  DemoJson _m(String path) => (_get[path] as Map).cast<String, dynamic>();
  List<DemoJson> _items(String path) => (_m(path)['items'] as List).cast<DemoJson>();
  DemoJson? _find(Iterable<DemoJson> list, String id) => list.where((e) => e['id'] == id).firstOrNull;

  // ── Lectures ──
  DemoReply? _read(String path, Map<String, String> q) {
    switch (path) {
      case '/auth/config':
        return (200, {'inviteRequired': false, 'minAge': 15});
      case '/me/consents/history':
        return (200, {'items': _consents});
      case '/beta/feedback':
        return (200, {'items': _feedback});
      case '/ideas/settings':
        return (200, _ideaSettings);
      case '/outing-templates' || '/outing-reviews':
        return (200, {'items': <dynamic>[]});
      case '/outing-reviews/settings':
        return (200, {'askReview': true, 'marginConsent': false, 'marginMinutes': null, 'suggestion': null, 'explanation': 'Aucun calcul sans votre accord.'});
      case '/ideas/dismissed':
        return (200, {'items': _dismissed.values.toList()});
      case '/home':
        return (200, _home());
      case '/places':
        return (200, _places(q));
      case '/places/reports/mine':
        return (200, _noReports);
      case '/life/help':
        return (200, {'timeZone': 'Europe/Paris', 'items': <dynamic>[], 'coverage': {'gaps': <dynamic>[], 'overlaps': <dynamic>[]}});
      case '/together/help/received':
        return (200, {'items': <dynamic>[]});
      case '/life/next-steps':
        final n = _nextUp(_now()).next;
        return (200, {'items': [?n]});
      case '/life/agenda':
        return (200, _agendaRange(DateTime.parse(q['from']!), DateTime.parse(q['to']!)));
      case '/life/day':
        return (200, _day(q['date'] ?? _date(_now())));
      case '/life/reminders':
        final from = DateTime.parse(q['from']!), to = DateTime.parse(q['to']!);
        return (200, {
          ..._reminders,
          'reminders': [for (final r in _reminders['reminders'] as List) if (_within(DateTime.parse((r as Map)['at'] as String), from, to)) r],
        });
      case '/calendar':
        return (200, {'events': const [], 'routines': const [], 'occurrences': const [], 'conflicts': const [], 'timeZone': 'Europe/Paris'});
      case '/copilot/briefing':
        final date = q['date'] ?? _date(_now());
        final b = _m(path);
        return (200, {
          ...b,
          'date': date,
          'lines': [
            for (final l in _day(date)['lines'] as List) {'module': 'life', 'text': l},
            for (final l in b['lines'] as List) if ((l as Map)['module'] != 'life') l,
          ],
          'suggestions': [
            for (final s in b['suggestions'] as List)
              if ((s as Map)['module'] != 'life' && s['module'] != 'night') {...s, 'actions': [for (final a in s['actions'] as List) ?_draftOn(date, a as Map)]},
          ],
        });
      case '/me/export':
        return (200, {'mode': 'essai', 'donnees': 'fictives', 'profile': _get['/me/profile']});
    }
    if (path.startsWith('/together/')) {
      final reply = _togetherRead(path.substring('/together/'.length).split('/'));
      if (reply != null) return reply;
    }
    return _get.containsKey(path) ? (200, _get[path]) : _error(404, 'not_found', 'Contenu absent du mode essai.');
  }

  /// Le brouillon enregistré valait pour le jour de la capture : on le replace dans le premier moment libre du jour demandé.
  DemoJson? _draftOn(String date, Map action) {
    final draft = action['draft'] as Map?;
    if (draft == null) return {...action};
    final free = (_day(date)['freeWindows'] as List).cast<Map>().where((w) => DateTime.parse(w['endAt'] as String).isAfter(_now().add(const Duration(minutes: 45)))).firstOrNull;
    if (free == null) return null;
    final from = DateTime.parse(free['startAt'] as String);
    const quarter = 15 * 60000;
    final after = from.isAfter(_now()) ? from : _now();
    final start = DateTime.fromMillisecondsSinceEpoch((after.millisecondsSinceEpoch / quarter).ceil() * quarter);
    String two(int n) => '$n'.padLeft(2, '0');
    return {
      'label': 'Préparer 30 min à ${two(start.hour)}:${two(start.minute)}',
      'route': '/calendar?date=$date',
      'draft': {...draft, 'startAt': start.toUtc().toIso8601String(), 'endAt': start.add(const Duration(minutes: 30)).toUtc().toIso8601String()},
    };
  }

  static bool _within(DateTime t, DateTime from, DateTime to) => !t.isBefore(from) && t.isBefore(to);
  static bool _overlaps(Map i, DateTime from, DateTime to) => DateTime.parse(i['startAt'] as String).isBefore(to) && DateTime.parse(i['endAt'] as String).isAfter(from);

  DemoJson _agendaRange(DateTime from, DateTime to) {
    final items = [for (final i in _agenda['items'] as List) if (_overlaps(i as Map, from, to)) i];
    final ids = {for (final i in items) i['id']};
    return {
      ..._agenda,
      'items': items,
      'conflicts': [for (final c in _agenda['conflicts'] as List) if (ids.contains(((c as Map)['a'] as Map)['id']) || ids.contains((c['b'] as Map)['id'])) c],
      'issues': [for (final i in _agenda['issues'] as List) if (ids.contains((i as Map)['itemId'])) i],
    };
  }

  DemoJson _day(String date) =>
      _dayByDate[date] ??
      {
        'date': date, 'timeZone': 'Europe/Paris', 'lines': const ['Pas de données d’essai pour ce jour.'], 'items': const [], 'conflicts': const [], 'issues': const [], 'freeWindows': const [],
        'counts': {'items': 0, 'care': 0, 'helperVisits': 0, 'conflicts': 0, 'issues': 0},
      };

  DemoJson _home() {
    final now = _now();
    final start = DateTime(now.year, now.month, now.day);
    final today = _agendaRange(start, DateTime(now.year, now.month, now.day + 1))['items'] as List;
    final name = _m('/me/profile')['displayName'];
    final (:next, :toConfirm) = _nextUp(now);
    return {
      ..._m('/home'),
      'next': next,
      'toConfirm': toConfirm,
      'greeting': '${now.hour < 5 || now.hour >= 18 ? 'Bonsoir' : 'Bonjour'} $name',
      'date': _stamp(),
      'today': [for (final i in today) if ((i as Map)['kind'] != 'prep') {...i, 'routine': i['kind'] != 'event'}],
      'favoritesCount': _items('/favorites').length,
    };
  }

  DemoJson _places(Map<String, String> q) {
    // Aucun lieu réel en mode essai : les lieux fictifs ne sont servis que sous l'étiquette « Démo ».
    final text = (q['q'] ?? '').toLowerCase();
    final all = q['dataset'] == 'real'
        ? const <DemoJson>[]
        : [
            for (final p in _items('/places'))
              if ((text.isEmpty || '${p['name']} ${p['city']} ${p['address']}'.toLowerCase().contains(text)) &&
                  (q['category'] == null || p['category'] == q['category']) &&
                  (q['city'] == null || p['city'] == q['city']) &&
                  (q['matchMyNeeds'] != 'true' || !(p['needs'] as List).any((n) => (n as Map)['result'] == 'unmet')) &&
                  _inBounds(p, q))
                p,
          ];
    final offset = int.tryParse(q['offset'] ?? '') ?? 0;
    final limit = int.tryParse(q['limit'] ?? '') ?? 30;
    return {..._m('/places'), 'items': all.skip(offset).take(limit).toList(), 'total': all.length};
  }

  static bool _inBounds(DemoJson p, Map<String, String> q) {
    if (q['minLat'] == null) return true;
    final lat = (p['latitude'] as num), lng = (p['longitude'] as num);
    return lat >= num.parse(q['minLat']!) && lat <= num.parse(q['maxLat']!) && lng >= num.parse(q['minLng']!) && lng <= num.parse(q['maxLng']!);
  }

  // ── Actions, en mémoire ──
  DemoReply? _write(String method, String path, DemoJson body) {
    final s = path.split('/').skip(1).toList();
    switch (s) {
      case ['auth', 'logout']:
        return _noContent;
      case ['me', 'profile'] when method == 'PATCH':
        return (200, _patchProfile(body));
      case ['me', 'consents', 'needs'] || ['me', 'profile', 'sensitive'] when method == 'DELETE':
        return (200, _withdrawConsent());
      case ['beta', 'feedback'] when method == 'POST':
        _feedback.insert(0, {'screen': null, 'appVersion': null, 'androidVersion': null, ...body, 'id': _id(), 'status': 'RECEIVED', 'statusAt': null, 'createdAt': _stamp()});
        return (201, _feedback.first);
      case ['beta', 'feedback', final id] when method == 'DELETE':
        _feedback.removeWhere((f) => f['id'] == id);
        return _noContent;
      case ['favorites', final id]:
        return _favorite(id, method == 'PUT');
      case ['calendar'] when method == 'POST':
        _addEvent(_id(), body);
        return (201, {'ok': true});
      case ['calendar', final id] when method == 'DELETE' || method == 'PATCH':
        return _changeEvent(id, method == 'PATCH' ? body : null);
      case ['planner', 'plans'] when method == 'POST':
        return (201, _items('/planner/plans').first);
      case ['life', 'help', ...] || ['together', 'help', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, personne ne peut répondre : les demandes d’aide ne sont pas enregistrées.');
      case ['outing-sessions', 'current']:
        return (200, {'session': null});
      case ['outing-reviews', ...] || ['outing-templates', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, bilans et modèles ne sont pas gardés : ils partent de vos vraies sorties.');
      case ['outing-sessions', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, le suivi d’une sortie en direct n’est pas disponible : il recalcule la suite avec le serveur.');
      case ['ideas', 'search']:
        // « Maintenant » dépend de l'heure et du planning : sans serveur, rien n'est inventé.
        if (body['window'] != 'weekend' || _ideas == null) return _error(422, 'demo_unavailable', 'En mode essai, seules les idées de « Ce week-end » sont enregistrées. Avec un serveur, elles sont calculées selon l’heure et votre planning.');
        return (200, {
          ..._ideas,
          'ideas': [for (final i in _ideas['ideas'] as List) if (body['includeDismissed'] == true || !_dismissed.containsKey((i as Map)['key'])) i],
          'note': 'Mode essai : exemple enregistré, avec des lieux fictifs. Vos changements ne sont pas recalculés ici.',
        });
      case ['trips'] when method == 'GET':
        return (200, {'items': const []});
      case ['phrases'] when method == 'GET':
        return (200, {'version': 0, 'board': null});
      case ['phrases']:
        return _error(403, 'needs_consent_required', 'En mode essai, vos phrases restent sur ce téléphone.');
      case ['admin', 'pieces'] when method == 'GET':
        return (200, {'items': const []});
      case ['admin', 'pieces', ...] || ['admin', 'cases', _, 'items' || 'pieces' || 'deposits', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, les pièces et les dépôts ne sont pas gardés : ils sont liés à votre compte.');
      case ['equipment', 'breakdown']:
        return _error(422, 'demo_unavailable', 'En mode essai, la fiche de panne n’est pas disponible : elle vient de vos équipements et de vos contacts.');
      case ['equipment', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, les équipements ne sont pas gardés : ils sont comparés à vos plans sur le serveur.');
      case ['accesses', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, les portes d’un lieu ne sont pas disponibles : elles sont comparées à vos besoins sur le serveur.');
      case ['requests'] when method == 'GET':
        return (200, {'items': const []});
      case ['requests', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, une demande ne peut pas être suivie : les réponses sont relues sur le serveur.');
      case ['homes'] when method == 'GET':
        return (200, {'search': const {'version': 0, 'budget': {'maxCents': null, 'must': false}, 'budgetText': null, 'moveIn': null, 'marginMm': 0, 'marginText': '0 cm', 'destinations': [], 'criteria': []}, 'items': const [], 'hidden': 0});
      case ['homes', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, les logements ne sont pas gardés : ils sont comparés à vos critères sur le serveur.');
      case ['lodgings'] when method == 'GET':
        return (200, {'items': const []});
      case ['lodgings', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, une fiche de chambre ne peut pas être créée : elle est comparée à vos repères sur le serveur.');
      case ['trips', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, un voyage ne peut pas être créé : ses horaires et ses billets sont vérifiés et gardés sur le serveur.');
      case ['ideas', 'spontaneous']:
        return _error(422, 'demo_unavailable', 'En mode essai, ce calcul n’est pas disponible : il dépend de l’heure, de votre planning et des trajets, et se fait sur le serveur.');
      case ['ideas', 'settings'] when method == 'PUT':
        return (200, _ideaSettings = body);
      case ['ideas', 'dismissed'] when method == 'PUT':
        _dismissed[body['key'] as String] = {'note': null, ...body, 'reasonLabel': dismissReasons[body['reason']], 'at': _stamp()};
        return _noContent;
      case ['ideas', 'dismissed', final key] when method == 'DELETE':
        _dismissed.remove(key);
        return _noContent;
      case ['planner', 'outing-intents']:
        return (200, _demoIntent(body));
      case ['planner', 'outing-checks']:
        final check = _outingChecks[body['planId'] ?? body['placeId']] as Map?;
        // Enregistrées d'avance : un changement ne peut pas être recalculé sans serveur, et l'écran le dit.
        return check == null
            ? _error(422, 'demo_unavailable', 'En mode essai, cette vérification n’existe que pour les lieux d’essai et le premier plan. Avec un serveur, elle est calculée pour chaque sortie.')
            : (200, {...check.cast<String, dynamic>(), 'note': 'Mode essai : exemple enregistré, avec des lieux fictifs. Vos changements ne sont pas recalculés ici.'});
      case ['planner', 'plans', final id, 'answers', ...final rest] when _get.containsKey('/planner/plans/$id/questions'):
        return _planAnswer(id, method, rest.firstOrNull, body);
      case ['planner', 'plans', final id, 'edit', ...] when _get.containsKey('/planner/plans/$id'):
        return _error(422, 'demo_unavailable', 'En mode essai, un plan ne se recalcule pas : il faut le serveur pour vérifier les horaires, le lieu et votre planning.');
      case ['planner', 'plans', final id, 'fallbacks'] when _get.containsKey('/planner/plans/$id'):
        final f = _fallback(id, body);
        return (200, f?['answer'] ?? {
          'issues': body['issues'], 'solutions': const [], 'excluded': const [], 'placeGone': false,
          'note': 'En mode essai, seules les solutions du premier plan proposé, pour un seul imprévu à la fois, sont enregistrées. Avec un serveur, elles sont calculées pour chaque plan.',
        });
      case ['planner', 'plans', final id, 'fallbacks', 'apply']:
        final p = (_fallback(id, body)?['plans'] as Map?)?[body['solutionId']] as Map?;
        if (p == null) return null;
        final draft = {...p.cast<String, dynamic>(), 'status': 'DRAFT'};
        _get['/planner/plans/${draft['id']}'] = draft;
        return (201, _plan(draft['id'] as String, (_) {})!.$2);
      case ['planner', 'plans', final id, final action]:
        return _plan(id, (p) => p['status'] = action == 'confirm' ? 'CONFIRMED' : 'CANCELLED', when: action == 'confirm' || action == 'cancel');
      case ['planner', 'plans', final id, 'checklist', final item]:
        return _plan(id, (p) => _find((p['checklist'] as List).cast(), item)?['done'] = body['done']);
      case ['assistant', 'messages']:
        return (201, _answer(body['message'] as String));
      case ['admin', 'cases', final id, 'checklist']:
        return _checkAdmin(id, body);
      case ['admin', 'deadlines', final id] when method == 'PATCH':
        return _adminDeadline(id, body['done'] == true);
      case ['copilot', 'settings']:
        final cur = _m('/copilot/settings');
        cur['permissions'] = {...(cur['permissions'] as Map), ...?(body['permissions'] as Map?)};
        if (body['memoryOn'] != null) cur['memoryOn'] = body['memoryOn'];
        return (200, cur);
      case ['together', ...final rest]:
        return _together(method, rest, body);
    }
    return null;
  }

  /// Retrait de l'accord : comme sur le serveur, les informations couvertes sont effacées.
  /// Notes privées de l'essai : gardées en mémoire ; les constats du plan ne sont pas recalculés sans serveur.
  (int, Object?) _planAnswer(String planId, String method, String? id, DemoJson body) {
    final q = _m('/planner/plans/$planId/questions');
    final answers = q['answers'] = [...q['answers'] as List];
    final old = answers.where((a) => (a as Map)['id'] == id).firstOrNull as Map?;
    if (id != null && old == null) return _error(404, 'not_found', 'Note introuvable');
    answers.remove(old);
    final topic = (old?['topic'] ?? body['topic']) as String;
    final info = (q['topics'] as List).firstWhere((t) => (t as Map)['topic'] == topic) as Map;
    if (method != 'DELETE') {
      final asked = body['state'] == 'ASKED';
      final v = switch (body['value']) { 'yes' => 'oui', 'no' => 'non', 'partial' => 'en partie', final x => '$x cm' };
      answers.insert(0, {
        'access': null, 'conditions': null, 'note': null, 'answeredOn': null, 'remindAt': null, 'value': null, 'opposed': false, ...body,
        'id': id ?? _id(), 'topic': topic, 'label': info['label'], 'text': asked ? 'Réponse attendue' : 'Votre note : $v', 'status': asked ? 'asked' : 'valid',
        'scope': info['oneDay'] == true ? 'OUTING' : body['scope'] ?? 'OUTING', 'outingDay': q['outingDay'],
        'validUntil': body['validUntil'] == null ? null : '${body['validUntil']}T22:00:00.000Z',
      });
    }
    q['bookings'] = [
      for (final b in q['bookings'] as List)
        () {
          final a = answers.where((x) => (x as Map)['topic'] == (b as Map)['topic']).firstOrNull as Map?;
          return {...(b as Map).cast<String, dynamic>(), 'answerId': a?['id'], 'state': a == null ? 'todo' : a['status'] == 'asked' ? 'asked' : a['value'] == 'yes' ? 'yes' : 'no'};
        }(),
    ];
    q['note'] = 'Mode essai : vos notes restent sur ce téléphone le temps de l’essai, et le plan n’est pas recalculé.';
    return (method == 'POST' ? 201 : 200, q);
  }

  DemoJson _withdrawConsent() {
    final p = _m('/me/profile');
    p['mobilityModes'] = <dynamic>[];
    p['transportPrefs'] = <dynamic>[];
    p['sensitive'] = <String, dynamic>{
      ...(p['sensitive'] as Map), 'accessNeeds': <dynamic>[], 'essentialNeeds': null, 'minDoorWidthCm': null, 'maxStepCm': null, 'needsCompanion': false, 'companionNotes': null, 'routines': <dynamic>[],
      'maxWalkMinutes': 10, 'prepTimeMinutes': null, 'homeStopId': null, 'returnBy': null,
    };
    _consents.insert(0, {'type': 'NEEDS', 'version': (p['needsConsent'] as Map?)?['version'] ?? _m('/me/consents/needs')['version'], 'granted': false, 'createdAt': _stamp()});
    p['needsConsent'] = <String, dynamic>{'granted': false, 'version': null, 'acceptedAt': null, 'withdrawnAt': _stamp()};
    _get['/pass'] = <String, dynamic>{'content': <String, dynamic>{}, 'updatedAt': null, 'warnings': <dynamic>[]};
    for (final path in ['/pass/shares', '/life/helpers', '/life/shares', '/admin/cases']) {
      _m(path)['items'] = <dynamic>[];
    }
    for (final e in _get.entries.where((e) => e.key.endsWith('/questions'))) {
      (e.value as Map)['answers'] = <dynamic>[];
    }
    _m('/life/routines')['items'] = [for (final r in _items('/life/routines')) if (!_revealsCare(r)) r];
    _eraseCare();
    return p;
  }

  static bool _revealsCare(Map i) => i['category'] == 'CARE' || i['category'] == 'HUMAN_AID' || i['prescribed'] == true || i['helperId'] != null;

  /// Soins et aides retirés du planning, des résumés et des rappels d'essai, avec ce qui en dépend.
  void _eraseCare() {
    final erased = {for (final i in _agenda['items'] as List) if (_revealsCare(i as Map)) i['id']};
    // Les résumés journaliers conservent l’id de préparation mais pas son parentId.
    // Résoudre les liens avant de supprimer les lignes de l’agenda.
    for (final item in (_agenda['items'] as List).cast<Map>()) {
      if (item['parentId'] != null && erased.contains(item['parentId']) && item['id'] != null) {
        erased.add(item['id']);
      }
    }
    bool keep(Object? i) => !erased.contains((i as Map)['id']) && !erased.contains(i['parentId']);
    final items = [for (final i in _agenda['items'] as List) if (keep(i)) i];
    _agenda['items'] = items;
    _agenda['conflicts'] = [for (final c in _agenda['conflicts'] as List) if (keep((c as Map)['a']) && keep(c['b'])) c];
    _agenda['issues'] = [for (final i in _agenda['issues'] as List) if (!erased.contains((i as Map)['itemId'])) i];
    _reminders['reminders'] = [for (final r in _reminders['reminders'] as List) if (!erased.contains((r as Map)['itemId']) && r['kind'] != 'admin') r];
    for (final d in _dayByDate.values) {
      final left = [for (final i in d['items'] as List) if (keep(i)) i];
      final main = left.where((i) => (i as Map)['kind'] != 'prep').length;
      d
        ..['items'] = left
        ..['lines'] = ['$main ${main < 2 ? 'élément' : 'éléments'} dans votre planning.']
        ..['conflicts'] = <dynamic>[]
        ..['issues'] = <dynamic>[]
        ..['counts'] = {'items': main, 'care': 0, 'helperVisits': 0, 'conflicts': 0, 'issues': 0};
    }
    final briefing = _m('/copilot/briefing');
    for (final k in ['lines', 'suggestions']) {
      briefing[k] = [for (final l in briefing[k] as List) if ((l as Map)['module'] != 'admin') l];
    }
  }

  DemoJson _patchProfile(DemoJson patch) {
    if (patch['needsConsent'] != null) _consents.insert(0, {'type': 'NEEDS', 'version': patch['needsConsent'], 'granted': true, 'createdAt': _stamp()});
    if (patch['aiExternalConsent'] case final bool on when on != (_m('/me/profile')['aiExternalConsent'] ?? false)) {
      _consents.insert(0, {'type': 'AI_EXTERNAL', 'version': _m('/me/consents/needs')['version'], 'granted': on, 'createdAt': _stamp()});
    }
    final p = _m('/me/profile');
    final body = {
      ...patch,
      if (patch['needsConsent'] != null) 'needsConsent': <String, dynamic>{'granted': true, 'version': patch['needsConsent'], 'acceptedAt': _stamp(), 'withdrawnAt': null},
    };
    for (final e in body.entries) {
      p[e.key] = e.value is Map && p[e.key] is Map ? <String, dynamic>{...(p[e.key] as Map), ...(e.value as Map)} : e.value;
    }
    _get['/me/profile'] = p;
    return p;
  }

  DemoReply? _favorite(String id, bool on) {
    final place = _find(_items('/places'), id);
    if (place == null) return null;
    final favorites = _items('/favorites')..removeWhere((p) => p['id'] == id);
    _m('/favorites')['items'] = [if (on) place, ...favorites];
    (_get['/places/$id'] as Map)['isFavorite'] = on;
    return _noContent;
  }

  void _addEvent(String id, DemoJson body) {
    final start = DateTime.parse(body['startAt'] as String);
    final item = <String, dynamic>{
      'id': id, 'kind': 'event', 'title': body['title'], 'category': body['category'], 'startAt': body['startAt'], 'endAt': body['endAt'],
      'isFixed': body['isFixed'] ?? false, 'prescribed': body['prescribed'] ?? false, 'helperId': body['helperId'],
      'helperName': _find(_items('/life/helpers'), '${body['helperId']}')?['name'], 'prepMinutes': body['prepMinutes'] ?? 0,
      'reminderMinutes': body['reminderMinutes'] ?? const [60], 'location': body['location'], 'notes': body['notes'], 'planId': null,
    };
    final items = [...(_agenda['items'] as List), item]..sort((a, b) => ((a as Map)['startAt'] as String).compareTo((b as Map)['startAt'] as String));
    _agenda['items'] = items;
    for (final m in (item['reminderMinutes'] as List).cast<int>()) {
      (_reminders['reminders'] as List).add({
        'id': '$id:$m', 'itemId': id, 'at': start.subtract(Duration(minutes: m)).toUtc().toIso8601String(), 'startAt': body['startAt'], 'title': 'Bientôt : ${body['title']}',
        'publicText': 'Rappel UNLIMITED', 'minutesBefore': m, 'kind': 'start', 'quiet': false, 'important': false,
      });
    }
  }

  DemoReply? _changeEvent(String id, DemoJson? patch) {
    final items = (_agenda['items'] as List).cast<DemoJson>();
    final cur = _find(items, id);
    if (cur == null) return null;
    _agenda['items'] = [for (final i in items) if (i['id'] != id && i['parentId'] != id) i];
    _agenda['conflicts'] = [for (final c in (_agenda['conflicts'] as List).cast<DemoJson>()) if ((c['a'] as Map)['id'] != id && (c['b'] as Map)['id'] != id) c];
    _reminders['reminders'] = [for (final r in (_reminders['reminders'] as List).cast<DemoJson>()) if (r['itemId'] != id) r];
    if (patch != null) _addEvent(id, {...cur, ...patch});
    return patch == null ? _noContent : (200, {'ok': true});
  }

  DemoReply? _plan(String id, void Function(DemoJson) change, {bool when = true}) {
    if (!when || !_get.containsKey('/planner/plans/$id')) return null;
    final p = _m('/planner/plans/$id');
    change(p);
    // Une solution de repli validée remplace le plan d'origine, comme avec l'API.
    final replaced = p['status'] == 'CONFIRMED' ? p['replacesId'] : null;
    if (replaced != null) (_get['/planner/plans/$replaced'] as Map?)?['status'] = 'CANCELLED';
    final plans = [
      p,
      for (final x in _items('/planner/plans'))
        if (x['id'] != id && x['id'] != replaced && (x['replacesId'] == null || x['replacesId'] != p['replacesId'])) x,
    ];
    (_get['/planner/plans'] as Map)['items'] = plans;
    (_get['/home'] as Map)['upcomingPlans'] = [
      for (final x in plans)
        if (x['status'] != 'CANCELLED') {'id': x['id'], 'title': x['title'], 'date': x['date'], 'status': x['status']},
    ];
    return (200, p);
  }

  /// « Préparer une sortie » en mode essai : un exemple fictif et réglable. La phrase n'est pas analysée, et l'écran le dit.
  DemoJson _demoIntent(DemoJson body) {
    const kinds = {'concert': ('concert', 'CONCERT_VENUE', '20:00'), 'restaurant': ('restaurant', 'RESTAURANT', '19:30'), 'museum': ('musée', 'MUSEUM', '14:00')};
    final kind = kinds[body['kind']] ?? kinds['concert']!;
    final now = _now();
    final saturday = DateTime(now.year, now.month, now.day + ((DateTime.saturday - now.weekday) % 7 == 0 ? 7 : (DateTime.saturday - now.weekday) % 7));
    final date = body['date'] as String? ?? saturday.toIso8601String().substring(0, 10);
    final start = body['startTime'] as String? ?? kind.$3;
    final day = DateTime.parse(date);
    return {
      'understood': {
        'activity': kind.$1, 'date': date, 'dateLabel': dayLabel(day), 'startTime': start, 'companions': null, 'city': null,
        'returnBy': body['returnBy'], 'budgetCents': body['budgetCents'],
        'assumed': [if (body['date'] == null) 'date', if (body['startTime'] == null) 'startTime'],
      },
      'kinds': [for (final e in kinds.entries) {'id': e.key, 'label': e.value.$1}],
      'choices': [
        for (final place in _items('/places').where((x) => x['category'] == kind.$2 && _outingChecks.containsKey(x['id'])).take(3))
          {
            'key': 'place:${place['id']}', 'placeId': place['id'], 'cultureEventId': null, 'title': place['name'], 'venue': place['name'], 'address': place['address'],
            'isDemo': true, 'startTime': start, 'schedule': 'asked', 'warning': null, 'weakest': 'Exemple fictif : rien n’a été vérifié.', 'facts': const [], 'price': 'Prix inconnu', 'overBudget': false,
          },
      ],
      'later': const [],
      'message': 'Mode essai : votre phrase n’est pas analysée. Voici un exemple fictif, à régler ligne par ligne.',
      'needsDeclared': true,
      'note': 'Mode essai : lieux fictifs. Rien n’est réservé ni enregistré.',
    };
  }

  DemoJson? _fallback(String id, DemoJson body) {
    final issues = body['issues'] as List;
    // Enregistrées pour le plan d'origine seulement.
    if (issues.length != 1 || _get['/planner/plans/$id']['replacesId'] != null) return null;
    return (_fallbacks[issues.single] as Map?)?.cast<String, dynamic>();
  }

  /// « Ensuite » et « À confirmer », recalculés : l'heure tourne et les plans changent pendant l'essai.
  ({DemoJson? next, List<DemoJson> toConfirm}) _nextUp(DateTime now) {
    final plans = [
      for (final p in _items('/planner/plans'))
        if (p['status'] != 'CANCELLED' && DateTime.parse(p['date'] as String).isAfter(now) && DateTime.parse(p['date'] as String).difference(now).inDays < 14) p,
    ];
    final coming = <DemoJson>[
      for (final i in (_agendaRange(now, now.add(const Duration(days: 7)))['items'] as List).cast<DemoJson>())
        if (i['kind'] != 'prep' && DateTime.parse(i['startAt'] as String).isAfter(now))
          {
            'title': i['title'], 'category': i['category'], 'startAt': i['startAt'], 'endAt': i['endAt'], 'ongoing': false,
            'prepAt': null, 'departAt': null, 'location': i['location'], 'planId': null, 'route': '/calendar',
          },
      for (final p in plans)
        if (p['status'] == 'CONFIRMED' && (p['content'] as Map)['window'] != null)
          {
            'title': p['title'], 'category': 'OUTING', 'ongoing': false, 'planId': p['id'], 'route': '/plans/${p['id']}',
            'startAt': ((p['content'] as Map)['window'] as Map)['start'], 'endAt': ((p['content'] as Map)['window'] as Map)['end'],
            'prepAt': ((p['content'] as Map)['window'] as Map)['prepStart'], 'departAt': ((p['content'] as Map)['window'] as Map)['departure'],
            'location': ((p['content'] as Map)['place'] as Map?)?['name'],
          },
    ]..sort((a, b) => (a['startAt'] as String).compareTo(b['startAt'] as String));
    return (
      next: coming.firstOrNull,
      toConfirm: [
        for (final p in plans)
          if (p['status'] == 'DRAFT')
            {'kind': 'plan_draft', 'text': 'Brouillon à relire et à valider', 'detail': p['title'], 'route': '/plans/${p['id']}', 'planId': p['id']}
          else if (((p['content'] as Map)['feasibilityReasons'] as List).isNotEmpty)
            {
              'kind': 'plan_open', 'text': '${((p['content'] as Map)['place'] as Map)['name']} : points à confirmer', 'route': '/plans/${p['id']}', 'planId': p['id'],
              'detail': (p['content'] as Map)['headline'] ?? ((p['content'] as Map)['feasibilityReasons'] as List).first,
            },
        for (final t in (_m('/home')['toConfirm'] as List? ?? const []).cast<DemoJson>())
          if (t['planId'] == null) t,
      ],
    );
  }

  DemoJson _answer(String message) {
    final m = message.toLowerCase();
    final known = _chat.where((c) => (c['keys'] as List).any((k) => m.contains(k as String))).firstOrNull;
    if (known != null) return known['response'] as DemoJson;
    return {
      'conversationId': _id(),
      'reply': {
        'id': _id(), 'role': 'assistant', 'createdAt': _stamp(), 'payload': null,
        'content': 'En mode essai, je ne connais que ces demandes : ${_chat.map((c) => '« ${c['message']} »').join(', ')}. Le vrai Copilot répond une fois l’app reliée à un serveur.',
      },
      'engine': 'local', 'tool': null, 'privacy': null,
    };
  }

  DemoReply? _checkAdmin(String id, DemoJson body) {
    if (!_get.containsKey('/admin/cases/$id')) return null;
    final c = _m('/admin/cases/$id');
    final list = (c['checklist'] as List).cast<DemoJson>();
    for (final i in list) {
      if (i['key'] == body['key']) i['done'] = body['done'];
    }
    c['checklistProgress'] = {
      'done': list.where((i) => i['done'] == true).length,
      'required': list.where((i) => i['required'] == true).length,
      'requiredDone': list.where((i) => i['required'] == true && i['done'] == true).length,
    };
    return (200, c);
  }

  DemoReply? _adminDeadline(String id, bool done) {
    for (final e in _get.entries.where((e) => e.key.startsWith('/admin/cases/'))) {
      final d = _find(((e.value as Map)['deadlines'] as List).cast(), id);
      if (d == null) continue;
      d['doneAt'] = done ? _stamp() : null;
      return (200, d);
    }
    return null;
  }

  // ── Lectures Together de la vague 8, calculées depuis les mêmes données que les autres écrans ──
  static const _noReports = {'items': <dynamic>[]};

  DemoReply? _togetherRead(List<String> s) {
    final home = _m('/together'), me = (home['me'] as Map).cast<String, dynamic>();
    final contacts = (home['connections'] as List).cast<DemoJson>(), groups = _items('/together/groups');
    switch (s) {
      case ['reports']:
        return (200, _noReports);
      // Créneaux et codes demandent d'autres personnes : rien d'inventé en mode essai.
      case ['groups', final id, 'meets' || 'consults' || 'links'] when _get.containsKey('/together/groups/$id'):
        return (200, const {'items': <dynamic>[]});
      case ['activity']:
        // Lire une conversation ou accepter une invitation retire l'élément, comme sur le serveur.
        final unread = {for (final x in [...contacts, ...groups]) x['id']: (x['unread'] as num?)?.toInt() ?? 0};
        final pending = {for (final c in contacts) if (c['state'] == 'INCOMING') c['id']};
        return (200, {
          ..._m('/together/activity'), 'prefs': _m('/together/notifications'),
          'items': [
            for (final i in (_m('/together/activity')['items'] as List).cast<DemoJson>())
              if (switch (i['kind']) { 'MESSAGE' => unread[i['connectionId']] != 0, 'GROUP_MESSAGE' => unread[i['groupId']] != 0, 'CONTACT_INVITE' => pending.contains(i['connectionId']), _ => true }) i,
          ],
          'unreadMessages': unread.values.fold(0, (a, b) => a + b),
        });
      case ['invitations']:
        List<DemoJson> links(String state) => [for (final c in contacts) if (c['state'] == state) {'id': c['id'], 'profile': c['profile'], 'createdAt': _stamp()}];
        return (200, {
          'received': {'contacts': links('INCOMING'), 'groups': [for (final g in groups) if (g['state'] == 'INVITED') {'id': g['id'], 'name': g['name'], 'owner': g['owner'], 'createdAt': _stamp()}]},
          'sent': {'contacts': links('OUTGOING'), 'groups': const <dynamic>[]},
        });
      case ['visibility']:
        return (200, {
          'preview': {'id': me['id'], 'alias': me['alias'], 'interests': me['interests']},
          'directory': {'chosen': me['discoverable'] == true, 'listed': me['discoverable'] == true},
          'contacts': [for (final c in contacts) if (c['state'] == 'FRIEND') (c['profile'] as Map)['alias']],
          'pending': contacts.where((c) => c['state'] != 'FRIEND').length,
          'groups': [
            for (final g in groups) if (g['state'] == 'ACTIVE') {
              'id': g['id'], 'name': g['name'], 'memberCount': g['memberCount'], 'showRsvp': g['showRsvp'] == true,
              'shared': [for (final m in _m('/together/groups/${g['id']}')['members'] as List) if ((m as Map)['mine'] == true) ...m['shared'] as List],
            },
          ],
          'placeReviews': {'name': _m('/me/profile')['displayName'], 'count': 0},
        });
      case ['groups', final id, 'summary'] when _get.containsKey('/together/groups/$id'):
        final g = _m('/together/groups/$id');
        final outings = [
          for (final o in (g['outings'] as List).cast<DemoJson>()) if (DateTime.parse(o['startAt'] as String).isAfter(_now())) {
            ...o, 'attendees': const <dynamic>[], 'others': 0,
            if (_get['/together/groups/$id/outings/${o['id']}'] case final Map d) ...{'tasks': d['tasks'], 'rides': d['rides']} else ...{'tasks': const <dynamic>[], 'rides': const <dynamic>[]},
          },
        ];
        final open = [for (final p in _items('/together/groups/$id/polls')) if (p['closed'] != true) p];
        return (200, {
          'groupName': g['name'], 'showRsvp': g['showRsvp'] == true,
          'waiting': [
            for (final o in outings) if (o['myDecision'] == null) {'kind': 'OUTING', 'id': o['id'], 'title': o['title'], 'startAt': o['startAt']},
            for (final p in open) if (!(p['options'] as List).any((x) => (x as Map)['mine'] == true)) {'kind': 'POLL', 'id': p['id'], 'title': p['title'], 'startAt': null},
          ],
          'confirmed': [for (final o in outings) if ((o['going'] as int) >= 2) o], 'upcoming': [for (final o in outings) if ((o['going'] as int) < 2) o],
          'cancelled': const <dynamic>[], 'closedPolls': const <dynamic>[],
        });
      case ['groups', final id, 'suggestions'] when _get.containsKey('/together/groups/$id'):
        final city = _m('/me/profile')['city'], mine = me['interests'] as List;
        const match = {'concerts': ('CONCERT_VENUE', 'les concerts'), 'cinema': ('CINEMA', 'le cinéma')};
        return (200, {
          'canPropose': _m('/together/groups/$id')['membersCanPropose'] == true, 'city': city, 'cityFrom': 'PROFILE', 'missing': null,
          'items': [
            for (final e in match.entries) if (mine.contains(e.key))
              for (final p in _items('/places')) if (p['category'] == e.value.$1 && p['city'] == city) {
                'id': p['id'], 'kind': 'PLACE', 'interest': e.key, 'why': 'Vous avez indiqué aimer ${e.value.$2}.', 'title': p['name'], 'location': p['name'], 'startAt': null, 'allDay': false, 'isDemo': true,
                'place': {'id': p['id'], 'name': p['name'], 'city': p['city'], 'isDemo': true, 'accessLevel': p['accessLevel']},
              },
          ],
        });
    }
    return null;
  }

  DemoReply? _together(String method, List<String> s, DemoJson body) {
    final me = _m('/together')['me'] as Map;
    DemoJson message() => {'id': _id(), 'mine': true, 'author': me['alias'], 'content': body['content'], 'createdAt': _stamp(), 'canDelete': true};
    switch (s) {
      case ['connections', final id, 'accept']:
        final c = _find((_m('/together')['connections'] as List).cast(), id);
        if (c == null) return null;
        c['state'] = 'FRIEND';
        _get.putIfAbsent('/together/connections/$id/thread', () => <String, dynamic>{'peer': c['profile'], 'messages': <dynamic>[], 'nextCursor': null, 'outings': <dynamic>[]});
        return _noContent;
      case ['connections' || 'groups', final id, 'messages'] when method == 'POST':
        final path = s[0] == 'groups' ? '/together/groups/$id/messages' : '/together/connections/$id/thread';
        if (!_get.containsKey(path)) return null;
        final m = message();
        _m(path)['messages'] = [m, ...(_m(path)['messages'] as List)];
        return (200, {'id': m['id']});
      case ['connections' || 'groups', final id, 'messages', final mid] when method == 'DELETE':
        final path = s[0] == 'groups' ? '/together/groups/$id/messages' : '/together/connections/$id/thread';
        _m(path)['messages'] = [for (final m in _m(path)['messages'] as List) if ((m as Map)['id'] != mid) m];
        return _noContent;
      case ['connections', final id, 'read']:
        _find((_m('/together')['connections'] as List).cast(), id)?['unread'] = 0;
        return _noContent;
      case ['groups', final id, 'read']:
        _find(_items('/together/groups'), id)?['unread'] = 0;
        _m('/together/groups/$id')['unread'] = 0;
        return _noContent;
      case ['groups', final id, 'polls', final pid, 'vote']:
        final poll = _find(_items('/together/groups/$id/polls'), pid);
        if (poll == null) return null;
        final chosen = (body['optionIds'] as List).toSet();
        for (final o in (poll['options'] as List).cast<DemoJson>()) {
          final mine = chosen.contains(o['id']);
          o['votes'] = (o['votes'] as int) + (mine ? 1 : 0) - (o['mine'] == true ? 1 : 0);
          o['mine'] = mine;
        }
        poll['voters'] = chosen.isEmpty ? 0 : 1;
        return _noContent;
      case ['groups', final id, 'outings', final oid, 'rsvp']:
        final path = '/together/groups/$id/outings/$oid';
        if (!_get.containsKey(path)) return null;
        for (final o in [_m(path), _find((_m('/together/groups/$id')['outings'] as List).cast(), oid)!]) {
          o['myDecision'] = body['decision'] == 'CLEAR' ? null : body['decision'];
          o['going'] = body['decision'] == 'GOING' ? 1 : 0;
          o['notGoing'] = body['decision'] == 'NOT_GOING' ? 1 : 0;
        }
        return _noContent;
      case ['groups', _, 'outings', _, 'costs', ...]:
        return _error(422, 'demo_unavailable', 'En mode essai, les frais d’une sortie ne sont pas disponibles : les parts sont calculées sur le serveur.');
      case ['groups', final id, 'outings', final oid, 'tasks', final tid] when method == 'PUT':
        final t = _find((_m('/together/groups/$id/outings/$oid')['tasks'] as List).cast(), tid);
        if (t == null) return null;
        switch (body['action']) {
          case 'claim':
            t.addAll({'assignee': me['alias'], 'mine': true});
          case 'release':
            t.addAll({'assignee': null, 'mine': false, 'done': false});
          case 'done':
            t.addAll({'assignee': me['alias'], 'mine': true, 'done': true});
          case 'undone':
            t['done'] = false;
        }
        return _noContent;
      case ['groups', final id, 'preferences'] when _get.containsKey('/together/groups/$id'):
        for (final g in [_m('/together/groups/$id'), ?_find(_items('/together/groups'), id)]) {
          g.addAll(body);
        }
        return _noContent;
      case ['notifications']:
        return (200, _get['/together/notifications'] = {..._m('/together/notifications'), ...body});
    }
    return null;
  }
}
