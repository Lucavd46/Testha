import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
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
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
        child: TextField(
          controller: _search,
          textInputAction: TextInputAction.search,
          onSubmitted: (v) => _apply(() => _q = v.trim()),
          decoration: InputDecoration(
            labelText: 'Artiste, titre, lieu…',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: IconButton(tooltip: 'Lancer la recherche', icon: const Icon(Icons.arrow_forward_rounded), onPressed: () => _apply(() => _q = _search.text.trim())),
          ),
        ),
      ),
      SizedBox(
        height: context.u.minTap + 8,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: Space.m), children: [
          for (final w in _When.values) ...[
            ChoiceChip(
              label: Text(switch (w) { _When.all => 'Toutes dates', _When.tonight => 'Ce soir', _When.weekend => 'Ce week-end', _When.week => '7 jours' }),
              selected: _when == w,
              onSelected: (_) => _apply(() => _when = w),
            ),
            const SizedBox(width: Space.s),
          ],
        ]),
      ),
      SizedBox(
        height: context.u.minTap + 8,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: Space.m), children: [
          _Dropdown(label: 'Genre', value: _genre, options: genres, onChanged: (v) => _apply(() => _genre = v)),
          const SizedBox(width: Space.s),
          _Dropdown(label: 'Ville', value: _city, options: cities, onChanged: (v) => _apply(() => _city = v)),
        ]),
      ),
      Expanded(child: _body(p)),
    ]);
  }

  Widget _body(Palette p) {
    if (_error != null && _items.isEmpty) return ErrorPanel(message: ApiException.from(_error!).message, onRetry: () => _load(reset: true));
    if (_loading && _items.isEmpty) {
      return Center(child: Semantics(label: 'Recherche des événements', liveRegion: true, child: const CircularProgressIndicator()));
    }
    if (_items.isEmpty) {
      return const SingleChildScrollView(
        child: EmptyState(
          icon: Icons.event_busy_rounded,
          title: 'Aucun événement trouvé',
          body: 'Agenda ouvert DATAtourisme pour le Grand Nancy. Élargissez les dates ou retirez un filtre. Aucun événement n’est inventé.',
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView.separated(
        key: const PageStorageKey('events-list'),
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl),
        itemCount: _items.length + 2,
        separatorBuilder: (_, _) => const SizedBox(height: Space.s),
        itemBuilder: (context, i) {
          if (i == 0) {
            return Semantics(
              liveRegion: true,
              child: Text('${plural(_total, 'événement')} · source DATAtourisme (Licence Ouverte)', style: TextStyle(color: p.muted)),
            );
          }
          if (i == _items.length + 1) {
            if (!_hasMore) return const SizedBox(height: Space.s);
            return Center(
              child: OutlinedButton.icon(
                onPressed: _loading ? null : () => _load(),
                icon: _loading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.expand_more_rounded),
                label: Text('Afficher plus (${_total - _items.length} restants)'),
              ),
            );
          }
          final e = _items[i - 1];
          return EventCard(event: e, onTap: () => context.push('/events/${e.id}'));
        },
      ),
    );
  }
}

class _Dropdown extends StatelessWidget {
  final String label;
  final String? value;
  final List<String> options;
  final ValueChanged<String?> onChanged;
  const _Dropdown({required this.label, required this.value, required this.options, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    return InputChip(
      avatar: const Icon(Icons.tune_rounded, size: 18),
      label: Text(value == null ? label : '$label : $value'),
      selected: value != null,
      onDeleted: value == null ? null : () => onChanged(null),
      deleteButtonTooltipMessage: 'Retirer le filtre $label',
      onPressed: () async {
        final v = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (c) => SafeArea(
            child: ListView(shrinkWrap: true, children: [
              Padding(padding: const EdgeInsets.all(Space.m), child: Text(label, style: Theme.of(c).textTheme.titleMedium)),
              for (final o in options) ListTile(title: Text(o), selected: o == value, onTap: () => Navigator.pop(c, o)),
            ]),
          ),
        );
        if (v != null) onChanged(v);
      },
    );
  }
}

class EventCard extends StatelessWidget {
  final EventSummary event;
  final VoidCallback onTap;
  const EventCard({super.key, required this.event, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final e = event;
    return GlassCard(
      onTap: onTap,
      semanticLabel: '${e.title}. ${eventWhen(e)}. ${[e.venueName, e.city].whereType<String>().join(', ')}. ${e.hasAccessibilityInfo ? 'Accessibilité publiée par la source' : 'Accessibilité non communiquée'}.',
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
      decoration: BoxDecoration(color: p.surfaceHigh, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 14, color: p.muted), const SizedBox(width: 4)],
        Flexible(child: Text(text, style: TextStyle(color: p.onSurface, fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis)),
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
      appBar: AppBar(title: const Text('Événement'), actions: [
        if (detail.value != null)
          IconButton(
            tooltip: detail.value!.summary.favorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
            icon: Icon(detail.value!.summary.favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded),
            onPressed: () async {
              await ref.read(repositoryProvider).setEventFavorite(widget.id, !detail.value!.summary.favorite);
              ref.invalidate(eventDetailProvider(widget.id));
              ref.invalidate(eventFavoritesProvider);
            },
          ),
      ]),
      body: AsyncView<EventDetail>(
        value: detail,
        onRetry: () => ref.invalidate(eventDetailProvider(widget.id)),
        builder: (d) => _content(context, d),
      ),
      bottomNavigationBar: detail.value == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
                child: FilledButton.icon(
                  key: const Key('organise-outing'),
                  onPressed: _busy ? null : _organise,
                  icon: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome_rounded),
                  label: const Text('Organiser ma sortie'),
                ),
              ),
            ),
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
              child: TextButton.icon(onPressed: () => context.push('/places/${d.placeId}'), icon: const Icon(Icons.storefront_rounded), label: const Text('Voir la fiche accessibilité du lieu')),
            ),
        ]),
      ),
      SectionHeader('Accessibilité, places PMR et accompagnant·e'),
      GlassCard(
        tint: d.accessibilityStatus == 'published_by_source' ? null : p.declared.withValues(alpha: 0.10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (d.accessibilityText != null) Text(d.accessibilityText!),
          if (d.accessibilityLabels.isNotEmpty) Text('Labels : ${d.accessibilityLabels.join(', ')}'),
          Text(d.accessibilityAdvice, style: TextStyle(color: d.accessibilityText == null ? p.onSurface : p.muted)),
        ]),
      ),
      SectionHeader('Billets et tarifs'),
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
      SectionHeader('Contacts de l’organisateur'),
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
        SectionHeader('Présentation'),
        Text(d.description!),
      ],
      SectionHeader('Source'),
      Text(
        'DATAtourisme (${d.license})${d.sourceUpdatedAt != null ? ', mise à jour par l’organisme le ${DateFormat('d MMMM yyyy', 'fr_FR').format(d.sourceUpdatedAt!)}' : ''}. Les informations peuvent changer : vérifiez auprès de l’organisateur.',
        style: TextStyle(color: p.muted),
      ),
      if (d.sourceUrl != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: () => launchUrl(Uri.parse(d.sourceUrl!), mode: LaunchMode.externalApplication), icon: const Icon(Icons.link_rounded), label: const Text('Fiche source')),
        ),
      const SizedBox(height: Space.m),
      Text('« Organiser ma sortie » prépare un brouillon de plan (trajet, horaires, points à vérifier). Rien n’est réservé.', style: TextStyle(color: p.muted)),
    ]);
  }
}
