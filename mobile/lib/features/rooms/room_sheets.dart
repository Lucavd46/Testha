import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/lodgings.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/trips.dart' show dayKey, dayText;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'lodging_screens.dart' show RoomVerdict, lodgingProvider;

typedef SaveChange = Future<String?> Function(Lodging l, Json change, [String? done]);

const _sources = [('phone', 'Hôtel, par téléphone'), ('email', 'Hôtel, par écrit'), ('website', 'Site de l’hôtel'), ('measured', 'Mesuré par vous'), ('seen', 'Vu sur place'), ('review', 'Avis d’un client'), ('photo', 'Photo seule'), ('other', 'Autre source')];
const _sides = [('left', 'Gauche'), ('right', 'Droite'), ('both', 'Les deux')];

/// Un texte court à écrire. L'enregistrement se fait dans l'écran d'origine.
class TextSheet extends StatefulWidget {
  final String label, action;
  final String? value, help;
  final int max;
  const TextSheet({super.key, required this.label, required this.action, this.value, this.help, this.max = 80});
  @override
  State<TextSheet> createState() => _TextSheetState();
}

class _TextSheetState extends State<TextSheet> {
  late final _c = TextEditingController(text: widget.value);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('sheet-text'), controller: _c, maxLength: widget.max, autofocus: true, decoration: InputDecoration(labelText: widget.label, helperText: widget.help, helperMaxLines: 8), onChanged: (_) => setState(() {})),
        const SizedBox(height: Space.s),
        PrimaryAction(key: const Key('sheet-ok'), label: widget.action, onPressed: _c.text.trim().isEmpty ? null : () => Navigator.pop(context, _c.text.trim())),
      ]);
}

/// Nombre et unité, toujours choisis ensemble. « 82,5 » et « 82.5 » se valent.
class MeasureInput extends StatelessWidget {
  final TextEditingController controller;
  final String unit;
  final ValueChanged<String> onUnit;
  final String label;
  const MeasureInput({super.key, required this.controller, required this.unit, required this.onUnit, this.label = 'Mesure'});
  static double? parse(String s) => double.tryParse(s.trim().replaceAll(',', '.'));
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          key: const Key('measure'), controller: controller, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')), LengthLimitingTextInputFormatter(7)],
          decoration: InputDecoration(labelText: '$label, en $unit'),
        ),
        const SizedBox(height: Space.s),
        SegmentChoice<String>(options: const [('cm', 'Centimètres'), ('mm', 'Millimètres')], selected: unit, onChanged: onUnit),
      ]);
}

/// Bas d'une feuille : erreur du serveur juste au-dessus du bouton, la saisie reste.
class SheetSaveBar extends StatelessWidget {
  final String? error;
  final bool busy;
  final String label;
  final VoidCallback onSave;
  const SheetSaveBar({super.key, required this.error, required this.busy, required this.label, required this.onSave});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: Space.m),
        if (error != null) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Semantics(liveRegion: true, child: Text(error!, key: const Key('sheet-error'), style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600)))),
        PrimaryAction(key: const Key('sheet-save'), label: label, busy: busy, onPressed: onSave),
      ]);
}

/// État commun des feuilles qui enregistrent elles-mêmes.
mixin SheetSaving<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String? error;
  Future<bool> run(Future<String?> Function() f, {bool close = true}) async {
    if (busy) return false;
    setState(() {
      busy = true;
      error = null;
    });
    final e = await f();
    if (!mounted) return e == null;
    setState(() {
      busy = false;
      error = e;
    });
    if (e == null && close) Navigator.pop(context);
    return e == null;
  }
}

class MeasureSheet extends StatefulWidget {
  final String hint;
  final int? mm;
  final Future<String?> Function(Json value) onSave;
  const MeasureSheet({super.key, required this.hint, required this.mm, required this.onSave});
  @override
  State<MeasureSheet> createState() => _MeasureSheetState();
}

