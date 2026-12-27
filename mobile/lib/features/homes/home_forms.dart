import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/homes.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../accesses/door_screens.dart' show DateRow;
import '../equipment/equipment_screens.dart' show leaveTo, numberIn;
import '../profile/needs_consent.dart';
import '../rooms/room_sheets.dart' show MeasureInput, MeasureSheet, SheetSaveBar, SheetSaving;
import '../together/chat_pane.dart' show newTogetherClientId;
import 'home_sheets.dart';
import 'home_store.dart';

/// Texte partagé depuis une autre application, en attente d'être relu. Jamais enregistré ici.
class SharedAd extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? text) => state = text;
  String? take() {
    final t = state;
    state = null;
    return t;
  }
}

final sharedAdProvider = NotifierProvider<SharedAd, String?>(SharedAd.new);

/// Ajouter un logement (annonce collée ou saisie), ou corriger le prix, l'étage et la date.
class HomeFormScreen extends ConsumerWidget {
  final String? id;
  const HomeFormScreen({super.key, this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (id == null) return const _Form(home: null);
    final v = ref.watch(listingProvider(id!));
    if (v.value case final h?) return _Form(home: h);
    return Scaffold(appBar: AppBar(title: const BarTitle('Prix, étage et date')), body: AsyncView<Home>(value: v, onRetry: () => ref.invalidate(listingProvider(id!)), builder: (_) => const SizedBox.shrink()));
  }
}

class _Form extends ConsumerStatefulWidget {
  final Home? home;
  const _Form({required this.home});
  @override
  ConsumerState<_Form> createState() => _FormState();
}

const _charges = [('known', 'Je connais'), ('included', 'Comprises'), ('unknown', 'Je ne sais pas')];

class _FormState extends ConsumerState<_Form> {
  final _clientId = newTogetherClientId();
  late final Home? _h = widget.home;
  late final _name = TextEditingController(text: _h?.name), _area = TextEditingController(text: _h?.area), _floor = TextEditingController(text: _h?.floor?.toString()), _ad = TextEditingController(text: _h == null ? ref.read(sharedAdProvider) : null);
  late final _rent = TextEditingController(text: eurosField(_h?.rentCents)), _deposit = TextEditingController(text: eurosField(_h?.depositCents));
  late final _chargesAmount = TextEditingController(text: (_h?.chargesCents ?? 0) == 0 ? '' : eurosField(_h!.chargesCents));
  late String _how = _h == null || _h.chargesCents == null ? 'unknown' : _h.chargesCents == 0 ? 'included' : 'known';
  late String? _from = _h?.availableFrom;
  /// null : annonce pas encore lue.
  List<AdFound>? _found;
  /// Accès dits par l'annonce, confirmés un par un.
  final _facts = <String, String>{};
  final _used = <String>{};
  bool _busy = false, _reading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_h == null && _ad.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(sharedAdProvider.notifier).take();
      });
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _area, _floor, _ad, _rent, _deposit, _chargesAmount]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _read() async {
    if (_ad.text.trim().isEmpty) return setState(() => _error = 'Collez d’abord le texte de l’annonce.');
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final found = await ref.read(repositoryProvider).readAd(_ad.text.trim());
      if (mounted) {
        setState(() {
          _found = found;
          _used.clear();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  void _use(AdFound f) => setState(() {
        _used.add(f.field);
        switch (f.field) {
          case 'rent':
            _rent.text = eurosField(f.value as int);
          case 'charges':
            _how = f.value == 0 ? 'included' : 'known';
            _chargesAmount.text = f.value == 0 ? '' : eurosField(f.value as int);
          case 'deposit':
            _deposit.text = eurosField(f.value as int);
          case 'floor':
            _floor.text = '${f.value}';
          case 'available':
            _from = f.value as String;
          default:
            _facts[f.field] = f.value as String;
        }
      });

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Donnez un nom à ce logement.');
    for (final (c, what) in [(_rent, 'Le loyer'), (_deposit, 'Le dépôt de garantie'), if (_how == 'known') (_chargesAmount, 'Le montant des charges')]) {
      if (c.text.trim().isNotEmpty && centsIn(c) == null) return setState(() => _error = '$what s’écrit en chiffres.');
    }
    if (_how == 'known' && centsIn(_chargesAmount) == null) return setState(() => _error = 'Écrivez le montant des charges, ou choisissez « Je ne sais pas ».');
    final info = {
      'rentCents': centsIn(_rent), 'chargesCents': switch (_how) { 'known' => centsIn(_chargesAmount), 'included' => 0, _ => null }, 'depositCents': centsIn(_deposit),
      'availableFrom': _from, 'floor': int.tryParse(_floor.text.trim()), 'area': _area.text.trim().isEmpty ? null : _area.text.trim(),
    };
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    if (_h != null) {
      error = await saveHome(ref, context, _h, {'op': 'info', 'name': _name.text.trim(), 'info': info});
      if (mounted && error == null) return leaveTo(context, '/homes/${_h.id}');
    } else {
      try {
        if (!await ensureNeedsConsent(context, ref)) {
          error = 'Rien n’est enregistré sans votre accord.';
        } else {
          final id = await ref.read(repositoryProvider).createHome({
            'clientId': _clientId, 'name': _name.text.trim(), 'ad': _ad.text.trim().isEmpty ? null : _ad.text.trim(), 'info': info,
            'adFacts': [for (final e in _facts.entries) {'key': e.key, 'value': e.value}],
          });
          if (!mounted) return;
          ref.invalidate(homesProvider);
          return context.pushReplacement('/homes/$id');
        }
      } catch (e) {
        error = ApiException.from(e).message;
      }
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: BarTitle(_h == null ? 'Ajouter un logement' : 'Prix, étage et date')),
      bottomNavigationBar: BottomActionBar(children: [
        if (_error != null) Semantics(liveRegion: true, child: Text(_error!, key: const Key('home-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
        PrimaryAction(key: const Key('home-save'), label: 'Enregistrer', busy: _busy, onPressed: _save),
      ]),
      body: UnsavedGuard(
        value: () => [for (final c in [_name, _area, _floor, _ad, _rent, _deposit, _chargesAmount]) c.text, _how, _from, '$_facts'].join('|'),
        child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          if (_h == null) ...[
            TextField(
              key: const Key('home-ad'), controller: _ad, maxLength: 8000, minLines: 3, maxLines: 8,
              decoration: const InputDecoration(labelText: 'Texte de l’annonce', helperText: 'Facultatif. Collez le texte. L’app n’ouvre jamais les liens qu’il contient.', helperMaxLines: 8),
            ),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(key: const Key('ad-read'), onPressed: _reading ? null : _read, icon: const Icon(Icons.manage_search_rounded), label: Text(_reading ? 'Lecture en cours' : 'Proposer les informations lues')),
            if (_found case final found?) ...[
              const SizedBox(height: Space.s),
              Semantics(liveRegion: true, child: Text(found.isEmpty ? 'Rien n’a été reconnu : complétez à la main.' : 'Vérifiez chaque ligne, puis appuyez pour l’utiliser.')),
              for (final f in found)
                ListRow(
                  key: Key('found-${f.field}'),
                  onTap: _used.contains(f.field) ? null : () => _use(f),
                  child: Row(children: [
                    Icon(_used.contains(f.field) ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded, color: p.primary),
                    const SizedBox(width: Space.m),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${_fields[f.field]} : ${f.text}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('Lu dans : « ${f.excerpt} »', style: TextStyle(color: p.muted)),
                        if (_used.contains(f.field)) const Text('Utilisé'),
                      ]),
                    ),
                  ]),
                ),
            ],
            const SizedBox(height: Space.m),
          ],
          TextField(key: const Key('home-name'), controller: _name, maxLength: 80, decoration: const InputDecoration(labelText: 'Nom', helperText: 'Pour vous y retrouver : rue, quartier, agence…', helperMaxLines: 8)),
          const SizedBox(height: Space.s),
          TextField(controller: _area, maxLength: 120, decoration: const InputDecoration(labelText: 'Quartier ou ville')),
          const SizedBox(height: Space.s),
          AmountField(key: const Key('home-rent'), controller: _rent, label: 'Loyer par mois', help: 'Sans les charges, si elles sont à part.'),
          const SizedBox(height: Space.m),
          const Text('Charges'),
          const SizedBox(height: Space.xs),
          SegmentChoice<String>(options: _charges, selected: _how, onChanged: (v) => setState(() => _how = v)),
          if (_how == 'known') ...[const SizedBox(height: Space.m), AmountField(key: const Key('home-charges'), controller: _chargesAmount, label: 'Charges par mois')],
          const SizedBox(height: Space.m),
          AmountField(key: const Key('home-deposit'), controller: _deposit, label: 'Dépôt de garantie'),
          const SizedBox(height: Space.m),
          TextField(
            key: const Key('home-floor'), controller: _floor, keyboardType: const TextInputType.numberWithOptions(signed: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[-\d]')), LengthLimitingTextInputFormatter(3)],
            decoration: const InputDecoration(labelText: 'Étage', helperText: '0 pour le rez-de-chaussée. Vide si vous ne savez pas.', helperMaxLines: 8),
          ),
          const SizedBox(height: Space.s),
          DateRow(label: 'Libre à partir du', none: 'Je ne sais pas', value: _from, onChanged: (v) => setState(() => _from = v)),
        ]),
      ),
    );
  }
}

