import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/accesses.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/trips.dart' show dayKey, dayOf, dayTitle;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show AnswerRow;
import 'access_screen.dart';

const _sources = [('phone', 'Le lieu, par téléphone'), ('email', 'Le lieu, par écrit'), ('website', 'Site du lieu'), ('seen', 'Vu sur place'), ('photo', 'Photo ou plan'), ('other', 'Autre source')];
const _dayNames = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
AccessQuery _base(String placeId) => (placeId: placeId, planId: null, date: null, out: null, back: null);
/// Ouvert directement par un lien : pas d'écran précédent, on revient à la liste des portes.
void _leave(BuildContext context, String placeId) => context.canPop() ? context.pop() : context.go('/accesses/$placeId');
num? _num(TextEditingController c) => num.tryParse(c.text.trim().replaceAll(',', '.'));
String _text(num? n) => n == null ? '' : '$n'.replaceAll('.', ',');

/// D'où vient l'information, et jusqu'à quand elle compte.
class _ProofFields extends StatelessWidget {
  final String source;
  final String? until;
  final ValueChanged<String> onSource;
  final ValueChanged<String?> onUntil;
  const _ProofFields({required this.source, required this.until, required this.onSource, required this.onUntil});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(
          key: const Key('proof-source'), initialValue: source, isExpanded: true, itemHeight: null,
          decoration: const InputDecoration(labelText: 'Source'),
          items: [for (final (k, name) in _sources) DropdownMenuItem(value: k, child: Text(name))],
          onChanged: (v) => onSource(v!),
        ),
        DateRow(label: 'Valable jusqu’au', none: 'Six mois au plus', value: until, onChanged: onUntil),
      ]);
}

class DateRow extends StatelessWidget {
  final String label, none;
  final String? value;
  final ValueChanged<String?> onChanged;
  const DateRow({super.key, required this.label, required this.none, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AnswerRow(
          icon: Icons.event_rounded, label: label, value: value == null ? none : dayTitle(value!),
          onTap: () async {
            final now = DateTime.now(), first = DateTime(now.year, now.month, now.day), wish = value == null ? first : dayOf(value!);
            final d = await showDatePicker(context: context, initialDate: wish.isBefore(first) ? first : wish, firstDate: first, lastDate: first.add(const Duration(days: 1500)), helpText: label);
            if (d != null) onChanged(dayKey(d));
          },
        ),
        if (value != null) TextButton(onPressed: () => onChanged(null), child: Text('Enlever cette date', semanticsLabel: 'Enlever la date : $label')),
      ]);
}

Widget _error(BuildContext context, String? e) => e == null ? const SizedBox.shrink() : Semantics(liveRegion: true, child: Text(e, key: const Key('access-error'), style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600)));
InputDecoration _deco(String label, [String? help]) => InputDecoration(labelText: label, helperText: help, helperMaxLines: 8);
final _digits = [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')), LengthLimitingTextInputFormatter(5)];

/// Créer, corriger ou lire une porte, puis ses chemins.
class DoorScreen extends ConsumerWidget {
  final String placeId;
  final String? doorId;
  const DoorScreen({super.key, required this.placeId, this.doorId});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(accessProvider(_base(placeId)));
    final a = v.value;
    if (a == null || (doorId != null && a.door(doorId) == null)) {
      return Scaffold(appBar: AppBar(title: const BarTitle('Porte')), body: AsyncView<Accesses>(value: v, onRetry: () => ref.invalidate(accessProvider), builder: (_) => const EmptyState(icon: Icons.door_front_door_rounded, title: 'Cette porte n’est plus dans vos notes', body: 'Revenez à la liste des portes.')));
    }
    return _DoorForm(a: a, door: a.door(doorId));
  }
}

class _DoorForm extends ConsumerStatefulWidget {
  final Accesses a;
  final AccessDoor? door;
  const _DoorForm({required this.a, required this.door});
  @override
  ConsumerState<_DoorForm> createState() => _DoorFormState();
}

