import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/ideas.dart';
import '../../core/api/repository.dart';
import '../../core/api/spontaneous.dart' show spanText;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Montant en euros. Vide veut dire « je ne sais pas », jamais zéro.
class MoneyField extends StatelessWidget {
  final String label;
  final String? hint;
  final TextEditingController controller;
  final VoidCallback onChanged;
  const MoneyField({super.key, required this.label, this.hint, required this.controller, required this.onChanged});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Space.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(7)],
            decoration: InputDecoration(labelText: label, suffixText: '€', errorText: centsOf(controller.text) == -1 ? 'Montant non compris' : null),
            onChanged: (_) => onChanged(),
          ),
          if (hint != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text(hint!, style: TextStyle(color: context.palette.muted))),
        ]),
      );
}

String moneyText(int? cents) => cents == null ? '' : euros(cents).replaceAll(' €', '');

const _lines = [
  ('ticket', 'Billet ou entrée'),
  ('companion', 'Accompagnant·e'),
  ('outbound', 'Trajet aller'),
  ('inbound', 'Trajet retour'),
  ('fees', 'Frais'),
];

/// Prix notés pour une idée. Une ligne laissée vide reprend le prix habituel ou publié, sinon elle reste inconnue.
Future<Map<String, int?>?> askIdeaCosts(BuildContext context, Idea idea) => showAppSheet<Map<String, int?>>(context, title: 'Prix : ${idea.title}', form: true, builder: (_) => _CostsForm(idea));

class _CostsForm extends StatefulWidget {
  final Idea idea;
  const _CostsForm(this.idea);
  @override
  State<_CostsForm> createState() => _CostsFormState();
}

class _CostsFormState extends State<_CostsForm> {
  late final _c = {
    for (final (k, _) in _lines) k: TextEditingController(text: moneyText(widget.idea.budget.lines.where((l) => l.line == k && l.source == 'you').firstOrNull?.cents)),
  };

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _hint(String key) {
    final l = widget.idea.budget.lines.where((l) => l.line == key).firstOrNull;
    if (l == null) return key == 'companion' ? 'Compté seulement avec un·e accompagnant·e.' : null;
    return switch (l.source) { 'usual' => 'Vide : votre prix habituel, ${euros(l.cents!)}.', 'published' => 'Vide : prix publié, ${euros(l.cents!)}.', _ => null };
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Laissez vide si vous ne savez pas. Écrivez 0 si c’est gratuit.', style: TextStyle(color: context.palette.muted)),
        const SizedBox(height: Space.m),
        for (final (k, label) in _lines) MoneyField(key: Key('cost-$k'), label: label, hint: _hint(k), controller: _c[k]!, onChanged: () => setState(() {})),
        PrimaryAction(
          key: const Key('save-costs'), label: 'Enregistrer les prix',
          onPressed: _c.values.any((c) => centsOf(c.text) == -1) ? null : () => Navigator.pop(context, {for (final e in _c.entries) if (centsOf(e.value.text) != null) e.key: centsOf(e.value.text)}),
        ),
      ]);
}

Future<String?> askDismissReason(BuildContext context) =>
    showActionSheet<String>(context, title: 'Pourquoi l’écarter ?', actions: [for (final e in dismissReasons.entries) (Icons.chevron_right_rounded, e.value, null, e.key)]);

/// Budget, durée de trajet acceptée et prix habituels : gardés, chiffrés, modifiables à tout moment.
class IdeaSettingsScreen extends ConsumerStatefulWidget {
  const IdeaSettingsScreen({super.key});
  @override
  ConsumerState<IdeaSettingsScreen> createState() => _IdeaSettingsScreenState();
}

