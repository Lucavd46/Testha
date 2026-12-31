import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/outing_check.dart';
import '../planner/ideas_screen.dart' show IdeasEntry;
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Libellé de date d'un événement : jamais d'heure inventée quand la source n'en publie pas.
String eventWhen(EventSummary e) {
  final day = DateFormat('EEEE d MMMM', 'fr_FR');
  if (e.isPeriod) return 'Du ${DateFormat('d MMM', 'fr_FR').format(e.startDate)} au ${DateFormat('d MMM yyyy', 'fr_FR').format(e.endDate!)}';
  final d = day.format(e.startDate);
  return e.allDay ? '$d · heure non publiée' : '$d · ${DateFormat('HH:mm').format(e.startDate)}';
}

/// Freedom Night : concerts, spectacles, sorties réelles (DATAtourisme). Recherche, filtres, pagination.
class EventsBrowser extends ConsumerStatefulWidget {
  const EventsBrowser({super.key});
  @override
  ConsumerState<EventsBrowser> createState() => _EventsBrowserState();
}

enum _When { all, tonight, weekend, week }

class _EventsBrowserState extends ConsumerState<EventsBrowser> {
  final _search = TextEditingController();
  String _q = '';
  String? _city;
  String? _genre;
  _When _when = _When.all;
  final List<EventSummary> _items = [];
  int _page = 1;
  int _total = 0;
  bool _hasMore = false;
  bool _loading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  ({DateTime? from, DateTime? to}) get _range {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    switch (_when) {
      case _When.all:
        return (from: null, to: null);
      case _When.tonight:
        return (from: today, to: today.add(const Duration(days: 1)));
      case _When.weekend:
        final sat = today.add(Duration(days: (DateTime.saturday - today.weekday + 7) % 7));
        return (from: now.weekday == DateTime.sunday ? today : sat, to: sat.add(const Duration(days: 2)));
      case _When.week:
        return (from: today, to: today.add(const Duration(days: 7)));
    }
  }