class _DoorFormState extends ConsumerState<_DoorForm> {
  late final AccessDoor? _d = widget.door;
  late final _label = TextEditingController(text: _d?.label), _sill = TextEditingController(text: _text(_d?.sillCm)), _width = TextEditingController(text: _text(_d?.widthCm)), _slope = TextEditingController(text: _text(_d?.slopePct));
  late final _meeting = TextEditingController(text: _d?.meeting), _note = TextEditingController(text: _d?.note);
  late String _use = _d?.use ?? 'both', _source = _d?.source ?? 'phone';
  late int? _steps = _d?.steps;
  late String _hours = _d?.hours == null ? 'unknown' : _d!.hours!.isEmpty ? 'always' : 'set';
  late String _from = _d?.hours?.firstOrNull?.from ?? '18:00', _to = _d?.hours?.firstOrNull?.to ?? '23:00';
  late final Set<int> _days = {...?_d?.hours?.firstOrNull?.days};
  late String? _works = _d?.worksUntil, _until = _d?.validUntil;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    if (_days.isEmpty) _days.addAll([1, 2, 3, 4, 5, 6, 7]);
  }

  @override
  void dispose() {
    for (final c in [_label, _sill, _width, _slope, _meeting, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _send(Json change, {bool leave = true}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final e = await saveAccess(ref, context, widget.a, change);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = e;
    });
    if (e == null && leave) _leave(context, widget.a.placeId);
  }

  void _save() {
    if (_label.text.trim().isEmpty) return setState(() => _message = 'Donnez un nom à cette porte.');
    if (_hours == 'set' && _days.isEmpty) return setState(() => _message = 'Choisissez au moins un jour d’ouverture.');
    // Plusieurs plages (données ouvertes) : seule la première est modifiable ici, les autres sont gardées.
    final rest = _d?.hours == null || _d!.hours!.length < 2 ? const <Json>[] : [for (final h in _d.hours!.skip(1)) {'days': h.days, 'from': h.from, 'to': h.to}];
    _send({
      'op': 'door',
      'door': {
        'id': _d?.id, 'label': _label.text.trim(), 'use': _use, 'steps': _steps,
        'hours': switch (_hours) { 'unknown' => null, 'always' => const [], _ => [{'days': _days.toList()..sort(), 'from': _from, 'to': _to}, ...rest] },
        'sillCm': _num(_sill), 'widthCm': _num(_width), 'slopePct': _num(_slope), 'worksUntil': _works, 'meeting': _meeting.text.trim(),
        'source': _source, 'validUntil': _until, 'note': _note.text.trim(),
      },
    });
  }

  Future<void> _time({required bool end}) async {
    final p = (end ? _to : _from).split(':').map(int.parse).toList();
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: p[0], minute: p[1]), helpText: end ? 'Heure de fermeture' : 'Heure d’ouverture');
    if (t == null || !mounted) return;
    final v = '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
    setState(() => end ? _to = v : _from = v);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.a, d = _d, p = context.palette;
    final fixed = d?.readOnly ?? false;
    final legs = a.door(d?.id)?.legs ?? const <AccessLeg>[];
    return Scaffold(
      appBar: AppBar(title: BarTitle(d?.label ?? 'Nouvelle porte')),
      bottomNavigationBar: fixed ? null : BottomActionBar(children: [_error(context, _message), PrimaryAction(key: const Key('door-save'), label: d == null ? 'Ajouter cette porte' : 'Enregistrer', busy: _busy, onPressed: _save)]),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        if (d != null) ...[
          const SectionHeader('Chemins'),
          for (final (end, name) in [for (final s in a.stops) (s.id, s.label), ('inside', 'la salle')]) _path(a, d, end, name, legs.where((l) => l.end == end).toList()),
          if (a.stops.isEmpty) const Text('Ajoutez d’abord un arrêt pour décrire le chemin depuis la rue.'),
          const SectionHeader('Cette porte'),
        ],
        if (fixed) ...[
          Text('Vient de ${d!.sourceText.toLowerCase()}, le ${d.onText}. Vous pouvez ajouter vos chemins, pas modifier la porte.'),
          if (d.note != null) Text(d.note!, style: const TextStyle(fontWeight: FontWeight.w700)),
        ] else ...[
          TextField(key: const Key('door-label'), controller: _label, maxLength: 60, decoration: _deco('Nom', 'Par exemple : entrée rue du Parc, sortie du parking')),
          SegmentChoice<String>(options: const [('both', 'Entrée et sortie'), ('in', 'Entrée seule'), ('out', 'Sortie seule')], selected: _use, onChanged: (v) => setState(() => _use = v)),
          const SectionHeader('Marches'),
          SegmentChoice<int?>(options: const [(null, 'Nombre inconnu'), (0, 'Aucune'), (1, 'Une ou plus')], selected: _steps == null || _steps == 0 ? _steps : 1, onChanged: (v) => setState(() => _steps = v)),
          if ((_steps ?? 0) > 0) StepperField(label: 'Nombre de marches', value: _steps!, min: 1, max: 60, format: (v) => '$v', onChanged: (v) => setState(() => _steps = v)),
          const SectionHeader('Horaires'),
          SegmentChoice<String>(options: const [('unknown', 'Horaires inconnus'), ('always', 'Toujours ouverte'), ('set', 'À certaines heures')], selected: _hours, onChanged: (v) => setState(() => _hours = v)),
          if (_hours == 'set') ...[
            AnswerRow(key: const Key('door-from'), icon: Icons.lock_open_rounded, label: 'Ouvre à', value: _from.replaceAll(':', ' h '), onTap: () => _time(end: false)),
            AnswerRow(key: const Key('door-to'), icon: Icons.lock_rounded, label: _to.compareTo(_from) < 0 ? 'Ferme le lendemain à' : 'Ferme à', value: _to.replaceAll(':', ' h '), onTap: () => _time(end: true)),
            Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
              for (final (i, n) in _dayNames.indexed) FilterChip(label: Text(n), selected: _days.contains(i + 1), labelStyle: TextStyle(color: _days.contains(i + 1) ? p.onPrimary : p.onSurface), checkmarkColor: p.onPrimary, onSelected: (v) => setState(() => v ? _days.add(i + 1) : _days.remove(i + 1))),
            ]),
          ],
          const SizedBox(height: Space.m),
          _ProofFields(source: _source, until: _until, onSource: (v) => setState(() => _source = v), onUntil: (v) => setState(() => _until = v)),
          MoreContent(always: true, about: 'seuil, largeur, pente, travaux, rendez-vous', children: [
            TextField(key: const Key('door-sill'), controller: _sill, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: _digits, decoration: _deco('Seuil, en cm')),
            const SizedBox(height: Space.s),
            TextField(key: const Key('door-width'), controller: _width, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: _digits, decoration: _deco('Largeur de passage, en cm')),
            const SizedBox(height: Space.s),
            TextField(controller: _slope, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: _digits, decoration: _deco('Pente, en %', 'Seulement si elle est écrite quelque part. L’app l’affiche, vous jugez.')),
            DateRow(label: 'Travaux jusqu’au', none: 'Pas de travaux connus', value: _works, onChanged: (v) => setState(() => _works = v)),
            TextField(controller: _meeting, maxLength: 160, decoration: _deco('Point de rendez-vous')),
            TextField(controller: _note, maxLength: 300, minLines: 1, maxLines: 4, decoration: _deco('Note')),
          ]),
          if (d != null)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: p.danger),
              onPressed: _busy
                  ? null
                  : () async {
                      if (await confirmAction(context, title: 'Retirer cette porte ?', body: 'Ses chemins seront effacés de vos notes.', action: 'Retirer') && mounted) await _send({'op': 'removeDoor', 'doorId': d.id});
                    },
              icon: const Icon(Icons.delete_rounded), label: const Text('Retirer cette porte'),
            ),
        ],
      ]),
    );
  }

  Widget _path(Accesses a, AccessDoor d, String end, String name, List<AccessLeg> legs) {
    String url(String way) => Uri(path: '/accesses/${a.placeId}/path', queryParameters: {'door': d.id, 'end': end, 'way': way}).toString();
    final missingWay = legs.any((l) => l.way == 'both') ? null : legs.isEmpty ? 'both' : legs.any((l) => l.way == 'out') && !legs.any((l) => l.way == 'back') ? 'back' : !legs.any((l) => l.way == 'out') ? 'out' : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(end == 'inside' ? 'Entre la porte et la salle' : 'Entre « $name » et la porte', style: Theme.of(context).textTheme.titleMedium),
          if (legs.isEmpty) const Text('Chemin non renseigné.'),
          for (final l in legs) ...[
            Text('${switch (l.way) { 'out' => 'À l’aller', 'back' => 'Au retour', _ => 'Dans les deux sens' }}. ${l.sourceText}, le ${l.onText}.', style: TextStyle(color: context.palette.muted)),
            for (final s in l.sections) Text('• ${s.text}${s.minutes == null ? '' : ', ${s.minutes} min'}'),
            if (!l.readOnly) TextButton(onPressed: () => context.push(url(l.way)), child: Text('Modifier', semanticsLabel: 'Modifier le chemin, ${end == 'inside' ? 'porte et salle' : name}, ${l.way == 'out' ? 'aller' : l.way == 'back' ? 'retour' : 'deux sens'}')),
          ],
          if (missingWay != null) ...[
            const SizedBox(height: Space.xs),
            OutlinedButton(key: Key('path-$end'), onPressed: () => context.push(url(missingWay)), child: Text(missingWay == 'both' ? 'Décrire ce chemin' : missingWay == 'back' ? 'Décrire le retour' : 'Décrire l’aller', semanticsLabel: '${missingWay == 'back' ? 'Décrire le retour' : missingWay == 'out' ? 'Décrire l’aller' : 'Décrire ce chemin'}, ${end == 'inside' ? 'entre la porte et la salle' : 'depuis $name'}')),
          ],
        ]),
      ),
    );
  }
}