const _fields = {'rent': 'Loyer', 'charges': 'Charges', 'deposit': 'Dépôt de garantie', 'floor': 'Étage', 'available': 'Disponibilité', 'lift': 'Ascenseur', 'shower': 'Douche', 'street_path': 'Accès'};

// ─── Critères ────────────────────────────────────────────────────

const _levels = [('must', 'Indispensable'), ('wish', 'Souhaité'), ('ignored', 'Ignoré')];

/// Budget, date, destinations et critères, communs à tous les logements.
class HomeSearchScreen extends ConsumerWidget {
  const HomeSearchScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const BarTitle('Mes critères')),
        body: AsyncView<HomeSearch>(value: ref.watch(homeSearchProvider), onRetry: () => ref.invalidate(homeSearchProvider), builder: (s) => _body(context, ref, s)),
      );

  Widget _body(BuildContext context, WidgetRef ref, HomeSearch s) {
    final p = context.palette;
    Future<void> sheet(String title, Widget child) => showAppSheet<void>(context, title: title, form: true, builder: (_) => child);
    Widget row(HomeCriterion c) => ListRow(
          key: Key('criterion-${c.key}'),
          onTap: () => sheet(c.label, _CriterionSheet(criterion: c)),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text([_levels.firstWhere((l) => l.$1 == c.level).$2, if (c.want != null) '${c.kind == 'min' ? 'au moins' : 'au plus'} ${_cm(c.want!)}', if (c.measure && c.want == null) 'mesure à choisir'].join(', '), style: TextStyle(color: c.level == 'must' ? p.primary : p.muted)),
              ]),
            ),
            Icon(Icons.edit_rounded, size: 20, color: p.muted),
          ]),
        );
    Widget card(List<Widget> rows) => GlassCard(
          padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (n, r) in rows.indexed) ...[if (n > 0) const Divider(height: 1), r]]),
        );
    Widget edit(String key, String label, String value, VoidCallback onTap) => ListRow(
          key: Key(key), onTap: onTap,
          child: Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: TextStyle(color: p.muted)), Text(value, style: const TextStyle(fontWeight: FontWeight.w700))])), Icon(Icons.edit_rounded, size: 20, color: p.muted)]),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Text('Un indispensable non respecté bloque un logement, quel que soit son prix. Ces choix valent pour tous vos logements et restent privés.', style: TextStyle(color: p.muted)),
      const SectionHeader('Budget et date'),
      card([
        edit('search-budget', 'Budget par mois', s.budgetText == null ? 'Aucun maximum' : '${eurosText(s.maxCents!)} au plus, ${s.budgetMust ? 'indispensable' : 'souhaité'}', () => sheet('Budget par mois', _BudgetSheet(search: s))),
        DateRow(label: 'Date souhaitée', none: 'Aucune', value: s.moveIn, onChanged: (d) async {
          final e = await saveSearch(ref, context, s, {'op': 'moveIn', 'day': d});
          if (e != null && context.mounted) showMessage(context, e);
        }),
      ]),
      const SectionHeader('Mes destinations'),
      if (s.destinations.isEmpty) const Text('Un lieu où vous allez souvent. Son nom ne part jamais avec les questions au bailleur.'),
      if (s.destinations.isNotEmpty)
        card([
          for (final d in s.destinations)
            edit('destination-${d.id}', [d.must ? 'Indispensable' : 'Souhaité', if (d.maxMinutes != null) '${d.maxMinutes} min au plus'].join(', '), d.label, () => sheet('Modifier la destination', _DestinationSheet(destination: d))),
        ]),
      OutlinedButton.icon(key: const Key('destination-add'), onPressed: () => sheet('Ajouter une destination', const _DestinationSheet(destination: null)), icon: const Icon(Icons.add_rounded), label: const Text('Ajouter une destination')),
      const SectionHeader('Accès au bâtiment'),
      card([for (final c in s.criteria.where((c) => c.group == 'building')) row(c)]),
      const SectionHeader('Dans le logement'),
      card([for (final c in s.criteria.where((c) => c.group == 'home')) row(c)]),
      const SizedBox(height: Space.s),
      card([
        edit('search-margin', 'Marge ajoutée à vos largeurs', s.marginMm == 0 ? 'Aucune' : s.marginText, () => sheet('Ma marge', MeasureSheet(hint: 'Espace en plus que vous voulez garder, au total, au-delà de vos largeurs minimales.', mm: s.marginMm, onSave: (v) => saveSearch(ref, context, s, {'op': 'margin', 'value': v})))),
      ]),
      const SizedBox(height: Space.s),
      OutlinedButton.icon(key: const Key('criterion-add'), onPressed: () => sheet('Ajouter un critère', const _NewCriterionSheet()), icon: const Icon(Icons.playlist_add_rounded), label: const Text('Ajouter un critère')),
    ]);
  }
}

