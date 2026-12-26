import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../core/settings/app_settings.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_screen.dart' show DaySummaryCard;
import '../night/night_screens.dart';
import '../together/home_card.dart';
import '../together/widgets.dart' show HorizonPanel;
import '../autonomy/autonomy.dart';
import 'demo_mode_card.dart';

const _sectionNames = {
  'planner': 'Freedom Planner',
  'day': 'Résumé de ma journée',
  'pass': 'Freedom Pass',
  'today': 'Aujourd’hui',
  'together': 'Freedom Together',
  'plans': 'Prochaines sorties',
  'reminders': 'Rappels',
  'recommended': 'Pour vous',
  'setup': 'Compléter mon profil',
  'events': 'Sorties à venir',
  'mobility': 'Mes déplacements',
};

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(homeProvider);
    final settings = ref.watch(settingsProvider);
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(homeProvider.future),
          child: AsyncView<HomeData>(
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
                  IconButton(tooltip: 'Actualiser', icon: const Icon(Icons.refresh_rounded), onPressed: () => ref.invalidate(homeProvider)),
                  IconButton(tooltip: 'Personnaliser l’accueil', icon: const Icon(Icons.tune_rounded), onPressed: () => _customize(context)),
                ]),
                if (settings.demo) const Padding(padding: EdgeInsets.only(top: Space.s), child: DemoModeCard()),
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
          SectionHeader('Sorties à venir', trailing: TextButton(onPressed: () => context.push('/events'), child: const Text('Tout voir'))),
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
                  ? 'Pour des trajets calculés sur les horaires publiés au lieu d’estimations'
                  : data.returnBy == null
                      ? 'Trajets calculés sur les horaires publiés'
                      : 'Retour avant ${data.returnBy} · horaires publiés'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/profile/mobility'),
            ),
          ),
        ]);
      case 'day':
        return Padding(
          padding: const EdgeInsets.only(top: Space.m),
          child: DaySummaryCard(compact: true, onTap: () => context.go('/calendar')),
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
        return const Padding(padding: EdgeInsets.only(top: Space.m), child: TogetherHomeCard());
      case 'planner':
        return Padding(padding: const EdgeInsets.only(top: Space.m), child: PlannerHero(suggestions: data.suggestions));
      case 'today':
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader('Aujourd’hui', trailing: TextButton(onPressed: () => context.go('/calendar'), child: const Text('Planning'))),
          if (data.today.isEmpty)
            const GlassCard(child: Text('Rien de prévu aujourd’hui. Une envie de sortir ?'))
          else
            GlassCard(
              padding: const EdgeInsets.symmetric(vertical: Space.s),
              child: Column(children: [
                for (final e in data.today)
                  ListTile(
                    leading: Icon(eventCategoryIcons[e.category] ?? Icons.event_rounded, color: p.primary),
                    title: Text(e.title),
                    subtitle: Text('${hm(e.startAt)}–${hm(e.endAt)} · ${eventCategoryLabels[e.category] ?? e.category}${e.isFixed ? ' · fixe' : ''}'),
                  ),
              ]),
            ),
        ]);
      case 'plans':
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader('Prochaines sorties', trailing: TextButton(onPressed: () => context.push('/planner'), child: const Text('Tout voir'))),
          if (data.upcomingPlans.isEmpty)
            const GlassCard(child: Text('Aucune sortie prévue pour l’instant.'))
          else
            for (final pl in data.upcomingPlans)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: GlassCard(
                  onTap: () => context.push('/plans/${pl.id}'),
                  semanticLabel: '${pl.title}, ${pl.status == 'DRAFT' ? 'brouillon à valider' : 'validé'}',
                  child: Row(children: [
                    Icon(Icons.celebration_rounded, color: p.accent),
                    const SizedBox(width: Space.m),
                    Expanded(child: Text(pl.title, style: Theme.of(context).textTheme.titleMedium)),
                    Text(pl.status == 'DRAFT' ? 'À valider' : 'Validé', style: TextStyle(color: pl.status == 'DRAFT' ? p.declared : p.verified, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
        ]);
      case 'reminders':
        if (data.reminders.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHeader('Rappels'),
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: Space.s),
            child: Column(children: [
              for (final r in data.reminders)
                ListTile(
                  leading: Icon(
                    switch (r.kind) { 'conflict' => Icons.warning_amber_rounded, 'profile' => Icons.person_rounded, _ => Icons.pending_actions_rounded },
                    color: r.kind == 'conflict' ? p.declared : p.primary,
                  ),
                  title: Text(r.text),
                  onTap: () => switch (r.kind) {
                    'conflict' => context.go('/calendar'),
                    'profile' => context.push('/profile/needs'),
                    _ => context.push('/planner'),
                  },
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
            for (final pl in data.recommended)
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
      child: Padding(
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
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Terminé')),
        ]),
      ),
    );
  }
}

/// Carte vedette : une envie → un plan réalisable.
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
    // L'horizon de l'identité, réservé à l'action principale de l'écran (même panneau que Together).
    return HorizonPanel(
      builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          ExcludeSemantics(child: Icon(Icons.auto_awesome_rounded, color: ink)),
          const SizedBox(width: Space.s),
          Expanded(child: Semantics(header: true, child: Text('Freedom Planner', style: t.titleMedium?.copyWith(color: ink, fontWeight: FontWeight.w800)))),
        ]),
        const SizedBox(height: Space.s),
        Text('Une envie ? On en fait un plan.', style: t.headlineSmall?.copyWith(color: ink)),
        const SizedBox(height: Space.m),
        TextField(
          controller: _c,
          textInputAction: TextInputAction.go,
          onSubmitted: _go,
          decoration: InputDecoration(
            labelText: 'Votre envie',
            // Le nom flottant tomberait à cheval sur le dégradé ; la question posée au-dessus reste visible.
            floatingLabelBehavior: context.u.glass ? FloatingLabelBehavior.never : null,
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
      ]),
    );
  }
}
