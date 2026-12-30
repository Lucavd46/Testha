import '../../design/seuil_components.dart' show SeuilGreeting, SeuilAction;
import '../../seuil.dart';
import 'shortcut_finder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../core/settings/app_settings.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../outing/outing_controller.dart';
import '../outing/outing_screen.dart';
import '../outing/review_screen.dart' show ReviewHomeCard;
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart' show daySummaryProvider;
import '../night/night_screens.dart';
import '../planner/ideas_screen.dart' show IdeasEntry;
import '../together/home_card.dart';
import '../together/widgets.dart' show ActionTile;
import '../autonomy/autonomy.dart';
import '../say/say_screens.dart' show SayPanel;
import 'demo_mode_card.dart';
import 'next_card.dart';

const _sectionNames = {
  'next': 'Ensuite',
  'say': 'Demander de l’aide',
  'reminders': 'À confirmer avant de partir',
  'planner': 'Freedom Planner',
  'plans': 'Prochaines sorties',
  'together': 'Freedom Together',
  'copilot': 'Freedom Copilot',
  'today': 'Aujourd’hui',
  'events': 'Sorties à venir',
  'recommended': 'Pour vous',
  'mobility': 'Mes déplacements',
  'pass': 'Freedom Pass',
  'setup': 'Compléter mon profil',
};

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key, this.outings = false});
  final bool outings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(homeProvider);
    final settings = ref.watch(settingsProvider);
    if (ref.watch(seuilProvider)) {
      final data = home.value;
      return Scaffold(
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: () => ref.refresh(homeProvider.future),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(Space.m),
              children: [
                Row(children: [
                  Expanded(child: Text(outings ? 'Mes sorties' : 'SEUIL', style: Theme.of(context).textTheme.titleLarge?.copyWith(letterSpacing: outings ? 0 : 3))),
                  const FindButton(beta: true),
                  IconButton(tooltip: 'Actualiser', icon: const Icon(Icons.refresh_rounded), onPressed: () => ref.invalidate(homeProvider)),
                ]),
                if (settings.demo) const DemoModeCard(),
                if (!outings) ...[
                  SeuilGreeting(greeting: data?.greeting ?? 'Sortir, et rentrer, en confiance.', date: dayLabel(DateTime.now())),
                  if (data?.outing != null) OutingHomeCard(outing: data!.outing!)
                  else if (data?.review != null) ReviewHomeCard(review: data!.review!)
                  else const _KeptOuting(),
                ],
                const SizedBox(height: Space.m),
                SeuilAction(onPressed: () => context.push('/planner')),
                const SizedBox(height: 12),
                if (!outings)
                  OutlinedButton.icon(
                    onPressed: () => context.push('/assistant'),
                    icon: const Icon(Icons.mic_none_rounded),
                    label: const Text('Parler ou écrire à SEUIL'),
                  )
                else
                  for (final item in const [
                    (Icons.explore_outlined, 'Explorer les lieux', '/explore'),
                    (Icons.favorite_border_rounded, 'Mes favoris', '/favorites'),
                    (Icons.badge_outlined, 'Mon Pass', '/pass'),
                    (Icons.history_rounded, 'Mes bilans', '/bilans'),
                  ])
                    ListTile(
                      leading: Icon(item.$1),
                      title: Text(item.$2),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push(item.$3),
                    ),
                if (outings && settings.autonomy) const ShortcutsPanel(),
                if (home.hasError) ErrorPanel.from(home.error!, onRetry: () => ref.invalidate(homeProvider)),
                if (data != null) ...[
                  const SizedBox(height: 12),
                  _section(context, 'plans', data),
                ]
                else if (home.isLoading) const LinearProgressIndicator(semanticsLabel: 'Chargement des sorties'),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(homeProvider.future),
          // Sans réseau, après un redémarrage par exemple : la sortie en cours reste à portée, depuis le téléphone.
          // Le serveur peut mettre longtemps à répondre : demander de l'aide n'attend pas.
          child: !home.hasValue
              ? ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
                  const Align(alignment: Alignment.centerRight, child: FindButton()),
                  if (home.hasError) const _KeptOuting(),
                  if (!settings.hiddenSections.contains('say')) const SayPanel(),
                  const SizedBox(height: Space.m),
                  if (home.hasError) ErrorPanel.from(home.error!, onRetry: () => ref.invalidate(homeProvider)) else const SizedBox(height: 480, child: Skeleton(label: 'Chargement du tableau de bord')),
                ])
              : AsyncView<HomeData>(
            value: home,
            onRetry: () => ref.invalidate(homeProvider),
            loadingLabel: 'Chargement du tableau de bord',
            builder: (data) => ListView(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.xl),
              children: [
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(dayLabel(DateTime.now()), style: TextStyle(color: context.palette.muted, fontWeight: FontWeight.w600)),
                      Semantics(header: true, child: Text(data.greeting, style: Theme.of(context).textTheme.headlineMedium)),
                    ]),
                  ),
                  const FindButton(),
                  IconButton(tooltip: 'Actualiser', icon: const Icon(Icons.refresh_rounded), onPressed: () => ref.invalidate(homeProvider)),
                  IconButton(tooltip: 'Personnaliser l’accueil', icon: const Icon(Icons.tune_rounded), onPressed: () => _customize(context)),
                ]),
                if (settings.demo) const Padding(padding: EdgeInsets.only(top: Space.s), child: DemoModeCard()),
                // Le jour J, la sortie passe avant tout le reste.
                if (data.outing != null) Padding(padding: const EdgeInsets.only(top: Space.s), child: OutingHomeCard(outing: data.outing!)),
                if (data.outing == null && data.review != null) Padding(padding: const EdgeInsets.only(top: Space.s), child: ReviewHomeCard(review: data.review!)),
                // Mode autonomie maximale : raccourcis favoris et commande vocale en tête.
                if (settings.autonomy) const Padding(padding: EdgeInsets.only(top: Space.s), child: ShortcutsPanel()),
                for (final id in settings.homeOrder)
                  if (!settings.hiddenSections.contains(id)) _section(context, id, data),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String id, HomeData data) {
    final p = context.palette;
    switch (id) {
      case 'say':
        return const SayPanel();
      case 'setup':
        final todo = data.setup.where((x) => !x.done).toList();
        if (todo.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: Space.m),
          child: GlassCard(
            tint: p.primary.withValues(alpha: 0.08),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.checklist_rounded, color: p.primary),
                const SizedBox(width: Space.s),
                Expanded(child: Semantics(header: true, child: Text('Pour des plans plus justes', style: Theme.of(context).textTheme.titleMedium))),
                Text('${data.setup.length - todo.length}/${data.setup.length}', style: TextStyle(color: p.muted, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: Space.xs),
              for (final x in todo)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.radio_button_unchecked_rounded, color: p.primary),
                  title: Text(x.label),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(x.route),
                ),
            ]),
          ),
        );
      case 'events':
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader('Sorties à venir', trailing: TextButton(onPressed: () => context.push('/events'), child: const Text('Tout voir', semanticsLabel: 'Tout voir : les sorties à venir'))),
          if (data.upcomingEvents.isEmpty)
            GlassCard(
              child: Text('Aucune sortie proche de vos centres d’intérêt dans les 8 prochains jours. Touchez « Tout voir » pour les autres sorties.',
                  style: TextStyle(color: p.muted)),
            )
          else
            for (final e in data.upcomingEvents.take(3))
              Padding(padding: const EdgeInsets.only(bottom: Space.s), child: EventCard(event: e, onTap: () => context.push('/events/${e.id}'))),
        ]);
      case 'mobility':
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHeader('Mes déplacements'),
          GlassCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 6),
              leading: Icon(Icons.directions_bus_rounded, color: p.primary),
              title: Text(data.homeStopName == null ? 'Choisir mon arrêt de départ' : 'Départ : ${data.homeStopName}'),
              subtitle: Text(data.homeStopName == null
                  ? 'Pour des trajets calculés sur les horaires publiés, quand ils existent'
                  : data.returnBy == null
                      ? 'Trajets calculés sur les horaires publiés'
                      : 'Retour avant ${data.returnBy} · horaires publiés'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/profile/mobility'),
            ),
          ),
          // Horaires périmés, bientôt périmés ou absents : dit ici, avant de compter dessus.
          if (data.transit != null && data.transit!.state != 'current')
            Padding(
              padding: const EdgeInsets.fromLTRB(4, Space.s, 4, 0),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(data.transit!.state == 'expired' ? Icons.event_busy_rounded : Icons.update_rounded, size: 18, color: data.transit!.state == 'expired' ? p.danger : p.declared),
                const SizedBox(width: Space.s),
                Expanded(child: Text(data.transit!.label)),
              ]),
            ),
        ]);
      case 'next':
        return Padding(padding: const EdgeInsets.only(top: Space.m), child: NextCard(next: data.next));
      case 'copilot':
        return ActionTile(
          icon: Icons.auto_awesome_rounded, title: 'Demander au Copilot',
          subtitle: 'Une question, une idée de sortie, un trajet',
          onTap: () => context.go('/assistant'),
        );
      case 'pass':
        return Padding(
          padding: const EdgeInsets.only(top: Space.m),
          child: GlassCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 6),
              leading: Icon(Icons.badge_rounded, color: p.primary),
              title: const Text('Freedom Pass'),
              subtitle: const Text('Montrer ou partager mes besoins, par QR code temporaire'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/pass'),
            ),
          ),
        );
      case 'together':
        return const Padding(padding: EdgeInsets.only(top: Space.l), child: TogetherHomeCard());
      case 'planner':
        return Padding(padding: const EdgeInsets.only(top: Space.m), child: PlannerHero(suggestions: data.suggestions));
      case 'today':
        return _TodaySection(events: data.today);
      case 'plans':
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader('Prochaines sorties', trailing: TextButton(onPressed: () => context.push('/planner'), child: const Text('Tout voir', semanticsLabel: 'Tout voir : mes plans'))),
          if (data.upcomingPlans.isEmpty)
            Text('Aucune sortie enregistrée. Un concert, un café, un film ? Écrivez votre envie, on prépare le reste avec vous.', style: TextStyle(color: p.muted))
          else
            GlassCard(
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              child: Column(children: [
                for (final pl in data.upcomingPlans)
                  ListTile(
                    key: Key('plan-${pl.id}'),
                    leading: Icon(pl.status == 'DRAFT' ? Icons.edit_note_rounded : Icons.event_available_rounded, color: pl.status == 'DRAFT' ? p.declared : p.verified),
                    title: Text(pl.title),
                    subtitle: Text(pl.status == 'DRAFT' ? 'À valider' : 'Validé', style: TextStyle(color: pl.status == 'DRAFT' ? p.declared : p.verified, fontWeight: FontWeight.w700)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push('/plans/${pl.id}'),
                  ),
              ]),
            ),
        ]);
      case 'reminders':
        if (data.toConfirm.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHeader('À confirmer avant de partir'),
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Column(children: [
              for (final r in data.toConfirm)
                ListTile(
                  leading: Icon(
                    switch (r.kind) {
                      'plan_changed' => Icons.warning_rounded,
                      'conflict' => Icons.warning_amber_rounded,
                      'companion' || 'helper' || 'help_left' => Icons.people_alt_rounded,
                      'profile' => Icons.person_rounded,
                      _ => Icons.pending_actions_rounded,
                    },
                    color: switch (r.kind) { 'plan_changed' => p.danger, 'conflict' || 'helper' || 'help_left' => p.declared, _ => p.primary },
                  ),
                  title: Text(r.text),
                  subtitle: r.detail == null ? null : Text(r.detail!, style: TextStyle(color: p.muted)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  // Le planning est un onglet : on y va, au lieu d'empiler un écran.
                  onTap: () => r.route == '/calendar' ? context.go(r.route) : context.push(r.route),
                ),
            ]),
          ),
        ]);
      case 'recommended':
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader('Pour vous', trailing: TextButton(onPressed: () => context.go('/explore'), child: const Text('Explorer'))),
          if (data.recommended.isEmpty)
            const GlassCard(child: Text('Ajoutez vos centres d’intérêt et votre ville dans votre profil pour des suggestions.'))
          else
            for (final pl in data.recommended.take(3))
              Padding(padding: const EdgeInsets.only(bottom: Space.s), child: PlaceCard(place: pl, onTap: () => context.push('/places/${pl.id}'))),
        ]);
    }
    return const SizedBox.shrink();
  }

  void _customize(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _CustomizeSheet(),
    );
  }
}