String _cm(int mm) => '${mm % 10 == 0 ? mm ~/ 10 : '${mm / 10}'.replaceAll('.', ',')} cm';

mixin _SearchSaving<T extends ConsumerStatefulWidget> on ConsumerState<T>, SheetSaving<T> {
  Future<void> save(Json change) => run(() async {
        final s = await ref.read(homeSearchProvider.future);
        return mounted ? saveSearch(ref, context, s, change) : null;
      });
}

class _BudgetSheet extends ConsumerStatefulWidget {
  final HomeSearch search;
  const _BudgetSheet({required this.search});
  @override
  ConsumerState<_BudgetSheet> createState() => _BudgetSheetState();
}

class _BudgetSheetState extends ConsumerState<_BudgetSheet> with SheetSaving, _SearchSaving {
  late final _c = TextEditingController(text: eurosField(widget.search.maxCents));
  late bool _must = widget.search.budgetMust;
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AmountField(key: const Key('budget'), controller: _c, label: 'Au plus, par mois', help: 'Charges comprises. Vide : aucun maximum.'),
        SwitchListTile(key: const Key('budget-must'), contentPadding: EdgeInsets.zero, value: _must, onChanged: (v) => setState(() => _must = v), title: const Text('Indispensable'), subtitle: const Text('Un logement plus cher sera bloqué, avec la raison.')),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () {
          if (_c.text.trim().isNotEmpty && centsIn(_c) == null) return setState(() => error = 'Écrivez un montant en chiffres.');
          save({'op': 'budget', 'maxCents': centsIn(_c), 'must': _must});
        }),
      ]);
}

