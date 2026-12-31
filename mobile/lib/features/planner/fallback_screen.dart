import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

const _issues = [
  ('transport', 'Mon transport', 'Bus manqué, taxi annulé, panne…', Icons.directions_bus_rounded),
  ('companion', 'Mon aide ou mon accompagnement', 'La personne n’est pas disponible', Icons.people_alt_rounded),
  ('place', 'Le lieu', 'Fermé, complet ou inaccessible', Icons.place_rounded),
];

/// « Un imprévu ? » : dire ce qui manque, comparer des solutions réelles, en choisir une… ou aucune.
class FallbackScreen extends ConsumerStatefulWidget {
  final String planId;
  const FallbackScreen({super.key, required this.planId});
  @override
  ConsumerState<FallbackScreen> createState() => _FallbackScreenState();
}

class _FallbackScreenState extends ConsumerState<FallbackScreen> {
  final _chosen = <String>{};
  bool _busy = false;
  String? _error;
  PlanFallbacks? _result;

  List<String> get _asked => [for (final (id, _, _, _) in _issues) if (_chosen.contains(id)) id];

  Future<void> _run(Future<void> Function() f) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } catch (e) {
      final err = ApiException.from(e);
      if (mounted) {
        setState(() {
          _error = err.message;
          // La solution n'existe plus : les anciennes propositions ne doivent plus être proposées.
          if (err.code == 'solution_gone') _result = null;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _search() => _run(() async {
        final r = await ref.read(repositoryProvider).planFallbacks(widget.planId, _asked);
        if (mounted) setState(() => _result = r);
      });

  Future<void> _choose(PlanFallback s) => _run(() async {
        final draft = await ref.read(repositoryProvider).applyFallback(widget.planId, _asked, s.id);
        ref.invalidate(plansProvider);
        ref.invalidate(homeProvider);
        if (!mounted) return;
        showMessage(context, 'Brouillon créé. Relisez-le avant de le valider.');
        context.pushReplacement('/plans/${draft.id}');
      });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final r = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('Un imprévu ?')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl),
        children: [
          Text('Dites ce qui ne va pas. On cherche une solution avec les informations déjà connues ; vous choisissez, ou pas.', style: t.bodyLarge?.copyWith(color: p.muted)),
          const SectionHeader('Qu’est-ce qui n’est plus possible ?'),
          GlassCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (final (id, title, hint, icon) in _issues)
                CheckboxListTile(
                  value: _chosen.contains(id),
                  onChanged: _busy
                      ? null
                      : (v) => setState(() {
                            v == true ? _chosen.add(id) : _chosen.remove(id);
                            _result = null;
                            _error = null;
                          }),
                  secondary: Icon(icon, color: p.primary),
                  title: Text(title),
                  subtitle: Text(hint, style: TextStyle(color: p.muted)),
                ),
            ]),
          ),
          const SizedBox(height: Space.m),
          FilledButton.icon(
            onPressed: _busy || _chosen.isEmpty ? null : _search,
            icon: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Icon(Icons.alt_route_rounded),
            label: Text(_busy ? 'Recherche en cours…' : 'Chercher des solutions'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.m),
              child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
            ),
          if (r != null) ...[
            SectionHeader(r.solutions.isEmpty ? 'Aucune solution trouvée' : plural(r.solutions.length, 'solution possible', 'solutions possibles')),
            Semantics(liveRegion: true, child: Text(r.note)),
            if (r.placeGone) const Padding(padding: EdgeInsets.only(top: Space.xs), child: Text('Le lieu de ce plan n’est plus disponible dans UNLIMITED.')),
            for (final e in r.excluded)
              Padding(
                padding: const EdgeInsets.only(top: Space.s),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.shield_rounded, size: 18, color: p.muted),
                  const SizedBox(width: Space.s),
                  Expanded(child: Text(e, style: TextStyle(color: p.muted))),
                ]),
              ),
            const SizedBox(height: Space.m),
            for (final s in r.solutions) Padding(padding: const EdgeInsets.only(bottom: Space.m), child: _SolutionCard(s, onChoose: _busy ? null : () => _choose(s))),
            if (r.solutions.isEmpty) FilledButton(onPressed: () => context.push('/planner'), child: const Text('Préparer une autre sortie')),
            const SizedBox(height: Space.s),
            OutlinedButton(onPressed: () => context.pop(), child: Text(r.solutions.isEmpty ? 'Revenir au plan pour l’annuler' : 'Garder mon plan tel quel')),
          ],
        ],
      ),
    );
  }
}

class _SolutionCard extends StatelessWidget {
  final PlanFallback s;
  final VoidCallback? onChoose;
  const _SolutionCard(this.s, {required this.onChoose});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final icon = switch (s.kind) {
      'transport' || 'departure' => Icons.directions_bus_rounded,
      'without_companion' => Icons.person_rounded,
      'place' => Icons.place_rounded,
      'postpone' => Icons.event_repeat_rounded,
      _ => Icons.alt_route_rounded,
    };
    return GlassCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: p.primary),
          const SizedBox(width: Space.s),
          Expanded(child: Semantics(header: true, child: Text(s.title, style: t.titleMedium))),
        ]),
        const SizedBox(height: Space.xs),
        for (final c in s.changes) Text(c),
        if (s.toConfirm.isNotEmpty) ...[
          const SizedBox(height: Space.s),
          Text('À confirmer', style: t.titleSmall?.copyWith(color: p.declared)),
          for (final c in s.toConfirm) Padding(padding: const EdgeInsets.only(top: 2), child: Text('• $c')),
        ],
        for (final c in s.contacts)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => launchUrl(Uri(scheme: 'tel', path: c.phone.replaceAll(' ', ''))),
              icon: const Icon(Icons.phone_rounded),
              label: Text('${c.name} · ${c.phone}', semanticsLabel: 'Appeler ${c.name}, ${c.phone}, pour : ${s.title}'),
            ),
          ),
        const SizedBox(height: Space.s),
        FilledButton.tonal(onPressed: onChoose, child: Text('Choisir cette solution', semanticsLabel: 'Choisir : ${s.title}')),
      ]),
    );
  }
}