class _MeasureSheetState extends State<MeasureSheet> with SheetSaving {
  late final _c = TextEditingController(text: _cm(widget.mm));
  String _unit = 'cm';
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.hint, style: TextStyle(color: context.palette.muted)),
        const SizedBox(height: Space.m),
        MeasureInput(controller: _c, unit: _unit, onUnit: (u) => setState(() => _unit = u)),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () {
          final n = MeasureInput.parse(_c.text);
          if (n == null) return setState(() => error = 'Écrivez un nombre.');
          run(() => widget.onSave({'value': n, 'unit': _unit}));
        }),
      ]);
}

String _cm(int? mm) => mm == null ? '' : (mm % 10 == 0 ? '${mm ~/ 10}' : '${mm / 10}'.replaceAll('.', ','));

class CriterionSheet extends StatefulWidget {
  final Future<String?> Function(Json value) onSave;
  const CriterionSheet({super.key, required this.onSave});
  @override
  State<CriterionSheet> createState() => _CriterionSheetState();
}

class _CriterionSheetState extends State<CriterionSheet> with SheetSaving {
  final _c = TextEditingController();
  String _scope = 'room', _kind = 'yes';
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('criterion-label'), controller: _c, maxLength: 80, decoration: const InputDecoration(labelText: 'Critère', helperText: 'Ce nom apparaîtra dans le texte à envoyer à l’hôtel.', helperMaxLines: 8)),
        const SizedBox(height: Space.s),
        SegmentChoice<String>(options: const [('room', 'Dans la chambre'), ('building', 'Tout l’immeuble')], selected: _scope, onChanged: (v) => setState(() => _scope = v)),
        const SizedBox(height: Space.s),
        SegmentChoice<String>(options: const [('yes', 'Oui ou non'), ('min', 'Au moins'), ('max', 'Au plus')], selected: _kind, onChanged: (v) => setState(() => _kind = v)),
        SheetSaveBar(error: error, busy: busy, label: 'Ajouter ce critère', onSave: () {
          if (_c.text.trim().isEmpty) return setState(() => error = 'Donnez un nom à ce critère.');
          run(() => widget.onSave({'label': _c.text.trim(), 'scope': _scope, 'kind': _kind}));
        }),
      ]);
}

/// Une ligne de la comparaison : ce que l'on sait et d'où, une information à ajouter, son propre repère.
class RowSheet extends ConsumerStatefulWidget {
  final String lodgingId, rowKey;
  final SaveChange save;
  const RowSheet({super.key, required this.lodgingId, required this.rowKey, required this.save});
  @override
  ConsumerState<RowSheet> createState() => _RowSheetState();
}

class _RowSheetState extends ConsumerState<RowSheet> with SheetSaving {
  final _n = TextEditingController(), _by = TextEditingController(), _note = TextEditingController(), _want = TextEditingController();
  bool _adding = false, _wanting = false;
  String _unit = 'cm', _source = 'phone';
  String? _value, _room;
  DateTime _on = DateTime.now();