/// Personnalisation de l'accueil sans glisser-déposer : boutons Monter / Descendre / Afficher.
class _CustomizeSheet extends ConsumerWidget {
  const _CustomizeSheet();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final c = ref.read(settingsProvider.notifier);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Space.m),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text('Personnaliser l’accueil', style: Theme.of(context).textTheme.titleLarge)),
          const SizedBox(height: Space.s),
          for (var i = 0; i < s.homeOrder.length; i++)
            Row(children: [
              Checkbox(
                value: !s.hiddenSections.contains(s.homeOrder[i]),
                onChanged: (_) => c.toggleSection(s.homeOrder[i]),
                semanticLabel: 'Afficher ${_sectionNames[s.homeOrder[i]]}',
              ),
              Expanded(child: Text(_sectionNames[s.homeOrder[i]] ?? s.homeOrder[i], style: Theme.of(context).textTheme.titleMedium)),
              IconButton(
                tooltip: 'Monter ${_sectionNames[s.homeOrder[i]]}',
                icon: const Icon(Icons.arrow_upward_rounded),
                onPressed: i == 0 ? null : () => c.moveSection(s.homeOrder[i], -1),
              ),
              IconButton(
                tooltip: 'Descendre ${_sectionNames[s.homeOrder[i]]}',
                icon: const Icon(Icons.arrow_downward_rounded),
                onPressed: i == s.homeOrder.length - 1 ? null : () => c.moveSection(s.homeOrder[i], 1),
              ),
            ]),
          const SizedBox(height: Space.m),
          OutlinedButton.icon(onPressed: c.resetHome, icon: const Icon(Icons.restart_alt_rounded), label: const Text('Rétablir', semanticsLabel: 'Rétablir l’accueil d’origine')),
          const SizedBox(height: Space.s),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Terminé')),
        ]),
      ),
    );
  }
}

