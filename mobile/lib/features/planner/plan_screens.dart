import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

const _examples = [
  'Je veux aller à un concert samedi soir avec mes amis',
  'Un restaurant demain à 20h',
  'Cinéma vendredi soir',
  'Un verre dans un bar ce soir',
];

/// Freedom Planner : saisie d'une envie + liste des plans.
class PlannerScreen extends ConsumerStatefulWidget {
  final String? initialIntent;
  final String? placeId;
  const PlannerScreen({super.key, this.initialIntent, this.placeId});
  @override
  ConsumerState<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends ConsumerState<PlannerScreen> {
  late final _c = TextEditingController(text: widget.initialIntent ?? '');
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if ((widget.initialIntent ?? '').trim().length >= 3) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _create(widget.initialIntent!, placeId: widget.placeId));
    }
  }

  Future<void> _create(String intent, {String? placeId}) async {
    if (intent.trim().length < 3) {
      setState(() => _error = 'Décrivez votre envie en quelques mots.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = ref.read(repositoryProvider);
      var plan = await repo.createPlan(intent.trim());
      if (placeId != null && plan.place?.placeId != placeId) plan = await repo.replan(plan.id, placeId);
      ref.invalidate(plansProvider);
      ref.invalidate(homeProvider);
      if (mounted) context.pushReplacement('/plans/${plan.id}');
    } catch (e) {
      setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final plans = ref.watch(plansProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Freedom Planner')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl),
        children: [
          Text('Dites-nous votre envie. On vérifie l’accessibilité, on organise le trajet, on respecte vos routines et on prévoit un plan B.',
              style: t.bodyLarge?.copyWith(color: p.muted)),
          const SizedBox(height: Space.m),
          TextField(
            controller: _c,
            minLines: 2,
            maxLines: 4,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(labelText: 'Votre envie', hintText: 'Je veux aller à un concert samedi soir avec mes amis', errorText: _error),
          ),
          const SizedBox(height: Space.m),
          FilledButton.icon(
            onPressed: _busy ? null : () => _create(_c.text),
            icon: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Icon(Icons.auto_awesome_rounded),
            label: Text(_busy ? 'Construction du plan…' : 'Construire mon plan'),
          ),
          if (_busy) Semantics(liveRegion: true, label: 'Construction du plan en cours', child: const SizedBox.shrink()),
          const SizedBox(height: Space.m),
          Text('Exemples', style: t.titleMedium),
          const SizedBox(height: Space.s),
          Wrap(spacing: Space.s, runSpacing: Space.s, children: [
            for (final e in _examples) ActionChip(label: Text(e), onPressed: _busy ? null : () => setState(() => _c.text = e)),
          ]),
          const SectionHeader('Mes plans'),
          AsyncView<List<Plan>>(
            value: plans,
            onRetry: () => ref.invalidate(plansProvider),
            builder: (items) => items.isEmpty
                ? const EmptyState(icon: Icons.celebration_rounded, title: 'Aucun plan pour l’instant', body: 'Votre première sortie commence ici.')
                : Column(children: [
                    for (final pl in items)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.s),
                        child: GlassCard(
                          onTap: () => context.push('/plans/${pl.id}'),
                          semanticLabel: '${pl.title}, ${_statusLabel(pl.status)}',
                          child: Row(children: [
                            _FeasibilityIcon(f: pl.feasibility),
                            const SizedBox(width: Space.m),
                            Expanded(child: Text(pl.title, style: t.titleMedium)),
                            Text(_statusLabel(pl.status), style: TextStyle(color: p.muted)),
                          ]),
                        ),
                      ),
                  ]),
          ),
        ],
      ),
    );
  }
}

String _statusLabel(String s) => switch (s) { 'DRAFT' => 'Brouillon', 'CONFIRMED' => 'Validé', _ => 'Annulé' };

class _FeasibilityIcon extends StatelessWidget {
  final String f;
  const _FeasibilityIcon({required this.f});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (IconData i, Color c) = switch (f) {
      'ready' => (Icons.check_circle_rounded, p.verified),
      'needs_confirmation' => (Icons.pending_rounded, p.declared),
      _ => (Icons.block_rounded, p.danger),
    };
    return Icon(i, color: c);
  }
}

class PlanDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const PlanDetailScreen({super.key, required this.id});
  @override
  ConsumerState<PlanDetailScreen> createState() => _PlanDetailScreenState();
}

class _PlanDetailScreenState extends ConsumerState<PlanDetailScreen> {
  bool _busy = false;

  Future<void> _act(Future<Plan> Function() f, String done) async {
    setState(() => _busy = true);
    try {
      await f();
      ref.invalidate(planProvider(widget.id));
      ref.invalidate(plansProvider);
      ref.invalidate(homeProvider);
      if (mounted) showMessage(context, done);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Un plan « à confirmer » n'est validé qu'après lecture explicite des points ouverts.
  Future<void> _confirm(Plan pl) async {
    var ack = false;
    if (pl.feasibility == 'needs_confirmation') {
      ack = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Avant de valider'),
              content: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  const Text('Ces points ne sont pas confirmés :'),
                  const SizedBox(height: Space.s),
                  for (final r in pl.feasibilityReasons) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $r')),
                ]),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Revenir au plan')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('J’ai compris, valider')),
              ],
            ),
          ) ??
          false;
      if (!ack) return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).confirmPlan(pl.id, acknowledgeWarnings: ack);
      ref.invalidate(plansProvider);
      ref.invalidate(homeProvider);
      if (mounted) showMessage(context, 'Ajouté à votre planning. Pensez aux réservations listées.');
    } catch (e) {
      final err = ApiException.from(e);
      // Le serveur a recalculé le plan (nouveau conflit, info d'accessibilité modifiée…) : on affiche la nouvelle version.
      if (mounted) showMessage(context, err.code == 'plan_changed' ? 'Le plan a changé depuis son affichage. Relisez-le avant de valider.' : err.message);
    } finally {
      ref.invalidate(planProvider(widget.id));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = ref.watch(planProvider(widget.id));
    final repo = ref.read(repositoryProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Votre plan')),
      body: AsyncView<Plan>(
        value: plan,
        onRetry: () => ref.invalidate(planProvider(widget.id)),
        loadingLabel: 'Chargement du plan',
        builder: (pl) => _PlanBody(
          plan: pl,
          busy: _busy,
          onChooseAlternative: (placeId) => _act(() => repo.replan(pl.id, placeId), 'Plan recalculé avec ce lieu'),
        ),
      ),
      bottomNavigationBar: plan.hasValue && plan.value!.status != 'CANCELLED'
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Space.m),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : () => _act(() => repo.cancelPlan(widget.id), 'Plan annulé'),
                      // Libellé court : « Annuler le plan » se coupait en plein mot sur écran étroit (vu sur émulateur).
                      child: const Text('Annuler', semanticsLabel: 'Annuler le plan'),
                    ),
                  ),
                  if (plan.value!.status == 'DRAFT') ...[
                    const SizedBox(width: Space.s),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: _busy || plan.value!.feasibility == 'blocked'
                            ? null
                            : () => _confirm(plan.value!),
                        child: const Text('Valider et ajouter au planning'),
                      ),
                    ),
                  ],
                ]),
              ),
            )
          : null,
    );
  }
}

