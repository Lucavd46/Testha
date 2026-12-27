import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/trips.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show AnswerRow, DurationField, MinutesSheet, clockText, minutesText;
import '../profile/needs_consent.dart';
import 'trip_change.dart';
import 'trip_screen.dart' show itemKinds;

const _modes = {'TRAIN': 'Train', 'COACH': 'Car', 'PLANE': 'Avion', 'CAR': 'Voiture', 'TAXI': 'Taxi', 'OTHER': 'Autre'};

/// Ajout ou modification d'une étape. L'effet sur le reste du voyage est montré avant l'enregistrement.
class TripItemScreen extends ConsumerWidget {
  final String tripId;
  final String? itemId, kind, date, direction;
  const TripItemScreen({super.key, required this.tripId, this.itemId, this.kind, this.date, this.direction});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(tripProvider(tripId));
    final t = v.value;
    final item = t?.item(itemId);
    final k = item?.kind ?? kind ?? 'activity';
    if (t != null && (itemId == null || item != null)) return _Form(trip: t, item: item, kind: itemKinds.containsKey(k) ? k : 'activity', date: date, direction: direction);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Étape')),
      body: AsyncView<Trip>(value: v, onRetry: () => ref.invalidate(tripProvider(tripId)), builder: (_) => const EmptyState(icon: Icons.search_off_rounded, title: 'Cette étape n’existe plus')),
    );
  }
}

class _Form extends ConsumerStatefulWidget {
  final Trip trip;
  final TripItem? item;
  final String kind;
  final String? date, direction;
  const _Form({required this.trip, this.item, required this.kind, this.date, this.direction});
  @override
  ConsumerState<_Form> createState() => _FormState();
}

class _FormState extends ConsumerState<_Form> {
  late final Json _v = widget.item?.body ?? _fresh();
  late final _title = TextEditingController(text: widget.item?.title);
  late final _from = TextEditingController(text: _v['from'] as String?);
  late final _to = TextEditingController(text: _v['to'] as String?);
  late final _who = TextEditingController(text: widget.item?.who);
  late final _address = TextEditingController(text: widget.item?.address);
  late final _contact = TextEditingController(text: widget.item?.contact?.name);
  late final _phone = TextEditingController(text: widget.item?.contact?.phone);
  late final _note = TextEditingController(text: widget.item?.note);
  final _ref = TextEditingController();
  late String? _state = widget.item?.booked == true ? 'booked' : widget.item?.toBook == true ? 'to_book' : null;
  late bool _keepRef = widget.item?.refMasked != null;
  bool _busy = false;
  String? _error;

  bool get _leg => widget.kind == 'leg';
  bool get _stay => widget.kind == 'stay';

  Json _fresh() {
    final t = widget.trip;
    final asked = widget.date;
    final date = asked != null && asked.compareTo(t.startsOn) >= 0 && asked.compareTo(t.endsOn) <= 0 ? asked : t.startsOn;
    final direction = widget.direction ?? (t.items.any((i) => i.kind == 'leg' && i.json['direction'] == 'out') ? 'back' : 'out');
    return {
      'kind': widget.kind, 'date': date, 'address': null, 'lat': null, 'lon': null, 'contact': null, 'note': null, 'travelMinutes': null, 'fixed': false,
      ...switch (widget.kind) {
        // Aucune heure supposée pour un trajet : elle est sur le billet.
        'leg' => {'direction': direction, 'from': '', 'to': '', 'mode': 'TRAIN', 'start': null, 'end': null, 'endDate': date},
        'stay' => {'start': '15:00', 'until': null, 'end': '11:00', 'endDate': date == t.endsOn ? nextDay(date) : t.endsOn},
        'assist' => {'start': null, 'end': null, 'who': null},
        _ => {'start': null, 'end': null, 'placeId': null, 'planId': null},
      },
    };
  }

  @override
  void dispose() {
    for (final c in [_title, _from, _to, _who, _address, _contact, _phone, _note, _ref]) {
      c.dispose();
    }
    super.dispose();
  }

  String _snapshot() => [_v, _title.text, _from.text, _to.text, _who.text, _address.text, _contact.text, _phone.text, _note.text, _ref.text, _state, _keepRef].join('|');

  Future<void> _day({bool end = false}) async {
    final t = widget.trip;
    final date = _v['date'] as String;
    // Une arrivée le lendemain du dernier jour reste possible (train de nuit, départ matinal).
    final (from, to, title) = end ? (_stay ? nextDay(date) : date, nextDay(t.endsOn), _stay ? 'Jour du départ' : 'Jour d’arrivée') : (t.startsOn, t.endsOn, _stay ? 'Première nuit' : 'Quel jour ?');
    final d = await pickDay(context, from, to, title: title);
    if (d == null || !mounted) return;
    setState(() {
      _v[end ? 'endDate' : 'date'] = d;
      if (!end && _leg) _v['endDate'] = nextDay(d, dayOf(_v['endDate'] as String).difference(dayOf(date)).inDays);
      if (!end && _stay && (_v['endDate'] as String).compareTo(d) <= 0) _v['endDate'] = nextDay(d);
    });
  }

