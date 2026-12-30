import '../../seuil.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/outing_check.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../outing/outing_screen.dart' show StartOutingButton;
import '../../core/api/trips.dart' show dayKey;
import '../life/life_providers.dart' show agendaProvider;
import '../together/widgets.dart' show ActionTile;
import '../help/help_form.dart' show HelpDraft;
import '../together/meet_form.dart' show MeetDraft;
import 'findings_view.dart';
import 'outing_check_screen.dart';
import 'travel_card.dart';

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
    if (_busy) return;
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
      if (mounted) setState(() => _error = ApiException.from(e).message);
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
          const SizedBox(height: Space.m),
          if (!ref.watch(seuilProvider)) ActionTile(key: const Key('trips'), icon: Icons.luggage_rounded, title: 'Mes voyages', subtitle: 'Plusieurs jours, dans une autre ville', onTap: () => context.push('/trips')),
          const SizedBox(height: Space.s),
          ActionTile(key: const Key('requests'), icon: Icons.support_agent_rounded, title: 'Mes demandes', subtitle: 'Place PMR, assistance, transport adapté', onTap: () => context.push('/requests')),
          const SizedBox(height: Space.s),
          ActionTile(key: const Key('templates'), icon: Icons.bookmark_rounded, title: 'Mes modèles', subtitle: 'Refaire une sortie que vous aimez', onTap: () => context.push('/modeles')),
          const SizedBox(height: Space.s),
          ActionTile(key: const Key('reviews'), icon: Icons.rate_review_rounded, title: 'Mes bilans', subtitle: 'Vos notes privées et votre marge de trajet', onTap: () => context.push('/bilans')),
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
  /// Cases cochées en attente de réponse du serveur (affichage optimiste, annulé en cas d'erreur).
  final Map<String, bool> _pending = {};

  Future<void> _toggle(Plan pl, ChecklistItem item, bool done) async {
    setState(() => _pending[item.id] = done);
    try {
      await ref.read(repositoryProvider).setChecklistItem(pl.id, item.id, done);
      ref.invalidate(planProvider(widget.id));
      await ref.read(planProvider(widget.id).future);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _pending.remove(item.id));
    }
  }

  /// Annuler la sortie n'annule jamais une aide humaine à la place de la personne : on lui dit ce qui reste prévu.
  Future<void> _cancel() async {
    // Un appui de trop ne doit pas vider le planning. Un brouillon, lui, n'y est pas encore.
    if (ref.read(planProvider(widget.id)).value?.status == 'CONFIRMED' &&
        !await confirmAction(context, title: 'Annuler cette sortie ?', body: 'Elle quitte votre planning et son rappel s’arrête. Aucune réservation n’est annulée à votre place.', action: 'Annuler la sortie', cancel: 'Garder la sortie')) {
      return;
    }
    if (!mounted) return;
    Plan? cancelled;
    await _act(() async => cancelled = await ref.read(repositoryProvider).cancelPlan(widget.id), 'Plan annulé');
    final left = cancelled?.helpLeft ?? const [];
    if (left.isEmpty || !mounted) return;
    ref.invalidate(agendaProvider);
    final h = left.first;
    final see = await confirmAction(
      context,
      title: left.length == 1 ? 'Une aide reste prévue' : '${left.length} aides restent prévues',
      danger: false,
      action: left.length == 1 ? 'Voir cette aide' : 'Voir mes aides',
      cancel: 'Plus tard',
      body: '${[for (final x in left) '${x.title}, ${dayLabel(x.startAt)} à ${hm(x.startAt)}${x.who != null ? ', avec ${x.who}' : x.waiting ? ', réponse attendue' : ''}'].join('\n')}\n\nLa sortie est annulée, pas l’aide. Personne n’a été prévenu.',
    );
    if (see && mounted) await context.push(left.length == 1 ? '/life/help/${h.needId}' : '/life/help');
  }

  Future<void> _act(Future<Plan> Function() f, String done) async {
    if (_busy) return;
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
    if (_busy) return;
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
          pending: _pending,
          onToggle: (item, v) => _toggle(pl, item, v),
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
                      onPressed: _busy ? null : _cancel,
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

class _PlanBody extends StatefulWidget {
  final Plan plan;
  final bool busy;
  final Map<String, bool> pending;
  final void Function(ChecklistItem item, bool done) onToggle;
  final ValueChanged<String> onChooseAlternative;
  const _PlanBody({required this.plan, required this.busy, required this.pending, required this.onToggle, required this.onChooseAlternative});
  @override
  State<_PlanBody> createState() => _PlanBodyState();
}

class _PlanBodyState extends State<_PlanBody> {
  /// Vue simplifiée : seulement les étapes qui demandent une action ou une attention.
  bool _onlyTodo = false;

  Plan get plan => widget.plan;
  bool get busy => widget.busy;
  void Function(ChecklistItem item, bool done) get onToggle => widget.onToggle;
  ValueChanged<String> get onChooseAlternative => widget.onChooseAlternative;

  bool _done(ChecklistItem i) => widget.pending[i.id] ?? i.done;

  bool _needsAttention(PlanStep s) =>
      s.status == 'warning' || s.status == 'action_required' || plan.checklist.any((c) => c.stepId == s.id && !_done(c));

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final (String fLabel, Color fColor, IconData fIcon) = switch (plan.feasibility) {
      'ready' => ('Plan prêt', p.verified, Icons.check_circle_rounded),
      'needs_confirmation' => ('Quelques points à confirmer', p.declared, Icons.pending_rounded),
      _ => ('Plan incomplet', p.danger, Icons.block_rounded),
    };
    final open = plan.place != null && plan.status != 'CANCELLED' && plan.date.isAfter(DateTime.now()), real = plan.place != null && !plan.place!.virtualVenue;
    final beta = ProviderScope.containerOf(context).read(seuilProvider);
    void go(String path, {Object? extra}) => context.push(path, extra: extra);
    final around = <({String key, IconData icon, String label, String? spoken, VoidCallback go})>[
      if (open) (key: 'plan-fallback', icon: Icons.alt_route_rounded, label: 'Un imprévu ?', spoken: 'Un imprévu ? Chercher une solution de repli', go: () => go('/plans/${plan.id}/imprevu')),
      if (open) (key: 'venue-questions', icon: Icons.contact_support_rounded, label: 'Que demander au lieu ?', spoken: null, go: () => go('/plans/${plan.id}/questions')),
      if (open && beta) (key: 'plan-share', icon: Icons.ios_share_rounded, label: 'Partager cette sortie', spoken: null, go: () => go('/plans/${plan.id}/partager')),
      if (open && !beta) (key: 'plan-help', icon: Icons.volunteer_activism_rounded, label: 'Prévoir une aide', spoken: null, go: () => go('/life/help/new', extra: HelpDraft.fromPlan(plan))),
      if (open && !beta) (key: 'plan-group', icon: Icons.group_add_rounded, label: 'Y aller à plusieurs', spoken: null, go: () => go('/together/meet', extra: MeetDraft.fromPlan(plan))),
      if (open && real && plan.place!.placeId.isNotEmpty) (key: 'plan-access', icon: Icons.door_front_door_rounded, label: 'Quelle porte prendre, aller et retour', spoken: null, go: () => go('/accesses/${plan.place!.placeId}?planId=${plan.id}')),
      if (open && real) (key: 'plan-equipment', icon: Icons.accessible_forward_rounded, label: 'Préparer mon équipement', spoken: null, go: () => go('/equipment/outings/${plan.id}')),
      if (open && real) (key: 'plan-request', icon: Icons.support_agent_rounded, label: 'Suivre une demande de place ou d’assistance', spoken: null, go: () => go(Uri(path: '/requests', queryParameters: {'planId': plan.id, 'title': plan.title, 'date': dayKey(plan.date), 'kind': 'concert'}).toString())),
      if (open && real && !beta) (key: 'plan-trip', icon: Icons.luggage_rounded, label: 'Commencer un voyage avec ce plan', spoken: null, go: () => go(Uri(path: '/trips/new', queryParameters: {'planId': plan.id, 'title': plan.title, 'from': dayKey(plan.date)}).toString())),
      if (real) (key: 'plan-redo', icon: Icons.replay_rounded, label: 'Refaire cette sortie', spoken: null, go: () => go('/plans/${plan.id}/refaire')),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl),
      children: [
        // Le nom du lieu est écrit juste dessous, dans sa carte.
        Semantics(header: true, child: Text(plan.place == null ? plan.title : plan.title.replaceFirst(' — ${plan.place!.name}', ''), style: t.headlineSmall)),
        const SizedBox(height: 4),
        if (!beta) Text('« ${plan.intent} »', style: TextStyle(color: p.muted, fontStyle: FontStyle.italic)),
        const SizedBox(height: Space.m),
        if (plan.alerts.isNotEmpty) ...[
          GlassCard(
            key: const Key('plan-alerts'),
            tint: p.danger.withValues(alpha: 0.10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.warning_rounded, color: p.danger),
                const SizedBox(width: Space.s),
                Expanded(child: Semantics(header: true, child: Text('Changé depuis votre validation', style: t.titleMedium?.copyWith(color: p.danger)))),
              ]),
              for (final a in plan.alerts) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $a')),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Votre plan et votre planning n’ont pas été modifiés : vérifiez avant de partir, ou annulez-le.', style: TextStyle(color: p.muted)),
              ),
            ]),
          ),
          const SizedBox(height: Space.m),
        ],
        if (plan.replacesId != null && plan.status == 'DRAFT') ...[
          GlassCard(
            key: const Key('plan-replaces'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Solution de repli', style: t.titleMedium),
              const Text('Votre plan d’origine ne change pas tant que vous ne validez pas celui-ci. En le validant, il remplace l’autre dans votre planning.'),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: () => context.push('/plans/${plan.replacesId}'), child: const Text('Voir le plan d’origine')),
              ),
            ]),
          ),
          const SizedBox(height: Space.m),
        ],
        GlassCard(
          tint: fColor.withValues(alpha: 0.10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(fIcon, color: fColor),
              const SizedBox(width: Space.s),
              // L'un sous l'autre dès que la place manque (grands textes, petit écran).
              Expanded(
                child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: Space.s, children: [
                  Text(fLabel, style: t.titleMedium?.copyWith(color: fColor)),
                  Text(_statusLabel(plan.status), style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)),
                ]),
              ),
            ]),
            // Information indispensable non sûre : dite avant tout le reste.
            if (plan.headline != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(plan.headline!, key: const Key('plan-headline'), style: const TextStyle(fontWeight: FontWeight.w700))),
            // Les constats, plus bas, disent la même chose avec leur source. Plan plus ancien : les raisons d'origine.
            if (plan.findings.isEmpty)
              for (final r in plan.feasibilityReasons) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $r')),
          ]),
        ),
        if (beta && plan.status != 'CANCELLED') _SeuilJourney(plan),
        if (plan.place != null) ...[
          const SizedBox(height: Space.m),
          GlassCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Semantics(container: true, child: Text(plan.place!.name, style: t.titleLarge))),
                if (plan.place!.isDemo) const DemoBadge(),
              ]),
              Text(plan.place!.address, style: TextStyle(color: p.muted)),
              const SizedBox(height: Space.s),
              if (!beta) AccessBadge(level: plan.place!.accessLevel),
              if (!plan.place!.virtualVenue)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: () => context.push('/places/${plan.place!.placeId}'), child: const Text('Voir la fiche du lieu')),
                ),
            ]),
          ),
        ],
        if (plan.place != null && plan.status != 'CANCELLED' && plan.date.isAfter(DateTime.now())) ...[
          const SizedBox(height: Space.m),
          // Le jour J seulement : avant, il n'y a rien à suivre.
          if (plan.status == 'CONFIRMED' && DateUtils.isSameDay(plan.date, DateTime.now())) ...[StartOutingButton(planId: plan.id), const SizedBox(height: Space.s)],
          if (plan.door != null)
            GlassCard(
              key: const Key('plan-door'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Semantics(header: true, child: Text('De chez vous à chez vous', style: t.titleMedium)),
                DoorFacts(plan.door!),
                MoreContent(always: true, about: 'le trajet, étape par étape', children: [DoorTimeline(plan.door!)]),
              ]),
            ),
          FilledButton.tonalIcon(
            key: const Key('plan-edit'),
            onPressed: busy ? null : () => context.push('/plans/${plan.id}/edit'),
            icon: const Icon(Icons.edit_calendar_rounded),
            label: const Text('Modifier ce plan'),
          ),
          const SizedBox(height: Space.s),
          FilledButton.tonalIcon(
            key: const Key('check-outing'),
            onPressed: busy ? null : () => context.push(OutingSubject.route(planId: plan.id)),
            icon: const Icon(Icons.fact_check_rounded),
            label: Text(plan.door == null ? 'Vérifier ma sortie' : 'Revoir l’aller et le retour'),
          ),
        ],
        if (plan.place != null && plan.status == 'CONFIRMED' && plan.date.isBefore(DateTime.now())) ...[
          const SizedBox(height: Space.m),
          FilledButton.tonalIcon(key: const Key('plan-review'), onPressed: () => context.push('/plans/${plan.id}/bilan'), icon: const Icon(Icons.rate_review_rounded), label: const Text('Faire le bilan')),
        ],
        if (plan.findings.isNotEmpty) FindingsView(findings: plan.findings),
        if (around.isNotEmpty) ...[
          const SectionHeader('Autour de cette sortie'),
          // Une seule liste, à la place d'une pile de boutons de même poids : les deux actions principales restent en haut.
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Column(children: [
              for (final x in around)
                ListTile(
                  key: Key(x.key),
                  minTileHeight: 56,
                  leading: Icon(x.icon, color: p.primary),
                  title: Text(x.label, semanticsLabel: x.spoken),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: busy ? null : x.go,
                ),
            ]),
          ),
        ],
        if (plan.cultureEvent != null) ...[
          const SizedBox(height: Space.m),
          CultureEventCard(event: plan.cultureEvent!),
        ],
        if (plan.travel != null) ...[
          const SectionHeader('Trajet'),
          TravelCard(travel: plan.travel!, returnDeadline: plan.returnDeadline),
        ],
        if (!beta && plan.timeline.isNotEmpty) ...[
          const SectionHeader('Déroulé'),
          _Schedule(items: plan.timeline),
        ],
        if (plan.checklist.isNotEmpty) ...[
          const SizedBox(height: Space.m),
          _ChecklistProgress(done: plan.checklist.where(_done).length, total: plan.checklist.length),
        ],
        const SectionHeader('Les 8 étapes'),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(value: false, label: Text('Toutes')),
            ButtonSegment(value: true, label: Text('À traiter (${plan.steps.where(_needsAttention).length})')),
          ],
          selected: {_onlyTodo},
          onSelectionChanged: (v) => setState(() => _onlyTodo = v.first),
        ),
        const SizedBox(height: Space.s),
        for (var i = 0; i < plan.steps.length; i++)
          if (!_onlyTodo || _needsAttention(plan.steps[i]))
            _StepNode(
            index: i + 1,
            step: plan.steps[i],
            last: i == plan.steps.length - 1,
            items: plan.checklist.where((c) => c.stepId == plan.steps[i].id).toList(),
            isDone: _done,
            onToggle: plan.status == 'CANCELLED' ? null : onToggle,
          ),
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
          child: Text('Vous gardez le contrôle : SEUIL ne réserve rien et ne contacte personne à votre place.', style: TextStyle(color: p.muted)),
        ),
      ],
    );
  }
}