/// Une envie → un plan réalisable. Sans panneau : la seule carte forte de l'écran est « Ensuite ».

class PlannerHero extends StatefulWidget {
  final List<String> suggestions;
  const PlannerHero({super.key, required this.suggestions});
  @override
  State<PlannerHero> createState() => _PlannerHeroState();
}

class _PlannerHeroState extends State<PlannerHero> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _go(String text) {
    if (text.trim().length < 3) return showMessage(context, 'Écrivez votre envie en quelques mots, par exemple « concert samedi soir ».');
    context.push('/planner?q=${Uri.encodeQueryComponent(text.trim())}');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text('Freedom Planner', style: t.titleLarge)),
        Text('Une envie ? On en fait un plan.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        TextField(
          controller: _c,
          textInputAction: TextInputAction.go,
          onSubmitted: _go,
          decoration: InputDecoration(
            labelText: 'Votre envie',
            fillColor: p.surface,
            hintText: 'Concert samedi soir avec mes amis…',
            suffixIcon: Padding(
              padding: const EdgeInsets.all(4),
              child: IconButton.filled(tooltip: 'Créer le plan', icon: Icon(Icons.arrow_forward_rounded, color: p.onPrimary), onPressed: () => _go(_c.text)),
            ),
          ),
        ),
        const SizedBox(height: Space.s),
        Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          for (final s in widget.suggestions.take(4))
            SuggestionChip(label: s, onTap: () => s.startsWith('Je veux') ? _go(s) : context.go('/assistant?q=${Uri.encodeQueryComponent(s)}')),
        ]),
        const SizedBox(height: Space.m),
        const IdeasEntry(),
      ]),
    );
  }
}