  int _reqId = 0;
  Future<void> _load({bool reset = false}) async {
    // Un filtre changé pendant le chargement l'emporte sur la recherche en cours ; « Afficher plus » attend.
    if (_loading && !reset) return;
    final id = ++_reqId;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _items.clear();
        _page = 1;
      }
    });
    try {
      final r = _range;
      final page = await ref.read(repositoryProvider).events(q: _q, city: _city, genre: _genre, from: r.from, to: r.to, page: _page);
      if (!mounted || id != _reqId) return;
      setState(() {
        _items.addAll(page.items);
        _total = page.total;
        _hasMore = page.hasMore;
        _page += 1;
      });
    } catch (e) {
      if (mounted && id == _reqId) setState(() => _error = e);
    } finally {
      if (mounted && id == _reqId) setState(() => _loading = false);
    }
  }

  static String _whenLabel(_When w) => switch (w) { _When.all => 'Toutes dates', _When.tonight => 'Ce soir', _When.weekend => 'Ce week-end', _When.week => '7 jours' };

  int get _activeFilters => (_when == _When.all ? 0 : 1) + (_genre == null ? 0 : 1) + (_city == null ? 0 : 1);

  void _clearFilters() => _apply(() {
        _when = _When.all;
        _genre = _city = null;
      });

  Future<void> _filters(List<String> genres, List<String> cities) => showFilterSheet(
        context,
        canClear: () => _activeFilters > 0,
        onClear: _clearFilters,
        groups: (refresh) => [
          FilterGroup<_When>(title: 'Quand', options: [for (final w in _When.values) (w, _whenLabel(w))], selected: _when, onChanged: (v) => refresh(() => _apply(() => _when = v ?? _When.all))),
          if (cities.isNotEmpty) FilterGroup<String>(title: 'Ville', options: [for (final c in cities) (c, c)], selected: _city, onChanged: (v) => refresh(() => _apply(() => _city = v))),
          if (genres.isNotEmpty) FilterGroup<String>(title: 'Genre', options: [for (final g in genres) (g, g)], selected: _genre, onChanged: (v) => refresh(() => _apply(() => _genre = v))),
        ],
      );

  void _apply(VoidCallback f) {
    setState(f);
    _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final facets = ref.watch(eventFacetsProvider);
    final genres = facets.value?.genres ?? const <String>[];
    final cities = facets.value?.cities ?? const <String>[];
    final header = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(padding: EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0), child: IdeasEntry()),
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.xs),
        child: TextField(
          controller: _search,
          textInputAction: TextInputAction.search,
          onSubmitted: (v) => _apply(() => _q = v.trim()),
          decoration: InputDecoration(
            labelText: 'Rechercher',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: IconButton(tooltip: 'Lancer la recherche', icon: const Icon(Icons.arrow_forward_rounded), onPressed: () => _apply(() => _q = _search.text.trim())),
          ),
        ),
      ),
      if (!context.simplified)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(spacing: Space.s, children: [
              FilterButton(active: _activeFilters, onPressed: () => _filters(genres, cities)),
              for (final w in const [_When.tonight, _When.weekend])
                ChoiceChip(
                  label: Text(_whenLabel(w)),
                  showCheckmark: false,
                  labelStyle: TextStyle(color: _when == w ? p.onPrimary : p.onSurface),
                  selected: _when == w,
                  onSelected: (on) => _apply(() => _when = on ? w : _When.all),
                ),
            ]),
          ),
        ),
    ]);
    return Column(children: [
      Expanded(child: _body(p, header)),
      if (context.simplified)
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
          child: PrimaryAction(icon: Icons.tune_rounded, label: 'Choisir les filtres', onPressed: () => _filters(genres, cities)),
        ),
    ]);
  }

  /// Attente, échec ou rien à montrer ; null s'il y a des sorties.
  Widget? _state() {
    if (_items.isNotEmpty) return null;
    if (_error != null) return ErrorPanel.from(_error!, onRetry: () => _load(reset: true));
    if (_loading) return const Skeleton(label: 'Recherche des événements');
    return EmptyState(
      icon: Icons.nightlife_rounded,
      title: 'Aucune sortie trouvée',
      body: 'Nous montrons seulement les sorties publiées par l’agenda DATAtourisme, autour de Nancy.${_activeFilters == 0 && _q.isEmpty ? '' : ' Élargissez les dates ou retirez un filtre.'}',
      action: _activeFilters == 0 ? null : FilledButton.icon(onPressed: _clearFilters, icon: const Icon(Icons.filter_alt_off_rounded), label: const Text('Effacer les filtres')),
    );
  }

  Widget _body(Palette p, Widget header) {
    final state = _state();
    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView.builder(
      key: const PageStorageKey('events-list'),
      padding: const EdgeInsets.only(bottom: Space.m),
      itemCount: state != null ? 2 : _items.length + 2 + (_hasMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == 0) return header;
        if (state != null) return state;
        if (i == 1) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: Semantics(
              liveRegion: true,
              child: Text('${plural(_total, 'événement')} · source DATAtourisme (Licence Ouverte)', style: TextStyle(color: p.muted)),
            ),
          );
        }
        if (i == _items.length + 2) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: OutlinedButton.icon(
              onPressed: _loading ? null : () => _load(),
              icon: _loading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.expand_more_rounded),
              label: Text('Afficher plus (${plural(_total - _items.length, 'restant')})'),
            ),
          );
        }
        final e = _items[i - 2];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: Column(children: [if (i > 2) const Divider(), EventCard(event: e, flat: true, onTap: () => context.push('/events/${e.id}'))]),
        );
      },
      ),
    );
  }
}

