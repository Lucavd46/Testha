import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/homes.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../equipment/equipment_screens.dart' show numberIn;
import '../rooms/room_sheets.dart' show MeasureInput, SheetSaveBar, SheetSaving;
import '../together/chat_pane.dart' show newTogetherClientId;
import 'home_store.dart';

const homeSources = [('phone', 'Bailleur ou agence, à l’oral'), ('email', 'Bailleur ou agence, par écrit'), ('ad', 'Annonce'), ('seen', 'Vu pendant la visite'), ('measured', 'Mesuré par vous'), ('photo', 'Photo seule')];

String eurosText(int cents) => '${cents ~/ 100}${cents % 100 == 0 ? '' : ',${'${cents % 100}'.padLeft(2, '0')}'} €';
String eurosField(int? cents) => cents == null ? '' : eurosText(cents).replaceAll(' €', '');
/// null : rien d'écrit, ou illisible.
int? centsIn(TextEditingController c) {
  final n = double.tryParse(c.text.trim().replaceAll(',', '.'));
  return n == null ? null : (n * 100).round();
}

final amountInput = [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')), LengthLimitingTextInputFormatter(9)];

/// Champ d'un montant en euros.
class AmountField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? help;
  const AmountField({super.key, required this.controller, required this.label, this.help});
  @override
  Widget build(BuildContext context) => TextField(
        controller: controller, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: amountInput,
        decoration: InputDecoration(labelText: label, suffixText: '€', helperText: help, helperMaxLines: 8),
      );
}

String? _t(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

/// Filtre de montant. Renvoie (null,) pour tout afficher.
class AmountSheet extends StatefulWidget {
  final int? cents;
  const AmountSheet({super.key, required this.cents});
  @override
  State<AmountSheet> createState() => _AmountSheetState();
}

class _AmountSheetState extends State<AmountSheet> {
  late final _c = TextEditingController(text: eurosField(widget.cents));
  String? _error;
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AmountField(key: const Key('amount'), controller: _c, label: 'Par mois, au plus', help: 'Charges comprises. Si les charges d’un logement sont inconnues, il reste dans la liste avec une mention.'),
        SheetSaveBar(error: _error, busy: false, label: 'Filtrer', onSave: () {
          final n = centsIn(_c);
          n == null ? setState(() => _error = 'Écrivez un montant.') : Navigator.pop(context, (n,));
        }),
      ]);
}

class NotesSheet extends ConsumerStatefulWidget {
  final Home home;
  const NotesSheet({super.key, required this.home});
  @override
  ConsumerState<NotesSheet> createState() => _NotesSheetState();
}

class _NotesSheetState extends ConsumerState<NotesSheet> with SheetSaving {
  late final _c = TextEditingController(text: widget.home.notes);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
        value: () => _c.text,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(key: const Key('notes'), controller: _c, maxLength: 4000, minLines: 4, maxLines: null, decoration: const InputDecoration(labelText: 'Mes notes', helperText: 'Elles ne partent jamais avec les questions au bailleur.', helperMaxLines: 8)),
          SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () => run(() => saveHome(ref, context, widget.home, {'op': 'notes', 'notes': _t(_c)}))),
        ]),
      );
}

/// Durée et marches d'un trajet, notées par la personne. L'app ne calcule pas ce trajet.
class TravelSheet extends ConsumerStatefulWidget {
  final Home home;
  final HomeTravel travel;
  const TravelSheet({super.key, required this.home, required this.travel});
  @override
  ConsumerState<TravelSheet> createState() => _TravelSheetState();
}

class _TravelSheetState extends ConsumerState<TravelSheet> with SheetSaving {
  late final _min = TextEditingController(text: widget.travel.minutes?.toString()), _how = TextEditingController(text: widget.travel.how);
  late String? _flat = widget.travel.stepFree;
  @override
  void dispose() {
    _min.dispose();
    _how.dispose();
    super.dispose();
  }