/// Progression de la checklist (persistante côté serveur, conservée après un recalcul du plan).
class _ChecklistProgress extends StatelessWidget {
  final int done;
  final int total;
  const _ChecklistProgress({required this.done, required this.total});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassCard(
      semanticLabel: 'Préparatifs : $done sur $total cochés',
      child: Row(children: [
        SizedBox(
          width: 48,
          height: 48,
          child: Stack(alignment: Alignment.center, children: [
            CircularProgressIndicator(value: total == 0 ? 0 : done / total, strokeWidth: 5, color: p.accent, backgroundColor: p.surfaceHigh),
            Icon(done == total ? Icons.check_rounded : Icons.checklist_rounded, color: p.accent, size: 22),
          ]),
        ),
        const SizedBox(width: Space.m),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Préparatifs : $done / $total', style: Theme.of(context).textTheme.titleMedium),
            Text(done == total ? 'Tout est prêt de votre côté.' : 'Cochez au fil de l’eau : c’est enregistré.', style: TextStyle(color: p.muted)),
          ]),
        ),
      ]),
    );
  }
}

/// Déroulé horaire (préparation → départ → activité → retour).
class _Schedule extends StatelessWidget {
  final List<({String time, String label, String kind})> items;
  const _Schedule({required this.items});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    IconData icon(String k) => switch (k) {
          'prep' => Icons.self_improvement_rounded,
          'transport' => Icons.directions_bus_rounded,
          'return' => Icons.home_rounded,
          _ => Icons.celebration_rounded,
        };
    return GlassCard(
      child: Column(children: [
        for (final it in items)
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                SizedBox(width: 64, child: Text(it.time, style: TextStyle(fontWeight: FontWeight.w800, color: p.primary, fontFeatures: const [FontFeature.tabularFigures()]))),
                Icon(icon(it.kind), size: 20, color: p.muted),
                const SizedBox(width: Space.s),
                Expanded(child: Text(it.label)),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// Étape du plan sous forme de nœud de timeline : rail + pastille numérotée, contenu dépliable,
/// cases à cocher persistantes pour les actions de l'utilisateur.
class _StepNode extends StatelessWidget {
  final int index;
  final PlanStep step;
  final bool last;
  final List<ChecklistItem> items;
  final bool Function(ChecklistItem) isDone;
  final void Function(ChecklistItem item, bool done)? onToggle;
  const _StepNode({required this.index, required this.step, required this.last, required this.items, required this.isDone, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final (String label, Color c, IconData i) = switch (step.status) {
      'ok' => ('OK', p.verified, Icons.check_circle_rounded),
      'warning' => ('Attention', p.danger, Icons.warning_rounded),
      'action_required' => ('À faire', p.declared, Icons.touch_app_rounded),
      _ => ('Info', p.primary, Icons.info_rounded),
    };
    final checkLabels = items.map((e) => e.label).toSet();
    final details = step.details.where((d) => !checkLabels.contains(d)).toList();
    final doneCount = items.where(isDone).length;
    // Rail vertical en Positioned : il suit la hauteur réelle de l'étape (dépliée ou non) sans IntrinsicHeight.
    return Stack(children: [
      if (!last) Positioned(left: 19, top: 50, bottom: 0, child: Container(width: 2, color: p.outline.withValues(alpha: 0.35))),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 40,
          child: Padding(
            padding: const EdgeInsets.only(top: 14),
            child: ExcludeSemantics(
              child: Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Color.alphaBlend(c.withValues(alpha: 0.16), p.background), shape: BoxShape.circle, border: Border.all(color: c, width: 2)),
                child: Text('$index', style: TextStyle(color: c, fontWeight: FontWeight.w800)),
              ),
            ),
          ),
        ),
        const SizedBox(width: Space.s),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: GlassCard(
              padding: EdgeInsets.zero,
              child: Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  initiallyExpanded: step.status == 'warning' || step.status == 'action_required' || (items.isNotEmpty && doneCount < items.length),
                  tilePadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 4),
                  childrenPadding: const EdgeInsets.fromLTRB(Space.m, 0, Space.s, Space.m),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: Text(step.title, style: t.titleMedium),
                  subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const SizedBox(height: 4),
                    Wrap(spacing: 10, runSpacing: 4, children: [
                      Row(mainAxisSize: MainAxisSize.min, children: [Icon(i, size: 16, color: c), const SizedBox(width: 4), Flexible(child: Text(label, style: TextStyle(color: c, fontWeight: FontWeight.w700)))]),
                      if (items.isNotEmpty) Text('${plural(doneCount, 'cochée')} sur ${items.length}', style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)),
                    ]),
                    const SizedBox(height: 4),
                    Text(step.summary),
                  ]),
                  children: [
                    for (final d in details) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(d)),
                    if (items.isNotEmpty) ...[
                      const SizedBox(height: Space.s),
                      Text('À faire de votre côté', style: t.titleSmall),
                      for (final it in items)
                        CheckboxListTile(
                          value: isDone(it),
                          onChanged: onToggle == null ? null : (v) => onToggle!(it, v ?? false),
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: EdgeInsets.zero,
                          dense: false,
                          title: Text(
                            it.label,
                            style: isDone(it) ? TextStyle(color: p.muted, decoration: TextDecoration.lineThrough, decorationColor: p.muted) : null,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ]),
    ]);
  }
}