class EventCard extends StatelessWidget {
  final EventSummary event;
  final VoidCallback onTap;
  /// Ligne d'une longue liste, sans carte ni ombre.
  final bool flat;
  const EventCard({super.key, required this.event, required this.onTap, this.flat = false});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final e = event;
    return (flat ? ListRow.new : GlassCard.new)(
      onTap: onTap,
      semanticLabel: '${e.title}. ${eventWhen(e)}. ${[e.venueName, e.city].whereType<String>().join(', ')}. ${e.hasAccessibilityInfo ? 'Accessibilité publiée par la source' : 'Accessibilité non communiquée'}.${e.isDemo ? ' Donnée de démonstration, fictive.' : ''}${e.favorite ? ' Favori.' : ''}',
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 56,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
          child: Column(children: [
            Text(DateFormat('d', 'fr_FR').format(e.startDate), style: t.titleLarge?.copyWith(color: p.primary, fontWeight: FontWeight.w800)),
            Text(DateFormat('MMM', 'fr_FR').format(e.startDate).toUpperCase(), style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12)),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e.title, style: t.titleMedium),
            const SizedBox(height: 2),
            Text(eventWhen(e), style: TextStyle(color: p.muted)),
            if (e.venueName != null || e.city != null) Text([e.venueName, e.city].whereType<String>().join(' · '), style: TextStyle(color: p.muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final g in e.types.take(2)) _Tag(text: g),
              _Tag(text: e.hasAccessibilityInfo ? 'Accessibilité publiée' : 'Accessibilité non communiquée', icon: Icons.accessible_rounded),
              if (e.isDemo) const DemoBadge(),
            ]),
          ]),
        ),
        if (e.favorite) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.favorite_rounded, color: p.accent, semanticLabel: 'Favori')),
      ]),
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final IconData? icon;
  const _Tag({required this.text, this.icon});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: p.surfaceHigh, borderRadius: BorderRadius.circular(Radii.chip)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 14, color: p.muted), const SizedBox(width: 4)],
        Flexible(child: Text(text, style: TextStyle(color: p.onSurface, fontSize: 13))),
      ]),
    );
  }
}

