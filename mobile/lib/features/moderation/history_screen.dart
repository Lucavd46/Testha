import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'together_decision_screen.dart';
import 'widgets.dart';

const _filters = {'all': 'Tout', 'active': 'Mesures en cours', 'measures': 'Mesures', 'dismissals': 'Classements', 'appeals': 'Réexamens', 'lifts': 'Levées'};

/// Décisions Together, de la plus récente à la plus ancienne. Personne n'est nommé.
class ModerationHistoryScreen extends ConsumerStatefulWidget {
  final String filter;
  const ModerationHistoryScreen({super.key, this.filter = 'all'});
  @override
  ConsumerState<ModerationHistoryScreen> createState() => _ModerationHistoryScreenState();
}

class _ModerationHistoryScreenState extends ConsumerState<ModerationHistoryScreen> {
  late String _filter = _filters.containsKey(widget.filter) ? widget.filter : 'all';
  final _items = <Map<String, dynamic>>[];
  String? _next;
  ApiException? _error;
  bool _loading = false;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// [more] ajoute la page suivante ; sinon la liste repart du début. Une réponse dépassée est ignorée.
  Future<void> _load({bool more = false}) async {
    final run = ++_run;
    setState(() {
      _loading = true;
      _error = null;
      if (!more) _items.clear();
    });
    try {
      final page = await ref.read(repositoryProvider).moderationHistory(_filter, before: more ? _next : null);
      if (!mounted || run != _run) return;
      setState(() { _items.addAll(page.items); _next = page.next; });
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _error = ApiException.from(e);
        if (_error!.status == 403) _items.clear();
      });
    }
    setState(() => _loading = false);
  }

  Future<void> _lift(Map<String, dynamic> it) async {
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => LiftSanctionScreen(measure: it)));
    if (done != true || !mounted) return;
    showMessage(context, 'Mesure levée');
    await _load();
  }

  Widget _card(Map<String, dynamic> it, int number) {
    final alias = it['alias'] ?? 'pseudo non conservé';
    final (String title, String text) = switch (it['type']) {
      'DISMISSAL' => ('Signalement classé', ''),
      'APPEAL' => (it['outcome'] == 'OVERTURNED' ? 'Réexamen : mesure annulée' : 'Réexamen : mesure maintenue', 'Réponse envoyée'),
      'LIFT' => ('Mesure levée avant la fin', 'Motif envoyé'),
      _ => (kindOf(it), 'Explication envoyée'),
    };
    return GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
      Text('Personne concernée : $alias'),
      if (it['type'] == 'APPEAL' || it['type'] == 'LIFT') Text('Mesure : ${kindOf(it)}'),
      Text('Motif : ${reasonOf(it)}'),
      Text('Le ${moderationDate(it['at'])}, par ${authorOf(it['author'])}.'),
      if (it['type'] == 'MEASURE') Text(stateOf(it)),
      const SizedBox(height: Space.s),
      Fact(text, it['text']),
      Fact('Note interne', it['note']),
      if (it['appealOpen'] == true) const Text('Un réexamen est demandé. Répondez-y pour annuler cette mesure.'),
      if (it['canLift'] == true) FilledButton.icon(onPressed: () => _lift(it), icon: const Icon(Icons.lock_open_rounded), label: actionLabel('Lever la mesure', '${kindOf(it)}, $alias, numéro $number')),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('Décisions'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh_rounded)),
      ]),
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl),
        itemCount: _items.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(padding: const EdgeInsets.only(bottom: Space.m), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_filter == 'active' ? 'Mesures qui limitent un accès aujourd’hui.' : 'Décisions des douze derniers mois.'),
              const SizedBox(height: Space.s),
              Wrap(spacing: Space.s, runSpacing: Space.s, children: [
                for (final e in _filters.entries) ChoiceChip(
                  label: Text(e.value), selected: _filter == e.key,
                  labelStyle: TextStyle(color: _filter == e.key ? p.onPrimary : p.onSurface),
                  onSelected: (_) {
                    if (_filter == e.key) return;
                    _filter = e.key;
                    _load();
                  },
                ),
              ]),
            ]));
          }
          if (i <= _items.length) return Padding(padding: const EdgeInsets.only(bottom: Space.s), child: _card(_items[i - 1], i));
          if (_loading) return const Center(child: Padding(padding: EdgeInsets.all(Space.l), child: CircularProgressIndicator(semanticsLabel: 'Chargement des décisions')));
          if (_error != null) return ErrorPanel(message: _error!.message, onRetry: () => _load(more: _items.isNotEmpty));
          if (_items.isEmpty) return const EmptyState(icon: Icons.history_rounded, title: 'Aucune décision', body: 'Rien ne correspond à ce choix.');
          if (_next == null) return Text('Fin de la liste.', textAlign: TextAlign.center, style: TextStyle(color: p.muted));
          return OutlinedButton.icon(onPressed: () => _load(more: true), icon: const Icon(Icons.expand_more_rounded), label: const Text('Voir plus de décisions'));
        },
      ),
    );
  }
}