  Future<void> _save(Json? travel) => run(() => saveHome(ref, context, widget.home, {'op': 'travel', 'destinationId': widget.travel.id, 'travel': travel}));

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Notez un trajet que vous avez fait ou vérifié ailleurs. L’app ne calcule pas sa durée ici.', style: TextStyle(color: context.palette.muted)),
        const SizedBox(height: Space.m),
        TextField(key: const Key('travel-minutes'), controller: _min, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)], decoration: const InputDecoration(labelText: 'Durée, en minutes', helperText: 'De porte à porte. Vide si vous ne savez pas.', helperMaxLines: 8)),
        const SizedBox(height: Space.m),
        const Text('Sans aucune marche ?'),
        const SizedBox(height: Space.xs),
        SegmentChoice<String?>(options: const [('yes', 'Oui'), ('no', 'Non'), (null, 'Je ne sais pas')], selected: _flat, onChanged: (v) => setState(() => _flat = v)),
        const SizedBox(height: Space.m),
        TextField(key: const Key('travel-how'), controller: _how, maxLength: 200, minLines: 1, maxLines: 4, decoration: const InputDecoration(labelText: 'Comment', helperText: 'Ligne de bus, voiture, aide…', helperMaxLines: 8)),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () => _save({'minutes': int.tryParse(_min.text), 'stepFree': _flat, 'how': _t(_how)})),
        if (widget.travel.state != 'unknown' || widget.travel.minutes != null) TextButton(onPressed: busy ? null : () => _save(null), child: const Text('Effacer ce trajet')),
      ]);
}

class WorkSheet extends ConsumerStatefulWidget {
  final Home home;
  final HomeWork? work;
  /// Critère que ces travaux concernent, quand on part de sa ligne.
  final String? about;
  const WorkSheet({super.key, required this.home, required this.work, this.about});
  @override
  ConsumerState<WorkSheet> createState() => _WorkSheetState();
}

class _WorkSheetState extends ConsumerState<WorkSheet> with SheetSaving {
  late final _id = widget.work?.id ?? newTogetherClientId();
  late final _label = TextEditingController(text: widget.work?.label), _cost = TextEditingController(text: eurosField(widget.work?.costCents));
  late String? _key = widget.work?.key ?? widget.about;
  late bool _ask = widget.work?.ask ?? false;
  @override
  void dispose() {
    _label.dispose();
    _cost.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('work-label'), controller: _label, maxLength: 120, decoration: const InputDecoration(labelText: 'Travaux', helperText: 'Rampe amovible, barre d’appui…', helperMaxLines: 8)),
        const SizedBox(height: Space.s),
        DropdownButtonFormField<String?>(
          initialValue: widget.home.rows.any((r) => r.key == _key) ? _key : null, isExpanded: true, itemHeight: null, decoration: const InputDecoration(labelText: 'Pour quel point'),
          items: [const DropdownMenuItem(child: Text('Aucun en particulier')), for (final r in widget.home.rows) DropdownMenuItem(value: r.key, child: Text(r.label))],
          onChanged: (v) => _key = v,
        ),
        const SizedBox(height: Space.m),
        AmountField(key: const Key('work-cost'), controller: _cost, label: 'Prix, si connu', help: 'Devis ou prix lu. Vide si vous ne savez pas.'),
        SwitchListTile(
          key: const Key('work-ask'), contentPadding: EdgeInsets.zero, value: _ask, onChanged: (v) => setState(() => _ask = v), title: const Text('Demander l’accord du bailleur'),
          subtitle: const Text('Ajoute ces travaux aux questions, avec les mots écrits ci-dessus.'),
        ),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () {
          if (_t(_label) == null) return setState(() => error = 'Dites quels travaux.');
          if (_t(_cost) != null && centsIn(_cost) == null) return setState(() => error = 'Écrivez un prix en chiffres.');
          run(() => saveHome(ref, context, widget.home, {'op': 'work', 'id': _id, 'label': _t(_label), 'key': _key, 'costCents': centsIn(_cost), 'ask': _ask}));
        }),
        if (widget.work != null) TextButton(key: const Key('work-remove'), onPressed: busy ? null : () => run(() => saveHome(ref, context, widget.home, {'op': 'removeWork', 'id': _id})), child: const Text('Retirer ces travaux')),
      ]);
}

/// Un point : ce que l'on sait et d'où, une information à ajouter, les travaux envisagés.
class HomeRowSheet extends ConsumerStatefulWidget {
  final String homeId, rowKey;
  const HomeRowSheet({super.key, required this.homeId, required this.rowKey});
  @override
  ConsumerState<HomeRowSheet> createState() => _HomeRowSheetState();
}