class _Part {
  final text = TextEditingController(), minutes = TextEditingController(), landmark = TextEditingController();
  String? stepFree;
  bool indoor = false;
  void dispose() {
    text.dispose();
    minutes.dispose();
    landmark.dispose();
  }
}

/// Un chemin, morceau par morceau. Un morceau que l'on ne connaît pas s'écrit aussi.
class PathScreen extends ConsumerStatefulWidget {
  final String placeId, doorId, end, way;
  const PathScreen({super.key, required this.placeId, required this.doorId, required this.end, required this.way});
  @override
  ConsumerState<PathScreen> createState() => _PathScreenState();
}

class _PathScreenState extends ConsumerState<PathScreen> {
  final _parts = <_Part>[];
  late String _way = widget.way, _source = 'seen';
  String? _until, _message;
  bool _busy = false, _loaded = false;

  @override
  void dispose() {
    for (final p in _parts) {
      p.dispose();
    }
    super.dispose();
  }

  void _load(Accesses a) {
    _loaded = true;
    final l = a.door(widget.doorId)?.legs.where((l) => l.end == widget.end && l.way == widget.way && !l.readOnly).firstOrNull;
    _source = l?.source ?? 'seen';
    _until = l?.validUntil;
    for (final s in l?.sections ?? const <PathSection>[]) {
      _parts.add(_Part()
        ..text.text = s.text
        ..minutes.text = s.minutes == null ? '' : '${s.minutes}'
        ..landmark.text = s.landmark ?? ''
        ..stepFree = s.stepFree
        ..indoor = s.indoor);
    }
    if (_parts.isEmpty) _parts.add(_Part()..indoor = widget.end == 'inside');
  }