  @override
  void dispose() {
    for (final c in [_n, _by, _note, _want]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _change(Lodging l, Json change) => run(() => widget.save(l, change), close: false);

  Future<void> _addFact(Lodging l, RoomRow r) async {
    final n = r.measure ? MeasureInput.parse(_n.text) : null;
    if (r.measure && n == null) return setState(() => error = 'Écrivez la mesure donnée.');
    if (!r.measure && _value == null) return setState(() => error = 'Choisissez la réponse donnée.');
    String? text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final ok = await run(
      () => widget.save(l, {
        'op': 'addFact',
        'fact': {'key': r.key, 'roomId': r.building ? null : _room, 'value': r.measure ? {'value': n, 'unit': _unit} : _value, 'source': _source, 'by': text(_by), 'note': text(_note), 'on': dayKey(_on)},
      }),
      close: false,
    );
    if (ok && mounted) {
      setState(() {
        _adding = false;
        _value = null;
      });
      for (final c in [_n, _by, _note]) {
        c.clear();
      }
    }
  }

  Future<void> _saveWant(Lodging l, RoomRow r) async {
    final n = MeasureInput.parse(_want.text);
    if (n == null) return setState(() => error = 'Écrivez un nombre.');
    if (await run(() => widget.save(l, {'op': 'criterion', 'key': r.key, 'want': {'value': n, 'unit': _unit}}), close: false) && mounted) setState(() => _wanting = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = ref.watch(lodgingProvider(widget.lodgingId)).value;
    final r = l?.row(widget.rowKey);
    if (l == null || r == null) return const Text('Ce critère n’existe plus.');
    _room ??= l.chosenId ?? l.rooms.firstOrNull?.id;
    if (_adding) return _form(l, r);
    final p = context.palette;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (r.building) RoomVerdict(r.cells['building']!) else for (final x in l.rooms) RoomVerdict(r.cells[x.id]!, room: x.label),
      const SizedBox(height: Space.m),
      for (final f in l.facts.where((f) => f.key == r.key)) _fact(l, f),
      FilledButton.icon(
        key: const Key('fact-add'),
        style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)),
        onPressed: busy || (!r.building && l.rooms.isEmpty)
            ? null
            : () => setState(() {
                  _adding = true;
                  _unit = 'cm';
                  error = null;
                }),
        icon: const Icon(Icons.add_rounded), label: const Text('Ajouter une information'),
      ),
      const SizedBox(height: Space.m),
      if (r.kind != 'yes') ...[
        Text('Votre repère', style: Theme.of(context).textTheme.titleMedium),
        Text('Pour cette fiche seulement. Votre profil ne change pas, et l’hôtel ne le voit pas.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        if (r.kind == 'side')
          SegmentChoice<String?>(options: const [(null, 'Aucun'), ..._sides], selected: r.want as String?, onChanged: (v) => _change(l, {'op': 'criterion', 'key': r.key, 'want': v}))
        else if (_wanting) ...[
          MeasureInput(controller: _want, unit: _unit, onUnit: (u) => setState(() => _unit = u), label: r.kind == 'min' ? 'Au moins' : 'Au plus'),
          const SizedBox(height: Space.s),
          PrimaryAction(key: const Key('want-save'), label: 'Garder ce repère', busy: busy, onPressed: () => _saveWant(l, r)),
        ] else
          Wrap(spacing: Space.s, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(r.wantText ?? 'Aucun', style: const TextStyle(fontWeight: FontWeight.w700)),
            TextButton(
              key: const Key('want-edit'),
              onPressed: busy ? null : () => setState(() {
                    _wanting = true;
                    _unit = 'cm';
                    _want.text = _cm(r.want as int?);
                  }),
              child: Text(r.want == null ? 'Choisir un repère' : 'Changer mon repère'),
            ),
            if (r.want != null) TextButton(onPressed: busy ? null : () => _change(l, {'op': 'criterion', 'key': r.key, 'want': null}), child: const Text('Retirer mon repère')),
          ]),
        const SizedBox(height: Space.s),
      ],
      SwitchListTile(key: const Key('row-ignore'), contentPadding: EdgeInsets.zero, value: r.ignored, onChanged: busy ? null : (v) => _change(l, {'op': 'criterion', 'key': r.key, 'ignored': v}), title: const Text('Ignorer ce critère'), subtitle: const Text('Il ne compte plus et n’est plus demandé.')),
      if (r.custom)
        TextButton.icon(style: TextButton.styleFrom(foregroundColor: p.danger), onPressed: busy ? null : () => run(() => widget.save(l, {'op': 'removeCriterion', 'key': r.key})), icon: const Icon(Icons.delete_rounded), label: const Text('Supprimer ce critère')),
      if (error != null) Semantics(liveRegion: true, child: Text(error!, key: const Key('sheet-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
    ]);
  }

  Widget _fact(Lodging l, RoomFact f) {
    final p = context.palette;
    final room = l.rooms.where((r) => r.id == f.roomId).firstOrNull?.label;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: Column(key: Key('fact-${f.id}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
        MergeSemantics(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${room == null ? '' : 'Chambre $room : '}${f.text}', style: TextStyle(fontWeight: FontWeight.w700, color: f.aside ? p.muted : null)),
            Text([f.sourceText, ?f.by, f.dayText].join(', '), style: TextStyle(color: p.muted)),
            if (f.note != null) Text(f.note!),
            if (f.aside) const Text('Écartée : elle ne compte pas.') else if (f.old) Text('Plus de six mois', style: TextStyle(color: p.declared)),
            if (f.readOnly) const Text('Vient d’Explorer. Pour la corriger, passez par la fiche du lieu.'),
          ]),
        ),
        if (!f.readOnly)
          Wrap(spacing: Space.s, children: [
            TextButton(onPressed: busy ? null : () => _change(l, {'op': 'aside', 'factId': f.id, 'aside': !f.aside}), child: Text(f.aside ? 'Reprendre' : 'Écarter', semanticsLabel: '${f.aside ? 'Reprendre' : 'Écarter'} : ${f.text}, ${f.sourceText}${room == null ? '' : ', chambre $room'}')),
            TextButton(onPressed: busy ? null : () => _change(l, {'op': 'removeFact', 'factId': f.id}), child: Text('Effacer', semanticsLabel: 'Effacer : ${f.text}, ${f.sourceText}${room == null ? '' : ', chambre $room'}')),
          ]),
      ]),
    );
  }

  Widget _form(Lodging l, RoomRow r) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!r.building && l.rooms.length > 1) ...[
          SegmentChoice<String>(options: [for (final x in l.rooms) (x.id, 'Chambre ${x.label}')], selected: _room!, onChanged: (v) => setState(() => _room = v)),
          const SizedBox(height: Space.m),
        ],
        if (r.measure)
          MeasureInput(controller: _n, unit: _unit, onUnit: (u) => setState(() => _unit = u))
        else
          SegmentChoice<String?>(options: r.kind == 'side' ? _sides : const [('yes', 'Oui'), ('no', 'Non')], selected: _value, onChanged: (v) => setState(() => _value = v)),
        const SizedBox(height: Space.m),
        DropdownButtonFormField<String>(
          key: const Key('fact-source'), initialValue: _source, isExpanded: true, itemHeight: null,
          decoration: const InputDecoration(labelText: 'Source'),
          items: [for (final (k, name) in _sources) DropdownMenuItem(value: k, child: Text(name))],
          onChanged: (v) => setState(() => _source = v!),
        ),
        if (_source == 'photo') Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text(r.measure ? 'Une photo ne suffit pas pour une mesure : demandez-la à l’hôtel.' : 'Vu en photo, ce point restera à confirmer.', style: TextStyle(color: context.palette.declared, fontWeight: FontWeight.w600))),
        const SizedBox(height: Space.s),
        ListRow(
          onTap: () async {
            final now = DateTime.now();
            final d = await showDatePicker(context: context, initialDate: _on, firstDate: now.subtract(const Duration(days: 1825)), lastDate: now, helpText: 'Jour de l’information');
            if (d != null && mounted) setState(() => _on = d);
          },
          child: Row(children: [Icon(Icons.event_rounded, color: context.palette.primary), const SizedBox(width: Space.m), Expanded(child: Text('Donnée le ${dayText(dayKey(_on))}')), const Icon(Icons.edit_rounded, size: 20)]),
        ),
        MoreContent(always: true, about: 'qui l’a dit, note', children: [
          TextField(key: const Key('fact-by'), controller: _by, maxLength: 80, decoration: const InputDecoration(labelText: 'Qui l’a dit', counterText: '')),
          const SizedBox(height: Space.s),
          TextField(key: const Key('fact-note'), controller: _note, maxLength: 300, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'Note')),
        ]),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () => _addFact(l, r)),
        const SizedBox(height: Space.s),
        OutlinedButton(onPressed: busy ? null : () => setState(() => _adding = false), child: const Text('Revenir à la ligne')),
      ]);
}