class _HomeRowSheetState extends ConsumerState<HomeRowSheet> with SheetSaving {
  final _n = TextEditingController(), _by = TextEditingController(), _note = TextEditingController();
  bool _adding = false;
  String _unit = 'cm', _source = 'phone';
  String? _value;
  @override
  void dispose() {
    for (final c in [_n, _by, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _change(Home h, Json change) => run(() => saveHome(ref, context, h, change), close: false);

  Future<void> _add(Home h, HomeRow r) async {
    final n = r.measure ? numberIn(_n) : null;
    if (r.measure ? n == null : _value == null) return setState(() => error = r.measure ? 'Écrivez la mesure donnée.' : 'Choisissez la réponse donnée.');
    final ok = await run(() => saveHome(ref, context, h, {'op': 'addFact', 'fact': {'key': r.key, 'value': r.measure ? {'value': n, 'unit': _unit} : _value, 'source': _source, 'by': _t(_by), 'note': _t(_note)}}), close: false);
    if (ok && mounted) setState(() => _adding = false);
  }

  @override
  Widget build(BuildContext context) {
    final h = ref.watch(listingProvider(widget.homeId)).value, r = h?.row(widget.rowKey);
    if (h == null || r == null) return const Text('Ce critère n’existe plus.');
    if (_adding) return _form(h, r);
    final p = context.palette, facts = h.facts.where((f) => f.key == r.key).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (r.wantText != null) Text('Votre repère : ${r.wantText!.toLowerCase()}'),
      if (facts.isEmpty) Text('Aucune information pour l’instant.', style: TextStyle(color: p.muted)),
      if (r.why != null) Text(r.why!, style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: Space.s),
      for (final f in facts)
        Column(key: Key('fact-${f.id}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
          MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(f.text, style: TextStyle(fontWeight: FontWeight.w700, color: f.aside ? p.muted : null)),
              Text([f.sourceText, ?f.by, f.dayText].join(', '), style: TextStyle(color: p.muted)),
              if (f.note != null) Text(f.note!),
              if (f.aside) const Text('Mise de côté : elle ne compte pas.') else if (f.old) Text('Plus de six mois', style: TextStyle(color: p.declared)),
            ]),
          ),
          Wrap(spacing: Space.s, children: [
            TextButton(onPressed: busy ? null : () => _change(h, {'op': 'aside', 'factId': f.id, 'aside': !f.aside}), child: Text(f.aside ? 'Reprendre' : 'Écarter', semanticsLabel: '${f.aside ? 'Reprendre' : 'Écarter'} : ${f.text}, ${f.sourceText}')),
            TextButton(onPressed: busy ? null : () => _change(h, {'op': 'removeFact', 'factId': f.id}), child: Text('Effacer', semanticsLabel: 'Effacer : ${f.text}, ${f.sourceText}')),
          ]),
        ]),
      if (r.remark != null) ...[
        Text('Votre note de visite : ${r.remark}'),
        Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed: busy ? null : () => _change(h, {'op': 'remark', 'key': r.key, 'text': null}), child: const Text('Effacer cette note'))),
      ],
      const SizedBox(height: Space.s),
      PrimaryAction(key: const Key('fact-add'), label: 'Ajouter une information', icon: Icons.add_rounded, onPressed: busy ? null : () => setState(() {
        _adding = true;
        _value = null;
        error = null;
        for (final c in [_n, _by, _note]) {
          c.clear();
        }
      })),
      const SizedBox(height: Space.s),
      OutlinedButton(
        onPressed: busy ? null : () async {
          await showAppSheet<void>(context, title: 'Travaux envisagés', form: true, builder: (_) => WorkSheet(home: h, work: null, about: r.key));
        },
        child: const Text('Envisager des travaux'),
      ),
      if (error != null) Semantics(liveRegion: true, child: Text(error!, key: const Key('sheet-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
    ]);
  }

  Widget _form(Home h, HomeRow r) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (r.measure) MeasureInput(controller: _n, unit: _unit, onUnit: (u) => setState(() => _unit = u)) else SegmentChoice<String?>(options: const [('yes', 'Oui'), ('no', 'Non')], selected: _value, onChanged: (v) => setState(() => _value = v)),
        const SizedBox(height: Space.m),
        DropdownButtonFormField<String>(
          key: const Key('fact-source'), initialValue: _source, isExpanded: true, itemHeight: null, decoration: const InputDecoration(labelText: 'Source'),
          items: [for (final (k, name) in homeSources) DropdownMenuItem(value: k, child: Text(name))],
          onChanged: (v) => setState(() => _source = v!),
        ),
        MoreContent(always: true, about: 'qui l’a dit, note', children: [
          TextField(key: const Key('fact-by'), controller: _by, maxLength: 80, decoration: const InputDecoration(labelText: 'Qui l’a dit', counterText: '')),
          const SizedBox(height: Space.s),
          TextField(key: const Key('fact-note'), controller: _note, maxLength: 300, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'Note')),
        ]),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () => _add(h, r)),
        const SizedBox(height: Space.s),
        OutlinedButton(onPressed: busy ? null : () => setState(() => _adding = false), child: const Text('Revenir')),
      ]);
}