class _DestinationSheet extends ConsumerStatefulWidget {
  final HomeDestination? destination;
  const _DestinationSheet({required this.destination});
  @override
  ConsumerState<_DestinationSheet> createState() => _DestinationSheetState();
}

class _DestinationSheetState extends ConsumerState<_DestinationSheet> with SheetSaving, _SearchSaving {
  late final _d = widget.destination, _id = _d?.id ?? newTogetherClientId();
  late final _label = TextEditingController(text: _d?.label), _max = TextEditingController(text: _d?.maxMinutes?.toString());
  late bool _must = _d?.must ?? false;
  @override
  void dispose() {
    _label.dispose();
    _max.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('destination-label'), controller: _label, maxLength: 60, decoration: const InputDecoration(labelText: 'Lieu')),
        const SizedBox(height: Space.s),
        TextField(key: const Key('destination-max'), controller: _max, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)], decoration: const InputDecoration(labelText: 'Minutes, au plus', helperText: 'Vide : aucune limite.', helperMaxLines: 8)),
        SwitchListTile(key: const Key('destination-must'), contentPadding: EdgeInsets.zero, value: _must, onChanged: (v) => setState(() => _must = v), title: const Text('Indispensable'), subtitle: const Text('Un trajet trop long ou avec des marches bloquera le logement.')),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () {
          if (_label.text.trim().isEmpty) return setState(() => error = 'Donnez un nom à ce lieu.');
          save({'op': 'destination', 'id': _id, 'label': _label.text.trim(), 'maxMinutes': int.tryParse(_max.text), 'must': _must});
        }),
        if (_d != null) TextButton(onPressed: busy ? null : () => save({'op': 'removeDestination', 'id': _id}), child: const Text('Retirer cette destination')),
      ]);
}