  Future<void> _save(Accesses a, {bool erase = false}) async {
    if (_busy) return;
    if (!erase && _parts.any((p) => p.text.text.trim().isEmpty)) return setState(() => _message = 'Décrivez chaque morceau, ou retirez-le.');
    if (!erase && _parts.any((p) => p.minutes.text.isNotEmpty && (int.tryParse(p.minutes.text) ?? 999) > 120)) return setState(() => _message = 'Vérifiez les durées : 120 minutes au plus par morceau.');
    setState(() {
      _busy = true;
      _message = null;
    });
    final e = await saveAccess(ref, context, a, {
      'op': 'leg', 'doorId': widget.doorId, 'end': widget.end, 'way': _way, 'source': _source, 'validUntil': _until,
      'sections': erase ? const [] : [for (final p in _parts) {'text': p.text.text.trim(), 'minutes': int.tryParse(p.minutes.text), 'stepFree': p.stepFree, 'landmark': p.landmark.text.trim(), 'indoor': p.indoor}],
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = e;
    });
    if (e == null) _leave(context, widget.placeId);
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(accessProvider(_base(widget.placeId)));
    final a = v.value, p = context.palette;
    if (a != null && !_loaded) _load(a);
    final door = a?.door(widget.doorId);
    final stop = a?.stops.where((s) => s.id == widget.end).firstOrNull?.label;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Décrire un chemin')),
      bottomNavigationBar: a == null || door == null ? null : BottomActionBar(children: [_error(context, _message), PrimaryAction(key: const Key('path-save'), label: 'Enregistrer ce chemin', busy: _busy, onPressed: () => _save(a))]),
      body: AsyncView<Accesses>(
        value: v, onRetry: () => ref.invalidate(accessProvider),
        builder: (a) => door == null
            ? const EmptyState(icon: Icons.door_front_door_rounded, title: 'Cette porte n’est plus dans vos notes', body: 'Revenez à la liste des portes.')
            : ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
                Text(widget.end == 'inside' ? 'De « ${door.label} » à la salle' : 'De « ${stop ?? 'cet arrêt'} » à « ${door.label} »', style: Theme.of(context).textTheme.titleMedium),
                Text(_way == 'back' ? 'Décrivez dans le sens du retour.' : 'Décrivez dans le sens de l’aller. Un morceau inconnu se note aussi : l’app ne le devinera pas.', style: TextStyle(color: p.muted)),
                const SizedBox(height: Space.m),
                SegmentChoice<String>(options: const [('both', 'Deux sens'), ('out', 'Aller'), ('back', 'Retour')], selected: _way, onChanged: (v) => setState(() => _way = v)),
                const SizedBox(height: Space.m),
                for (final (i, x) in _parts.indexed)
                  Padding(
                    key: ObjectKey(x),
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: GlassCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('Morceau ${i + 1}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        TextField(key: Key('part-text-$i'), controller: x.text, maxLength: 200, minLines: 1, maxLines: 4, decoration: _deco('Consigne', 'Suivre le trottoir de droite, prendre l’ascenseur…')),
                        Semantics(container: true, explicitChildNodes: true, label: 'Marches, morceau ${i + 1}', child: SegmentChoice<String?>(options: const [('yes', 'Sans marche'), ('no', 'Marches'), (null, 'Inconnu')], selected: x.stepFree, onChanged: (v) => setState(() => x.stepFree = v))),
                        const SizedBox(height: Space.s),
                        TextField(key: Key('part-minutes-$i'), controller: x.minutes, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)], decoration: _deco('Minutes, à votre rythme')),
                        const SizedBox(height: Space.s),
                        TextField(controller: x.landmark, maxLength: 160, decoration: _deco('Repère facile à reconnaître')),
                        if (_parts.length > 1)
                          Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setState(() => _parts.removeAt(i).dispose()), child: Text('Retirer ce morceau', semanticsLabel: 'Retirer le morceau ${i + 1}'))),
                      ]),
                    ),
                  ),
                if (_parts.length < 10) OutlinedButton.icon(key: const Key('part-add'), onPressed: () => setState(() => _parts.add(_Part()..indoor = widget.end == 'inside')), icon: const Icon(Icons.add_rounded), label: const Text('Ajouter un morceau')),
                const SizedBox(height: Space.m),
                _ProofFields(source: _source, until: _until, onSource: (v) => setState(() => _source = v), onUntil: (v) => setState(() => _until = v)),
                if (door.legs.any((l) => l.end == widget.end && l.way == _way && !l.readOnly)) TextButton.icon(style: TextButton.styleFrom(foregroundColor: p.danger), onPressed: _busy ? null : () => _save(a, erase: true), icon: const Icon(Icons.delete_rounded), label: const Text('Effacer ce chemin')),
              ]),
      ),
    );
  }
}