/// Fiche événement : sources officielles, contacts, accessibilité et billets — rien d'inventé.
class EventDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const EventDetailScreen({super.key, required this.id});
  @override
  ConsumerState<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends ConsumerState<EventDetailScreen> {
  bool _busy = false;

  Future<void> _organise() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final plan = await ref.read(repositoryProvider).planForEvent(widget.id);
      ref.invalidate(plansProvider);
      if (mounted) context.push('/plans/${plan.id}');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = ref.watch(eventDetailProvider(widget.id));
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Événement'), actions: [
        if (detail.value != null)
          IconButton(
            tooltip: detail.value!.summary.favorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
            icon: Icon(detail.value!.summary.favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded),
            onPressed: () async {
              final was = detail.value!.summary.favorite;
              try {
                await ref.read(repositoryProvider).setEventFavorite(widget.id, !was);
                ref.invalidate(eventDetailProvider(widget.id));
                ref.invalidate(eventFavoritesProvider);
                if (context.mounted) showDone(context, was ? 'Retiré des favoris' : 'Ajouté aux favoris');
              } catch (e) {
                if (context.mounted) showMessage(context, ApiException.from(e).message);
              }
            },
          ),
      ]),
      body: AsyncView<EventDetail>(
        value: detail,
        skeleton: SkeletonKind.detail,
        loadingLabel: 'Chargement de la sortie',
        onRetry: () => ref.invalidate(eventDetailProvider(widget.id)),
        builder: (d) => _content(context, d),
      ),
      bottomNavigationBar: detail.value == null
          ? null
          : BottomActionBar(children: [
              PrimaryAction(key: const Key('check-outing'), icon: Icons.fact_check_rounded, label: 'Vérifier ma sortie', onPressed: () => context.push(OutingSubject.route(cultureEventId: widget.id))),
              OutlinedButton.icon(key: const Key('organise-outing'), onPressed: _busy ? null : _organise, icon: const Icon(Icons.auto_awesome_rounded), label: const Text('Organiser ma sortie')),
            ]),
    );
  }

  Widget _content(BuildContext context, EventDetail d) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final e = d.summary;
    Widget row(IconData icon, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, size: 20, color: p.primary), const SizedBox(width: 10), Expanded(child: Text(text))]),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Semantics(header: true, child: Text(e.title, style: t.headlineSmall)),
      const SizedBox(height: Space.s),
      Wrap(spacing: 6, runSpacing: 6, children: [for (final g in e.types) _Tag(text: g), if (e.isDemo) const DemoBadge()]),
      const SizedBox(height: Space.m),
      GlassCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          row(Icons.event_rounded, eventWhen(e)),
          if (d.street != null || e.city != null) row(Icons.place_rounded, [d.street, [d.postalCode, e.city].whereType<String>().join(' ')].whereType<String>().where((x) => x.isNotEmpty).join(', ')),
          if (d.placeId != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(onPressed: () => context.push('/places/${d.placeId}'), icon: const Icon(Icons.storefront_rounded), label: const Text('Accessibilité du lieu')),
            ),
        ]),
      ),
      const SectionHeader('Accessibilité et accompagnement'),
      GlassCard(
        tint: d.accessibilityStatus == 'published_by_source' ? null : p.declared.withValues(alpha: 0.10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (d.accessibilityText != null) Text(d.accessibilityText!),
          if (d.accessibilityLabels.isNotEmpty) Text('Labels : ${d.accessibilityLabels.join(', ')}'),
          Text(d.accessibilityAdvice, style: TextStyle(color: d.accessibilityText == null ? p.onSurface : p.muted)),
        ]),
      ),
      const SectionHeader('Billets et tarifs'),
      GlassCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(d.priceText != null ? 'Tarifs publiés : ${d.priceText}' : 'Tarifs : non communiqués par la source.'),
          const SizedBox(height: 6),
          Text(d.ticketNote, style: TextStyle(color: p.muted)),
          const SizedBox(height: Space.s),
          if (d.bookingUrl != null)
            FilledButton.tonalIcon(
              onPressed: () => launchUrl(Uri.parse(d.bookingUrl!), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.confirmation_number_rounded),
              label: const Text('Lien officiel de réservation'),
            )
          else
            Text('Aucun lien de réservation publié : contactez l’organisateur.', style: TextStyle(color: p.muted)),
        ]),
      ),
      MoreContent(about: 'contacts, présentation, source', children: [
      const SectionHeader('Contacts de l’organisateur'),
      GlassCard(
        child: d.phone == null && d.email == null && d.website == null
            ? const Text('Aucun contact publié par la source.')
            : Wrap(spacing: Space.s, runSpacing: Space.s, children: [
                if (d.phone != null)
                  OutlinedButton.icon(icon: const Icon(Icons.call_rounded), label: Text(d.phone!), onPressed: () => launchUrl(Uri(scheme: 'tel', path: d.phone!.replaceAll(' ', '')))),
                if (d.email != null) OutlinedButton.icon(icon: const Icon(Icons.mail_rounded), label: const Text('E-mail'), onPressed: () => launchUrl(Uri(scheme: 'mailto', path: d.email))),
                if (d.website != null)
                  OutlinedButton.icon(icon: const Icon(Icons.open_in_new_rounded), label: const Text('Site officiel'), onPressed: () => launchUrl(Uri.parse(d.website!), mode: LaunchMode.externalApplication)),
              ]),
      ),
      if (d.description != null) ...[
        const SectionHeader('Présentation'),
        Text(d.description!),
      ],
      const SectionHeader('Source'),
      Text(
        'DATAtourisme (${d.license})${d.sourceUpdatedAt != null ? ', mise à jour par l’organisme le ${DateFormat('d MMMM yyyy', 'fr_FR').format(d.sourceUpdatedAt!)}' : ''}. Les informations peuvent changer : vérifiez auprès de l’organisateur.',
        style: TextStyle(color: p.muted),
      ),
      if (d.sourceUrl != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: () => launchUrl(Uri.parse(d.sourceUrl!), mode: LaunchMode.externalApplication), icon: const Icon(Icons.link_rounded), label: const Text('Fiche source')),
        ),
      ]),
      const SizedBox(height: Space.m),
      Text('« Organiser ma sortie » prépare un brouillon de plan (trajet, horaires, points à vérifier). Rien n’est réservé.', style: TextStyle(color: p.muted)),
    ]);
  }
}