class _CriterionSheet extends ConsumerStatefulWidget {
  final HomeCriterion criterion;
  const _CriterionSheet({required this.criterion});
  @override
  ConsumerState<_CriterionSheet> createState() => _CriterionSheetState();
}

class _CriterionSheetState extends ConsumerState<_CriterionSheet> with SheetSaving, _SearchSaving {
  late final HomeCriterion _k = widget.criterion;
  late final _want = TextEditingController(text: _k.want == null ? '' : _cm(_k.want!).replaceAll(' cm', ''));
  late String _level = _k.level;
  String _unit = 'cm';
  @override
  void dispose() {
    _want.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentChoice<String>(options: _levels, selected: _level, onChanged: (v) => setState(() => _level = v)),
        const SizedBox(height: Space.m),
        if (_k.measure) MeasureInput(controller: _want, unit: _unit, onUnit: (u) => setState(() => _unit = u), label: _k.kind == 'min' ? 'Au moins' : 'Au plus'),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () {
          final n = numberIn(_want), blank = _want.text.trim().isEmpty;
          if (_k.measure && !blank && n == null) return setState(() => error = 'Écrivez un nombre.');
          save({'op': 'criterion', 'key': _k.key, 'level': _level, if (_k.measure) 'want': blank ? null : {'value': n, 'unit': _unit}});
        }),
        if (_k.custom) TextButton(onPressed: busy ? null : () => save({'op': 'removeCriterion', 'key': _k.key}), child: const Text('Retirer ce critère')),
      ]);
}

class _NewCriterionSheet extends ConsumerStatefulWidget {
  const _NewCriterionSheet();
  @override
  ConsumerState<_NewCriterionSheet> createState() => _NewCriterionSheetState();
}

class _NewCriterionSheetState extends ConsumerState<_NewCriterionSheet> with SheetSaving, _SearchSaving {
  final _label = TextEditingController(), _want = TextEditingController();
  String _group = 'home', _kind = 'yes', _level = 'wish', _unit = 'cm';
  @override
  void dispose() {
    _label.dispose();
    _want.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('criterion-label'), controller: _label, maxLength: 80, decoration: const InputDecoration(labelText: 'Critère', helperText: 'Ce nom apparaîtra dans les questions au bailleur.', helperMaxLines: 8)),
        const SizedBox(height: Space.s),
        SegmentChoice<String>(options: const [('home', 'Dans le logement'), ('building', 'Bâtiment')], selected: _group, onChanged: (v) => setState(() => _group = v)),
        const SizedBox(height: Space.s),
        SegmentChoice<String>(options: const [('yes', 'Oui ou non'), ('min', 'Au moins'), ('max', 'Au plus')], selected: _kind, onChanged: (v) => setState(() => _kind = v)),
        const SizedBox(height: Space.s),
        SegmentChoice<String>(options: const [('must', 'Indispensable'), ('wish', 'Souhaité')], selected: _level, onChanged: (v) => setState(() => _level = v)),
        if (_kind != 'yes') ...[const SizedBox(height: Space.m), MeasureInput(controller: _want, unit: _unit, onUnit: (u) => setState(() => _unit = u))],
        SheetSaveBar(error: error, busy: busy, label: 'Ajouter ce critère', onSave: () {
          if (_label.text.trim().isEmpty) return setState(() => error = 'Donnez un nom à ce critère.');
          final n = numberIn(_want);
          save({'op': 'addCriterion', 'label': _label.text.trim(), 'group': _group, 'kind': _kind, 'level': _level, 'want': _kind == 'yes' || n == null ? null : {'value': n, 'unit': _unit}});
        }),
      ]);
}