  Future<void> _time(String key, String help) async {
    final now = (_v[key] ?? (key == 'end' ? _v['start'] : null) ?? (key == 'until' ? '21:00' : '10:00')) as String;
    final p = now.split(':').map(int.parse).toList();
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: p[0], minute: p[1]), helpText: help);
    if (t == null || !mounted) return;
    setState(() {
      _v[key] = '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
      // Une arrivée plus tôt que le départ, le même jour : c'est le lendemain. La ligne « Jour d'arrivée » le montre.
      if (_leg && _v['start'] != null && _v['end'] != null && _v['endDate'] == _v['date'] && (_v['end'] as String).compareTo(_v['start'] as String) <= 0) _v['endDate'] = nextDay(_v['date'] as String);
    });
  }

  Future<void> _keys() async {
    final c = await showActionSheet<String>(context, title: 'Dernière heure pour les clés', actions: const [
      (Icons.schedule_rounded, 'Choisir une heure', 'Écrite sur la réservation, ou donnée par l’hôtel', 'pick'),
      (Icons.help_rounded, 'Je ne sais pas', 'À demander à l’hébergement', 'none'),
    ]);
    if (!mounted || c == null) return;
    if (c == 'pick') return _time('until', 'Clés possibles jusqu’à');
    setState(() => _v['until'] = null);
  }

  Future<void> _travel() async {
    final f = DurationField('travelMinutes', Icons.route_rounded, 'Trajet pour y aller', 'Depuis l’étape d’avant, ou depuis chez vous pour la première. Installation comprise.', 1440);
    final r = await showAppSheet<({int? minutes})>(context, title: f.label, builder: (_) => MinutesSheet(f, _v['travelMinutes'] as int?));
    if (r != null && mounted) setState(() => _v['travelMinutes'] = r.minutes);
  }

  Future<void> _save() async {
    if (_busy) return;
    String? text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final missing = _title.text.trim().isEmpty && !_leg
        ? 'Donnez un nom à cette étape.'
        : _leg && (text(_from) == null || text(_to) == null)
            ? 'Indiquez le départ et l’arrivée.'
            : _v['start'] == null || _v['end'] == null
                ? 'Choisissez l’heure de début et l’heure de fin.'
                : text(_contact) == null && text(_phone) != null
                    ? 'Donnez un nom à ce contact.'
                    : null;
    if (missing != null) return setState(() => _error = missing);
    setState(() => _error = null);
    final item = {
      ..._v,
      'title': text(_title) ?? '${_modes[_v['mode']]} ${text(_from)} à ${text(_to)}',
      if (_leg) ...{'from': text(_from), 'to': text(_to)},
      if (widget.kind == 'assist') 'who': text(_who),
      'address': text(_address),
      'note': text(_note),
      'contact': text(_contact) == null ? null : {'name': text(_contact), 'phone': text(_phone)},
      'booking': _state == null ? null : {'state': _state, if (_keepRef) 'keepRef': true else 'ref': text(_ref)},
    };
    // Une aide renseigne sur un besoin : même accord que pour le planning.
    if (widget.kind == 'assist' && !await ensureNeedsConsent(context, ref)) return;
    if (!mounted) return;
    final done = await applyChange(context, ref, widget.trip, widget.item == null ? {'op': 'add', 'item': item} : {'op': 'edit', 'id': widget.item!.id, 'item': item}, (b) => setState(() => _busy = b));
    if (!mounted) return;
    if (done != null) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (_, name, _) = itemKinds[widget.kind]!;
    String hm(String key, [String none = 'À choisir']) => _v[key] == null ? none : clockText(_v[key] as String);
    final date = _v['date'] as String;
    final masked = widget.item?.refMasked;
    return Scaffold(
      appBar: AppBar(title: BarTitle(widget.item == null ? 'Ajouter : ${name.toLowerCase()}' : 'Modifier : ${name.toLowerCase()}')),
      bottomNavigationBar: BottomActionBar(children: [
        if (_error != null) Semantics(liveRegion: true, child: Text(_error!, key: const Key('item-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
        PrimaryAction(key: const Key('item-save'), label: 'Vérifier et enregistrer', busy: _busy, onPressed: _save),
      ]),
      body: UnsavedGuard(
        value: _snapshot,
        child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          if (_leg) ...[
            SegmentChoice<String>(options: const [('out', 'Aller'), ('back', 'Retour'), ('local', 'Sur place')], selected: _v['direction'] as String, onChanged: (d) => setState(() => _v['direction'] = d)),
            const SizedBox(height: Space.m),
            TextField(key: const Key('item-from'), controller: _from, maxLength: 120, decoration: const InputDecoration(labelText: 'Départ', hintText: 'Gare de Nancy', counterText: '')),
            const SizedBox(height: Space.s),
            TextField(key: const Key('item-to'), controller: _to, maxLength: 120, decoration: const InputDecoration(labelText: 'Arrivée', hintText: 'Gare de Lyon-Part-Dieu', counterText: '')),
            const SizedBox(height: Space.s),
          ],
          TextField(
            key: const Key('item-title'), controller: _title, maxLength: 120, textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: _leg ? 'Nom (facultatif)' : 'Nom', hintText: switch (widget.kind) { 'stay' => 'Hôtel de la Gare', 'assist' => 'Assistance en gare', 'leg' => 'Train du vendredi', _ => 'Musée des Confluences' }, counterText: ''),
          ),
          if (widget.kind == 'assist') ...[
            const SizedBox(height: Space.s),
            TextField(key: const Key('item-who'), controller: _who, maxLength: 120, decoration: const InputDecoration(labelText: 'Par qui (facultatif)', counterText: '')),
          ],
          const SizedBox(height: Space.s),
          GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AnswerRow(key: const Key('item-date'), icon: Icons.event_rounded, label: _stay ? 'Première nuit' : 'Jour', value: dayTitle(date), onTap: _day),
              AnswerRow(key: const Key('item-start'), icon: Icons.schedule_rounded, label: _stay ? 'Chambre disponible dès' : _leg ? 'Départ à' : 'Début', value: hm('start'), onTap: () => _time('start', _leg ? 'Heure de départ' : _stay ? 'Chambre disponible dès' : 'Heure de début')),
              if (_stay) AnswerRow(key: const Key('item-until'), icon: Icons.key_rounded, label: 'Clés possibles jusqu’à', value: hm('until', 'Inconnu'), onTap: _keys),
              if (_leg || _stay) AnswerRow(key: const Key('item-endDate'), icon: Icons.event_available_rounded, label: _stay ? 'Jour du départ' : 'Jour d’arrivée', value: dayTitle(_v['endDate'] as String), onTap: () => _day(end: true)),
              AnswerRow(key: const Key('item-end'), icon: _stay ? Icons.no_luggage_rounded : Icons.flag_rounded, label: _stay ? 'Quitter la chambre avant' : _leg ? 'Arrivée à' : 'Fin', value: hm('end'), onTap: () => _time('end', _leg ? 'Heure d’arrivée' : _stay ? 'Quitter la chambre avant' : 'Heure de fin')),
              AnswerRow(key: const Key('item-travel'), icon: Icons.route_rounded, label: 'Trajet pour y aller', value: _v['travelMinutes'] == null ? 'Inconnu' : minutesText(_v['travelMinutes'] as int), onTap: _travel),
              if (_leg)
                AnswerRow(key: const Key('item-mode'), icon: Icons.commute_rounded, label: 'Moyen de transport', value: _modes[_v['mode']]!, onTap: () async {
                  final m = await showActionSheet<String>(context, title: 'Moyen de transport', actions: [for (final e in _modes.entries) (Icons.chevron_right_rounded, e.value, null, e.key)]);
                  if (m != null && mounted) setState(() => _v['mode'] = m);
                }),
            ]),
          ),
          const SectionHeader('Réservation'),
          SegmentChoice<String?>(options: const [(null, 'Aucune'), ('to_book', 'À faire'), ('booked', 'Faite')], selected: _state, onChanged: (s) => setState(() => _state = s)),
          const SizedBox(height: Space.s),
          if (_state == 'booked') ...[
            Text('Si vous changez ses heures ici, celles du billet restent notées. Rien n’est échangé.', style: TextStyle(color: p.muted)),
            const SizedBox(height: Space.s),
            if (_keepRef)
              GlassCard(
                child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: Space.s, children: [
                  Text('Référence gardée : $masked', semanticsLabel: 'Référence gardée, masquée'),
                  TextButton(key: const Key('ref-replace'), onPressed: () => setState(() => _keepRef = false), child: const Text('Remplacer')),
                ]),
              )
            else
              TextField(key: const Key('item-ref'), controller: _ref, maxLength: 60, autocorrect: false, enableSuggestions: false, decoration: const InputDecoration(labelText: 'Référence (facultatif)', helperText: 'Visible seulement dans votre dossier.', helperMaxLines: 8, counterText: '')),
          ],
          SwitchListTile(key: const Key('item-fixed'), contentPadding: EdgeInsets.zero, value: _v['fixed'] as bool, onChanged: (v) => setState(() => _v['fixed'] = v), title: const Text('Étape fixe'), subtitle: const Text('Elle ne change plus de jour tant que vous ne la libérez pas.')),
          MoreContent(always: true, about: 'adresse, contact, note', children: [
            TextField(key: const Key('item-address'), controller: _address, maxLength: 200, decoration: const InputDecoration(labelText: 'Adresse', counterText: '')),
            const SizedBox(height: Space.s),
            TextField(key: const Key('item-contact'), controller: _contact, maxLength: 120, decoration: const InputDecoration(labelText: 'Contact', counterText: '')),
            const SizedBox(height: Space.s),
            TextField(key: const Key('item-phone'), controller: _phone, maxLength: 25, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone', counterText: '')),
            const SizedBox(height: Space.s),
            TextField(key: const Key('item-note'), controller: _note, maxLength: 500, minLines: 2, maxLines: null, decoration: const InputDecoration(labelText: 'Note', helperText: 'Pour vous seulement.')),
          ]),
        ]),
      ),
    );
  }
}