/// Utilisé par d'autres écrans pour afficher l'heure.
String planTime(DateTime d) => hm(d);

class _SeuilJourney extends StatelessWidget {
  final Plan plan;
  const _SeuilJourney(this.plan);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = context.palette;
    final door = plan.door;
    final limit = door?.latestExit;
    final compact = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final rows = <({String time, String label, bool back})>[
      if (door != null) ...[
        (time: door.leaveHome == null ? 'Inconnu' : clock(door.leaveHome!), label: 'Départ prévu', back: false),
        (time: door.arriveVenue == null ? 'Inconnue' : clock(door.arriveVenue!), label: 'Arrivée sur place', back: false),
        (time: clock(door.leaveVenue), label: 'Départ du lieu prévu', back: true),
        (time: door.home == null ? 'Inconnu' : clock(door.home!), label: 'Retour estimé', back: true),
      ] else
        for (final item in plan.timeline)
          (time: item.time.isEmpty ? 'Inconnu' : item.time, label: item.label, back: item.kind == 'return'),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Aller et retour'),
      GlassCard(key: const Key('seuil-journey'), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (limit == null)
          Text('Départ limite inconnu · vérifiez le retour.', style: t.titleMedium?.copyWith(color: p.declared))
        else ...[
          Text('Départ limite du lieu', style: t.titleMedium),
          Text('${clock(limit)} · ${limit.day}/${limit.month}', style: t.headlineSmall?.copyWith(color: p.primary)),
        ],
        if (door == null && rows.isNotEmpty) Text('Horaires indicatifs', style: t.bodySmall),
        for (final row in rows)
          MergeSemantics(child: Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(row.back ? Icons.subdirectory_arrow_left_rounded : Icons.circle_outlined, size: 20, color: row.back ? p.accent : p.primary),
              const SizedBox(width: 10),
              Expanded(child: Flex(
                direction: compact ? Axis.vertical : Axis.horizontal,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: compact ? null : 96, child: Text(row.time, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                  if (compact) Text(row.label) else Expanded(child: Text(row.label)),
                ],
              )),
            ]),
          )),
      ])),
    ]);
  }
}
