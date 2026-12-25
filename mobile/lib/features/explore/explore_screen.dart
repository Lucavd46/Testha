import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../core/settings/app_settings.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../../design/widgets/place_visuals.dart';
import '../night/night_screens.dart';
import 'explore_map.dart';

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});
  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> {
  final _search = TextEditingController();
  String? _category;
  bool _matchNeeds = false;
  String _q = '';
  /// Données réelles (Acceslibre, OpenStreetMap) ou fictives (démo) : jamais mélangées.
  /// Le mode essai n'a que des lieux fictifs : il s'ouvre donc sur « Démo ».
  late String _dataset = ref.read(settingsProvider).demo ? 'demo' : 'real';
  late bool _map = ref.read(settingsProvider).exploreMapFirst;
  bool _legend = false;
  PlaceSummary? _selected;

  // Pagination côté serveur (offset/limit) et zone visible de la carte.
  static const _pageSize = 30;
  List<PlaceSummary> _items = [];
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  ({double s, double w, double n, double e})? _bounds;
  ({double s, double w, double n, double e})? _visible;
  int _reqId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    final id = ++_reqId;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
        // En liste, on n'affiche pas d'anciens résultats pendant une nouvelle recherche (ils induiraient en erreur).
        if (!_map) _items = [];
      }
    });
    try {
      final r = await ref.read(repositoryProvider).placesPage(_query, offset: more ? _items.length : 0, limit: _map ? 200 : _pageSize, bounds: _bounds);
      if (!mounted || id != _reqId) return;
      setState(() {
        _items = more ? [..._items, ...r.items] : r.items;
        _total = r.total;
      });
    } catch (e) {
      if (!mounted || id != _reqId) return;
      if (more) {
        showMessage(context, ApiException.from(e).message);
      } else {
        setState(() => _error = ApiException.from(e).message);
      }
    } finally {
      if (mounted && id == _reqId) setState(() => (_loading = false, _loadingMore = false));
    }
  }

  void _refilter(VoidCallback change) {
    setState(() {
      change();
      _selected = null;
    });
    _load();
  }

  static const _quickCategories = ['RESTAURANT', 'BAR', 'CONCERT_VENUE', 'NIGHTCLUB', 'CINEMA', 'MUSEUM', 'HOTEL', 'SPORT', 'TOILET'];

  PlaceQuery get _query => PlaceQuery(q: _q, category: _category, matchMyNeeds: _matchNeeds, dataset: _dataset);

  void _setMap(bool v) {
    setState(() {
      _map = v;
      _selected = null;
    });
    final s = ref.read(settingsProvider);
    ref.read(settingsProvider.notifier).update(s.copyWith(exploreMapFirst: v));
    // La carte charge davantage de lieux (200) que la liste paginée.
    if (v && _items.length < _total) _load();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Explorer'),
          actions: [
            IconButton(tooltip: 'Mes favoris', icon: const Icon(Icons.favorite_rounded), onPressed: () => context.push('/favorites')),
          ],
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.place_rounded), text: 'Lieux'),
            Tab(key: Key('tab-sorties'), icon: Icon(Icons.music_note_rounded), text: 'Sorties'),
          ]),
        ),
        body: TabBarView(physics: const NeverScrollableScrollPhysics(), children: [_placesTab(), const EventsBrowser()]),
      ),
    );
  }

  Widget _placesTab() {
    final p = context.palette;
    return Column(children: [
        const SizedBox(height: Space.s),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (v) => _refilter(() => _q = v.trim()),
            decoration: InputDecoration(
              labelText: 'Rechercher un lieu',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(tooltip: 'Lancer la recherche', icon: const Icon(Icons.arrow_forward_rounded), onPressed: () => _refilter(() => _q = _search.text.trim())),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
          child: Wrap(spacing: Space.s, runSpacing: Space.s, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'real', icon: Icon(Icons.public_rounded), tooltip: 'Lieux réels (Acceslibre, OpenStreetMap)', label: Text('Réels')),
                ButtonSegment(value: 'demo', icon: Icon(Icons.science_rounded), tooltip: 'Lieux fictifs de démonstration', label: Text('Démo')),
              ],
              selected: {_dataset},
              onSelectionChanged: (v) => _refilter(() {
                _dataset = v.first;
                _bounds = null;
              }),
            ),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.view_list_rounded), tooltip: 'Vue liste', label: Text('Liste')),
                ButtonSegment(value: true, icon: Icon(Icons.map_rounded), tooltip: 'Vue carte', label: Text('Carte')),
              ],
              selected: {_map},
              onSelectionChanged: (v) => _setMap(v.first),
            ),
          ]),
        ),
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            children: [
              FilterChip(
                avatar: Icon(Icons.accessibility_new_rounded, size: 18, color: _matchNeeds ? p.onPrimary : p.primary),
                label: const Text('Selon mes besoins'),
                selected: _matchNeeds,
                onSelected: (v) => _refilter(() => _matchNeeds = v),
              ),
              const SizedBox(width: Space.s),
              for (final c in _quickCategories) ...[
                ChoiceChip(
                  label: Text(categoryLabels[c]!),
                  selected: _category == c,
                  onSelected: (v) => _refilter(() => _category = v ? c : null),
                ),
                const SizedBox(width: Space.s),
              ],
            ],
          ),
        ),
        if (_bounds != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
            child: InputChip(
              avatar: const Icon(Icons.crop_free_rounded, size: 18),
              label: const Text('Limité à la zone choisie sur la carte'),
              onDeleted: () => _refilter(() => _bounds = null),
              deleteButtonTooltipMessage: 'Retirer la limite de zone',
            ),
          ),
        Expanded(child: _results()),
      ]);
  }

  Widget _results() {
    if (_loading && _items.isEmpty) {
      return Center(child: Semantics(label: 'Recherche des lieux', liveRegion: true, child: const CircularProgressIndicator()));
    }
    if (_error != null) return ErrorPanel(message: _error!, onRetry: _load);
    if (_items.isEmpty && !_map) {
      return SingleChildScrollView(
        child: EmptyState(
          icon: Icons.search_off_rounded,
          title: 'Aucun lieu trouvé',
          body: _bounds != null
              ? 'Aucun lieu dans cette zone. Déplacez la carte ou retirez la limite de zone.'
              : _dataset == 'real'
                  ? 'Les données réelles couvrent pour l’instant Nancy et Vandœuvre-lès-Nancy. Essayez une autre catégorie ou désactivez « Selon mes besoins ».'
                  : 'Essayez une autre catégorie ou désactivez le filtre « Selon mes besoins ».',
        ),
      );
    }
    return _map ? _immersiveMap(_items) : _list(_items);
  }

  /// Nombre affiché / total réel côté serveur : on ne laisse pas croire que la liste est complète.
  String _countLabel(int n) {
    final kind = _dataset == 'real' ? 'réels' : 'fictifs (démo)';
    return n < _total ? '$n sur $_total lieux $kind' : '$_total lieu(x) $kind';
  }

  Widget _list(List<PlaceSummary> items) {
    final p = context.palette;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl),
      itemCount: items.length + 2,
      separatorBuilder: (_, _) => const SizedBox(height: Space.s),
      itemBuilder: (context, i) {
        if (i == items.length + 1) {
          if (items.length >= _total) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: Space.s),
            child: OutlinedButton.icon(
              key: const Key('places-more'),
              onPressed: _loadingMore ? null : () => _load(more: true),
              icon: _loadingMore ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.expand_more_rounded),
              label: Text(_loadingMore ? 'Chargement…' : 'Afficher plus (${_total - items.length} restants)'),
            ),
          );
        }
        if (i == 0) {
          return Semantics(
            liveRegion: true,
            child: Text(
              '${_countLabel(items.length)}${_matchNeeds ? ', compatibles avec vos besoins connus' : ''}',
              style: TextStyle(color: p.muted),
            ),
          );
        }
        final pl = items[i - 1];
        return PlaceCard(place: pl, onTap: () => context.push('/places/${pl.id}'));
      },
    );
  }

  /// Carte plein cadre : légende repliable et aperçu du lieu sélectionné (au lieu d'ouvrir la fiche au premier toucher).
  Widget _immersiveMap(List<PlaceSummary> items) {
    final p = context.palette;
    final selected = _selected != null && items.any((x) => x.id == _selected!.id) ? _selected : null;
    return Stack(children: [
      Positioned.fill(
        child: ExploreMap(
          places: items,
          selectedId: selected?.id,
          onSelect: (pl) => setState(() => _selected = pl),
          onVisibleRegion: (b) {
            final first = _visible == null;
            _visible = b;
            if (first && mounted) setState(() {});
          },
        ),
      ),
      if (selected == null)
        Positioned(
          bottom: Space.m,
          left: 0,
          right: 0,
          child: Center(
            child: _Floating(
              child: TextButton.icon(
                key: const Key('search-area'),
                onPressed: _visible == null ? null : () => _refilter(() => _bounds = _visible),
                icon: const Icon(Icons.travel_explore_rounded),
                label: const Text('Rechercher dans cette zone'),
              ),
            ),
          ),
        ),
      Positioned(
        top: Space.s,
        left: Space.m,
        right: Space.m,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Flexible(
            child: _Floating(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(_countLabel(items.length), style: TextStyle(color: p.onSurface, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ),
          const Spacer(),
          _Floating(
            child: TextButton.icon(
              onPressed: () => setState(() => _legend = !_legend),
              icon: Icon(_legend ? Icons.close_rounded : Icons.legend_toggle_rounded),
              label: Text(_legend ? 'Masquer' : 'Légende'),
            ),
          ),
        ]),
      ),
      if (_legend)
        Positioned(
          top: 64,
          right: Space.m,
          child: _Floating(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Semantics(header: true, child: Text('Légende', style: Theme.of(context).textTheme.titleSmall)),
                const SizedBox(height: 6),
                for (final l in ['verified_accessible', 'declared_accessible', 'not_accessible', 'unknown', 'mixed'])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(width: 14, height: 14, decoration: BoxDecoration(color: mapLevel(p, l).$1, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2))),
                      const SizedBox(width: 8),
                      Text(mapLevel(p, l).$2),
                    ]),
                  ),
                const SizedBox(height: 4),
                Text('Touchez un point pour l’aperçu, un groupe chiffré pour zoomer.', style: TextStyle(color: p.muted, fontSize: 12.5)),
              ]),
            ),
          ),
        ),
      if (selected != null)
        Positioned(
          left: Space.m,
          right: Space.m,
          bottom: Space.m,
          child: _PlacePreview(place: selected, onClose: () => setState(() => _selected = null), onOpen: () => context.push('/places/${selected.id}')),
        ),
    ]);
  }
}