/// La journée en un seul endroit : le résumé (soins, aides, préparation, moments libres), puis les éléments.
class _TodaySection extends ConsumerWidget {
  final List<CalendarEvent> events;
  const _TodaySection({required this.events});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final day = ref.watch(daySummaryProvider(null)).value;
    // La première ligne compte les éléments et cite le premier : la liste juste dessous le montre déjà.
    final lines = events.isEmpty ? day?.lines ?? const <String>[] : [...?day?.lines.skip(1)];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Aujourd’hui', trailing: TextButton(onPressed: () => context.go('/calendar'), child: const Text('Planning', semanticsLabel: 'Ouvrir mon planning'))),
      if (events.isEmpty)
        Text('Journée libre. Une envie de sortir, ou de ne rien faire ? Les deux comptent.', style: TextStyle(color: p.muted))
      else
        GlassCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final e in events)
              ListTile(
                leading: Icon(eventCategoryIcons[e.category] ?? Icons.event_rounded, color: p.primary),
                title: Text(e.title),
                subtitle: Text('${hm(e.startAt)}–${hm(e.endAt)} · ${eventCategoryLabels[e.category] ?? e.category}${e.isFixed ? ' · fixe' : ''}'),
              ),
          ]),
        ),
      if (lines.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, Space.s, 4, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final l in lines) Padding(padding: const EdgeInsets.only(top: 2), child: Text(l)),
            if (day?.cachedAt != null) Text('Résumé hors ligne', style: TextStyle(color: p.muted)),
          ]),
        ),
    ]);
  }
}

class _KeptOuting extends ConsumerWidget {
  const _KeptOuting();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(outingProvider).value?.session;
    if (s == null || !s.active) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(top: Space.m), child: OutingHomeCard(outing: (planId: s.planId, place: s.place, active: true)));
  }
}