class _PlanBody extends StatelessWidget {
  final Plan plan;
  final bool busy;
  final ValueChanged<String> onChooseAlternative;
  const _PlanBody({required this.plan, required this.busy, required this.onChooseAlternative});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final (String fLabel, Color fColor, IconData fIcon) = switch (plan.feasibility) {
      'ready' => ('Plan prêt', p.verified, Icons.check_circle_rounded),
      'needs_confirmation' => ('Quelques points à confirmer', p.declared, Icons.pending_rounded),
      _ => ('Plan incomplet', p.danger, Icons.block_rounded),
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl),
      children: [
        Semantics(header: true, child: Text(plan.title, style: t.headlineSmall)),
        const SizedBox(height: 4),
        Text('« ${plan.intent} »', style: TextStyle(color: p.muted, fontStyle: FontStyle.italic)),
        const SizedBox(height: Space.m),
        GlassCard(
          tint: fColor.withValues(alpha: 0.10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(fIcon, color: fColor),
              const SizedBox(width: Space.s),
              Expanded(child: Text(fLabel, style: t.titleMedium?.copyWith(color: fColor))),
              Text(_statusLabel(plan.status), style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)),
            ]),
            for (final r in plan.feasibilityReasons) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $r')),
          ]),
        ),
        if (plan.place != null) ...[
          const SizedBox(height: Space.m),
          GlassCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(plan.place!.eventTitle ?? plan.place!.name, style: t.titleLarge)),
                if (plan.place!.isDemo) const DemoBadge(),
              ]),
              if (plan.place!.eventTitle != null) Text(plan.place!.name, style: t.titleSmall),
              Text(plan.place!.address, style: TextStyle(color: p.muted)),
              const SizedBox(height: Space.s),
              AccessBadge(level: plan.place!.accessLevel),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: () => context.push('/places/${plan.place!.placeId}'), child: const Text('Voir la fiche du lieu')),
              ),
            ]),
          ),
        ],
        const SectionHeader('Les 8 étapes'),
        for (var i = 0; i < plan.steps.length; i++) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: _StepCard(index: i + 1, step: plan.steps[i])),
        if (plan.alternatives.isNotEmpty && plan.status == 'DRAFT') ...[
          const SectionHeader('Choisir une alternative'),
          for (final a in plan.alternatives)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(a.eventTitle ?? a.name, style: t.titleMedium),
                      if (a.eventTitle != null) Text(a.name, style: TextStyle(color: p.muted)),
                      const SizedBox(height: 6),
                      AccessBadge(level: a.accessLevel, compact: true),
                    ]),
                  ),
                  TextButton(onPressed: busy ? null : () => onChooseAlternative(a.placeId), child: const Text('Choisir')),
                ]),
              ),
            ),
        ],
        const SectionHeader('Bon à savoir'),
        for (final d in plan.disclaimers)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline_rounded, size: 18, color: p.muted),
              const SizedBox(width: Space.s),
              Expanded(child: Text(d, style: TextStyle(color: p.muted))),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: Text('Vous gardez le contrôle : UNLIMITED ne réserve rien et ne contacte personne à votre place.', style: TextStyle(color: p.muted)),
        ),
      ],
    );
  }
}

class _StepCard extends StatelessWidget {
  final int index;
  final PlanStep step;
  const _StepCard({required this.index, required this.step});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (String label, Color c, IconData i) = switch (step.status) {
      'ok' => ('OK', p.verified, Icons.check_circle_rounded),
      'warning' => ('Attention', p.danger, Icons.warning_rounded),
      'action_required' => ('À faire', p.declared, Icons.touch_app_rounded),
      _ => ('Info', p.primary, Icons.info_rounded),
    };
    return GlassCard(
      padding: EdgeInsets.zero,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: step.status == 'warning' || step.status == 'action_required',
          tilePadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 4),
          childrenPadding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          leading: CircleAvatar(backgroundColor: c.withValues(alpha: 0.15), foregroundColor: c, child: Text('$index', style: const TextStyle(fontWeight: FontWeight.w800))),
          title: Text(step.title, style: Theme.of(context).textTheme.titleMedium),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 4),
            Row(children: [Icon(i, size: 16, color: c), const SizedBox(width: 4), Text(label, style: TextStyle(color: c, fontWeight: FontWeight.w700))]),
            const SizedBox(height: 4),
            Text(step.summary),
          ]),
          children: [
            for (final d in step.details) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(d)),
            if (step.userActions.isNotEmpty) ...[
              const SizedBox(height: Space.s),
              Text('À faire de votre côté', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              for (final a in step.userActions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.arrow_right_rounded, color: p.primary),
                    Expanded(child: Text(a)),
                  ]),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Utilisé par d'autres écrans pour afficher l'heure.
String planTime(DateTime d) => hm(d);