class _Floating extends StatelessWidget {
  final Widget child;
  const _Floating({required this.child});
  @override
  Widget build(BuildContext context) {
    final u = context.u;
    return Material(
      color: u.palette.surface,
      elevation: u.glass ? 3 : 0,
      shadowColor: Colors.black38,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.button), side: u.glass ? BorderSide.none : BorderSide(color: u.palette.outline, width: 2)),
      child: child,
    );
  }
}

/// Aperçu du lieu sélectionné sur la carte.
class _PlacePreview extends StatelessWidget {
  final PlaceSummary place;
  final VoidCallback onClose;
  final VoidCallback onOpen;
  const _PlacePreview({required this.place, required this.onClose, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final fs = place.freedomLabel;
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Lieu sélectionné',
      child: _Floating(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 72,
                child: PlaceHero(category: place.category, photoUrl: place.photoUrl, height: 72, borderRadius: BorderRadius.circular(16)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(place.name, style: t.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text('${categoryLabels[place.category] ?? place.category} · ${place.city}', style: TextStyle(color: p.muted)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    AccessBadge(level: place.accessLevel, compact: true),
                    ProvenanceBadge(provenance: place.provenance),
                  ]),
                ]),
              ),
              IconButton(tooltip: 'Fermer l’aperçu', icon: const Icon(Icons.close_rounded), onPressed: onClose),
            ]),
            if (fs != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(fs, style: TextStyle(color: p.muted))),
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, child: FilledButton(onPressed: onOpen, child: const Text('Voir la fiche'))),
          ]),
        ),
      ),
    );
  }
}