class _IdeaSettingsScreenState extends ConsumerState<IdeaSettingsScreen> {
  static const _fields = [
    ('budget', 'Budget au plus', 'Vide : pas de plafond.'),
    ('reserve', 'Réserve', 'Facultatif : une somme à garder de côté, comptée dans le total.'),
    ('outbound', 'Trajet aller', null),
    ('inbound', 'Trajet retour', 'Souvent plus cher le soir. Vide : inconnu, jamais compté à zéro.'),
    ('companion', 'Accompagnant·e', 'Billet et trajets de la personne qui vous accompagne.'),
    ('fees', 'Frais', 'Réservation, vestiaire. Écrivez 0 s’il n’y en a jamais.'),
  ];
  Map<String, TextEditingController>? _c;
  int? _trip, _quick;
  ApiException? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await ref.read(repositoryProvider).ideaSettings();
      if (!mounted) return;
      setState(() {
        _error = null;
        _trip = s.maxTripMinutes;
        _quick = s.quickMinutes;
        final values = {'budget': s.budgetCents, 'reserve': s.reserveCents, ...s.costs};
        _c = {for (final (k, _, _) in _fields) k: TextEditingController(text: moneyText(values[k]))};
      });
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e));
    }
  }

  @override
  void dispose() {
    for (final c in _c?.values ?? const <TextEditingController>[]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    int? v(String k) => centsOf(_c![k]!.text);
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).saveIdeaSettings(IdeaSettings(
            budgetCents: v('budget'), reserveCents: v('reserve'), maxTripMinutes: _trip, quickMinutes: _quick,
            costs: {for (final k in const ['outbound', 'inbound', 'companion', 'fees']) k: v(k)},
          ));
      if (!mounted) return;
      ref.invalidate(ideaSettingsProvider);
      showDone(context, 'Réglages enregistrés');
      context.canPop() ? context.pop() : context.go('/ideas');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showMessage(context, ApiException.from(e).message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    Widget money(int i) {
      final (k, label, hint) = _fields[i];
      return MoneyField(key: Key('money-$k'), label: label, hint: hint, controller: c![k]!, onChanged: () => setState(() {}));
    }

    return Scaffold(
      appBar: AppBar(title: const BarTitle('Budget et trajet')),
      bottomNavigationBar: c == null ? null : BottomActionBar(children: [PrimaryAction(key: const Key('save-idea-settings'), label: 'Enregistrer', busy: _busy, onPressed: c.values.any((x) => centsOf(x.text) == -1) ? null : _save)]),
      body: _error != null
          ? ErrorPanel.from(_error!, onRetry: _load)
          : c == null
              ? const Skeleton(label: 'Chargement des réglages')
              : ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.xl), children: [
                  money(0),
                  money(1),
                  SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Limiter la durée du trajet'), value: _trip != null, onChanged: (on) => setState(() => _trip = on ? 45 : null)),
                  if (_trip != null) StepperField(label: 'Trajet aller au plus', value: _trip!, min: 5, max: 240, step: 5, format: (v) => '$v min', onChanged: (v) => setState(() => _trip = v)),
                  SwitchListTile(key: const Key('quick-on'), contentPadding: EdgeInsets.zero, title: const Text('Raccourci « J’ai du temps »'), subtitle: const Text('Un bouton sur l’accueil, avec la durée de votre choix.'), value: _quick != null, onChanged: (on) => setState(() => _quick = on ? 120 : null)),
                  if (_quick != null) StepperField(label: 'Durée du raccourci', value: _quick!, min: 30, max: 480, step: 15, format: spanText, onChanged: (v) => setState(() => _quick = v)),
                  const SectionHeader('Mes prix habituels'),
                  for (var i = 2; i < _fields.length; i++) money(i),
                ]),
    );
  }
}

/// Idées écartées : changer la raison, ou reprendre l'idée.
class DismissedIdeasScreen extends ConsumerStatefulWidget {
  const DismissedIdeasScreen({super.key});
  @override
  ConsumerState<DismissedIdeasScreen> createState() => _DismissedIdeasScreenState();
}

class _DismissedIdeasScreenState extends ConsumerState<DismissedIdeasScreen> {
  List<DismissedIdea>? _items;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(repositoryProvider).dismissedIdeas();
      if (mounted) setState(() => (_items = r, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e));
    }
  }

  Future<void> _act(Future<void> Function(Repository r) f, String done) async {
    try {
      await f(ref.read(repositoryProvider));
      if (!mounted) return;
      showDone(context, done);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Idées écartées')),
      body: _error != null
          ? ErrorPanel.from(_error!, onRetry: _load)
          : items == null
              ? const Skeleton(label: 'Chargement des idées écartées')
              : items.isEmpty
                  ? const EmptyState(icon: Icons.inbox_rounded, title: 'Aucune idée écartée', body: 'Une idée que vous écartez apparaît ici. Vous pouvez la reprendre à tout moment.')
                  : ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.xl), children: [
                      for (final i in items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Space.m),
                          child: GlassCard(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(i.title, style: Theme.of(context).textTheme.titleMedium), Text('Raison : ${i.reasonLabel}')])),
                              const SizedBox(height: Space.s),
                              OutlinedButton(
                                onPressed: () async {
                                  final reason = await askDismissReason(context);
                                  if (reason != null) await _act((r) => r.dismissIdea(i.key, i.title, reason), 'Raison modifiée');
                                },
                                child: Text('Changer la raison', semanticsLabel: 'Changer la raison : ${i.title}'),
                              ),
                              TextButton(onPressed: () => _act((r) => r.restoreIdea(i.key), 'Idée reprise'), child: Text('Reprendre cette idée', semanticsLabel: 'Reprendre cette idée : ${i.title}')),
                            ]),
                          ),
                        ),
                    ]),
    );
  }
}
