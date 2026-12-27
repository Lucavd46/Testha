import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/costs.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../rooms/room_sheets.dart' show SheetSaveBar, SheetSaving;
import '../together/chat_pane.dart' show newTogetherClientId;
import 'cost_sheets.dart';
import 'costs_screens.dart' show SharesList, audienceText;
import 'costs_store.dart';

/// Noter ou corriger une dépense. Les parts sont calculées par le serveur et montrées avant l'enregistrement.
class CostFormScreen extends ConsumerWidget {
  final CostKey at;
  final String? id;
  const CostFormScreen({super.key, required this.at, this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void retry() => ref.invalidate(costsProvider(at));
    return Scaffold(
      appBar: AppBar(title: BarTitle(id == null ? 'Nouvelle dépense' : 'Corriger la dépense')),
      body: AsyncView<OutingCosts>(value: ref.watch(costsProvider(at)), onRetry: retry, builder: (c) {
        final old = id == null ? null : c.expense(id!);
        if (!c.sees || !c.started || (id != null && old == null)) return ErrorPanel.from(ApiException(404, 'not_found', 'Cette dépense n’est pas dans vos comptes.'), onRetry: retry);
        return _Form(at: at, costs: c, old: old);
      }),
    );
  }
}

enum _Part { pays, exempt, none }

class _Form extends ConsumerStatefulWidget {
  final CostKey at;
  /// Relus après un refus : une personne ajoutée entre-temps apparaît, la saisie reste.
  final OutingCosts costs;
  final CostExpense? old;
  const _Form({required this.at, required this.costs, required this.old});
  @override
  ConsumerState<_Form> createState() => _FormState();
}

class _FormState extends ConsumerState<_Form> {
  late final CostRevision? _was = widget.old?.current;
  /// Un seul identifiant pour toute la saisie : réessayer après une coupure ne crée pas de doublon.
  late final String _id = widget.old?.id ?? newTogetherClientId();
  late final _label = TextEditingController(text: _was?.label), _amount = TextEditingController(text: centsField(_was?.cents)), _origin = TextEditingController(text: centsField(_was?.originalCents));
  late String _kind = _was?.kind ?? 'actual', _mode = _was?.mode ?? 'equal', _currency = _was?.currency ?? 'EUR';
  late String? _originCurrency = _was?.originalCurrency;
  late String? _payer = _was == null ? widget.costs.meId : _was.payerId;
  late final Map<String, _Part> _parts = {
    for (final p in widget.costs.people)
      if (_was?.shares.where((s) => s.personId == p.id).firstOrNull case final s?) p.id: s.exempt ? _Part.exempt : _Part.pays
      else p.id: _was != null || p.out || p.gone ? _Part.none : _Part.pays,
  };
  late final Map<String, TextEditingController> _own = {
    for (final p in widget.costs.people) p.id: TextEditingController(text: _was?.mode == 'custom' ? centsField(_was!.shares.where((s) => s.personId == p.id && !s.exempt).firstOrNull?.cents) : ''),
  };
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_label, _amount, _origin, ..._own.values]) {
      c.dispose();
    }
    super.dispose();
  }

  List<CostPerson> get _people => [for (final p in widget.costs.people) if (!(p.out || p.gone) || (_was?.shares.any((s) => s.personId == p.id) ?? false)) p];
  _Part _part(String id) => _parts[id] ?? _Part.none;
  TextEditingController _field(String id) => _own[id] ??= TextEditingController();

  /// Ce qui manque avant de demander le calcul, ou la dépense à envoyer.
  (String?, Json) _read() {
    final cents = centsOf(_amount.text), origin = centsOf(_origin.text);
    if (_label.text.trim().isEmpty) return ('Écrivez de quoi il s’agit.', const {});
    if (cents == null || cents == 0) return (badAmount, const {});
    if (_kind == 'actual' && _payer == null) return ('Indiquez qui a payé.', const {});
    if (_originCurrency != null && (origin == null || origin == 0)) return ('Écrivez le montant payé dans l’autre devise, ou retirez cette devise.', const {});
    if (_mode == 'custom') {
      for (final p in _people) {
        if (_part(p.id) == _Part.pays && centsOf(_field(p.id).text) == null) return ('Écrivez la part de ${p.me ? 'vous-même' : p.name}. Zéro est possible.', const {});
      }
    }
    return (null, {
      'kind': _kind, 'label': _label.text.trim(), 'cents': cents, 'currency': _currency, 'mode': _mode, 'payerId': _kind == 'actual' ? _payer : null,
      'original': _originCurrency == null ? null : {'cents': origin, 'currency': _originCurrency},
      'shares': [
        for (final p in _people)
          if (_part(p.id) != _Part.none) {'personId': p.id, 'exempt': _part(p.id) == _Part.exempt, if (_mode == 'custom' && _part(p.id) == _Part.pays) 'cents': centsOf(_field(p.id).text)},
      ],
    });
  }

  Future<void> _check() async {
    final (missing, expense) = _read();
    setState(() => _error = missing);
    if (missing != null || _busy) return;
    setState(() => _busy = true);
    CostPreview? v;
    try {
      v = await ref.read(repositoryProvider).previewOutingCost(widget.at.g, widget.at.o, expense, widget.old?.id);
    } catch (e) {
      final err = ApiException.from(e);
      if (err.status == 409) ref.invalidate(costsProvider(widget.at));
      if (mounted) setState(() => _error = err.message);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (v == null) return;
    final ok = await showAppSheet<bool>(context, title: 'Avant d’enregistrer', form: true, builder: (_) => _PreviewSheet(
          preview: v!, planned: _kind == 'planned', correcting: widget.old != null,
          save: (reason) => changeCosts(ref, widget.at, widget.old == null ? {'op': 'expense', 'id': _id, 'expense': expense} : {'op': 'correct', 'id': _id, 'n': _was!.n, 'expense': expense, 'reason': reason}),
        ));
    if (ok != true || !mounted) return;
    showDone(context, widget.old == null ? 'Dépense notée' : 'Correction notée');
    context.canPop() ? context.pop() : context.go(costsPath(widget.at));
  }

  Future<void> _choosePayer() async {
    final id = await showActionSheet<String>(context, title: 'Qui a payé ?', actions: [
      for (final p in widget.costs.people) if (!p.guest && !p.gone) (Icons.person_rounded, p.me ? 'Vous' : p.name, null, p.id),
    ]);
    if (id != null && mounted) setState(() => _payer = id);
  }

  Future<void> _choosePart(CostPerson p) async {
    final v = await showActionSheet<_Part>(context, title: p.me ? 'Vous' : p.name, actions: const [
      (Icons.check_circle_rounded, 'Participe', 'Paie une part.', _Part.pays),
      (Icons.volunteer_activism_rounded, 'Exonérer', 'Présent, sans rien payer. Sa part est répartie entre les autres.', _Part.exempt),
      (Icons.remove_circle_outline_rounded, 'Pas concerné par cette dépense', null, _Part.none),
    ]);
    if (v != null && mounted) setState(() => _parts[p.id] = v);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final payer = widget.costs.people.where((x) => x.id == _payer).firstOrNull;
    return UnsavedGuard(
      value: _text,
      child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        SegmentChoice<String>(options: const [('actual', 'Déjà payée'), ('planned', 'Prévue')], selected: _kind, onChanged: (v) => setState(() => _kind = v)),
        const SizedBox(height: Space.m),
        TextField(key: const Key('cost-label'), controller: _label, maxLength: 100, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Pour quoi', hintText: 'Ex. Billets')),
        MoneyField(key: const Key('cost-amount'), controller: _amount, label: 'Montant total', currency: _currency, help: 'Réduction déjà enlevée. Un montant en trop ou en moins ? Notez ce qui a vraiment été payé.'),
        CurrencyRow(key: const Key('cost-currency'), value: _currency, onChanged: (v) => setState(() {
          _currency = v;
          if (_originCurrency == v) _originCurrency = null;
        })),
        if (_kind == 'actual') AnswerRow(key: const Key('cost-payer'), icon: Icons.person_rounded, label: 'Payée par', value: payer == null ? 'À choisir' : payer.me ? 'Vous' : payer.name, onTap: _choosePayer),
        const SectionHeader('Répartition'),
        SegmentChoice<String>(options: const [('equal', 'Parts égales'), ('custom', 'Montants choisis')], selected: _mode, onChanged: (v) => setState(() => _mode = v)),
        const SizedBox(height: Space.s),
        for (final x in _people) ...[
          AnswerRow(
            key: Key('part-${x.name}'), icon: switch (_part(x.id)) { _Part.pays => Icons.check_circle_rounded, _Part.exempt => Icons.volunteer_activism_rounded, _Part.none => Icons.remove_circle_outline_rounded },
            label: x.me ? 'Vous' : x.guest ? '${x.name}, à la charge de ${x.sponsor}' : x.name, value: switch (_part(x.id)) { _Part.pays => 'Participe', _Part.exempt => 'Exonéré·e', _Part.none => 'Pas concerné·e' },
            onTap: () => _choosePart(x),
          ),
          if (_mode == 'custom' && _part(x.id) == _Part.pays) Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: MoneyField(key: Key('share-${x.name}'), controller: _field(x.id), label: x.me ? 'Votre part' : 'Part de ${x.name}', currency: _currency),
          ),
        ],
        MoreContent(always: true, about: 'payé dans une autre devise', children: [
          Text('Notez d’abord ci-dessus le montant débité dans la devise des comptes, puis ici ce qui a été payé sur place. UNLIMITED ne convertit rien.', style: TextStyle(color: p.muted)),
          if (_originCurrency == null)
            TextButton(key: const Key('origin-add'), onPressed: () => setState(() => _originCurrency = _currency == 'EUR' ? 'CHF' : 'EUR'), child: const Text('Ajouter le montant d’origine'))
          else ...[
            const SizedBox(height: Space.s),
            MoneyField(key: const Key('origin-amount'), controller: _origin, label: 'Montant d’origine', currency: _originCurrency!),
            CurrencyRow(label: 'Devise d’origine', value: _originCurrency!, except: {_currency}, onChanged: (v) => setState(() => _originCurrency = v)),
            TextButton(onPressed: () => setState(() => _originCurrency = null), child: const Text('Retirer le montant d’origine')),
          ],
        ]),
        const SizedBox(height: Space.m),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Semantics(liveRegion: true, child: Text(_error!, key: const Key('cost-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w700)))),
        PrimaryAction(key: const Key('cost-check'), label: 'Voir les parts', busy: _busy, onPressed: _check),
        const SizedBox(height: Space.xs),
        Text('Rien n’est enregistré avant votre validation.', style: TextStyle(color: p.muted)),
      ]),
    );
  }


  String _text() => jsonEncode([_kind, _label.text, _amount.text, _currency, _payer, _mode, _originCurrency, _origin.text, for (final p in _people) [p.id, _part(p.id).name, _field(p.id).text]]);
}

class _PreviewSheet extends StatefulWidget {
  final CostPreview preview;
  final bool planned, correcting;
  final Future<String?> Function(String? reason) save;
  const _PreviewSheet({required this.preview, required this.planned, required this.correcting, required this.save});
  @override
  State<_PreviewSheet> createState() => _PreviewSheetState();
}

class _PreviewSheetState extends State<_PreviewSheet> with SheetSaving {
  final _why = TextEditingController();
  @override
  void dispose() {
    _why.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.preview, p = context.palette;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Total : ${v.totalText}', style: Theme.of(context).textTheme.titleMedium),
      if (widget.planned) const Text('Dépense prévue : elle ne changera aucun solde.'),
      const SizedBox(height: Space.s),
      SharesList(v.shares),
      const SizedBox(height: Space.s),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.visibility_rounded, color: p.primary),
        const SizedBox(width: Space.s),
        Expanded(child: Text(audienceText(v.audience), key: const Key('preview-audience'), style: const TextStyle(fontWeight: FontWeight.w700))),
      ]),
      if (v.approved.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.s), child: Text('Accord à redonner : ${v.approved.join(', ')}. L’accord d’avant reste écrit avec ses montants.')),
      if (widget.correcting) Padding(padding: const EdgeInsets.only(top: Space.m), child: TextField(key: const Key('cost-reason'), controller: _why, maxLength: 200, maxLines: null, decoration: const InputDecoration(labelText: 'Pourquoi corriger ?', helperText: 'Facultatif. L’ancienne version restera lisible.', helperMaxLines: 8))),
      SheetSaveBar(error: error, busy: busy, label: widget.correcting ? 'Enregistrer la correction' : 'Enregistrer la dépense', onSave: () async {
        final nav = Navigator.of(context);
        if (await run(() => widget.save(_why.text.trim().isEmpty ? null : _why.text.trim()), close: false) && mounted) nav.pop(true);
      }),
    ]);
  }
}
