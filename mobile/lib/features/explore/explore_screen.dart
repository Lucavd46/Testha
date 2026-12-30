import '../../seuil.dart';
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
  Object? _error;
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
        setState(() => _error = e);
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

  PlaceQuery get _query => PlaceQuery(q: _q, city: ref.read(seuilProvider) && _dataset == 'real' ? 'Nancy' : null, category: _category, matchMyNeeds: _matchNeeds, dataset: _dataset);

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
          title: const BarTitle('Explorer'),
          actions: [
            IconButton(tooltip: 'Mes favoris', icon: const Icon(Icons.favorite_rounded), onPressed: () => context.push('/favorites')),
          ],
          bottom: const TabBar(tabs: [
            Tab(text: 'Lieux'),
            Tab(key: Key('tab-sorties'), text: 'Sorties'),
          ]),
        ),
        body: TabBarView(physics: const NeverScrollableScrollPhysics(), children: [_placesTab(), const EventsBrowser()]),
      ),
    );
  }

  int get _activeFilters => (_category == null ? 0 : 1) + (_matchNeeds ? 1 : 0) + (_bounds == null ? 0 : 1);

  void _clearFilters() => _refilter(() {
        _category = null;
        _matchNeeds = false;
        _bounds = null;
      });

  Future<void> _filters() => showFilterSheet(
        context,
        canClear: () => _activeFilters > 0,
        onClear: _clearFilters,
        groups: (refresh) => [
          if (context.simplified) ...[
            FilterGroup<bool>(title: 'Affichage', options: const [(false, 'Liste'), (true, 'Carte')], selected: _map, onChanged: (v) => refresh(() => _setMap(v ?? _map))),
            FilterGroup<bool>(title: 'Compatibilité', options: const [(true, 'Selon mes besoins')], selected: _matchNeeds ? true : null, onChanged: (v) => refresh(() => _refilter(() => _matchNeeds = v ?? false))),
          ],
          FilterGroup<String>(
            title: 'Type de lieu',
            options: [for (final c in _quickCategories) (c, categoryLabels[c]!)],
            selected: _category,
            onChanged: (v) => refresh(() => _refilter(() => _category = v)),
          ),
          if (!ref.read(seuilProvider)) FilterGroup<String>(
            title: 'Données',
            options: const [('real', 'Réels'), ('demo', 'Démo')],
            selected: _dataset,
            onChanged: (v) => refresh(() => _refilter(() {
                  _dataset = v ?? _dataset;
                  _bounds = null;
                })),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: Text(
              ref.read(seuilProvider) && _dataset == 'real' ? 'Nancy uniquement · Accessibilité à vérifier sur place.' : _dataset == 'real' ? 'Lieux réels : Acceslibre et OpenStreetMap, à Nancy et Vandœuvre-lès-Nancy.' : 'Lieux fictifs, pour essayer l’application.',
              style: TextStyle(color: context.palette.muted),
            ),
          ),
        ],
      );

  Widget _header() {
    final p = context.palette;
    final simple = context.simplified;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (ref.read(seuilProvider))
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
          child: Text(_dataset == 'real' ? 'Nancy · Accès à vérifier pour chaque lieu' : 'Mode essai · Lieux fictifs'),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.xs),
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
      if (!simple)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(spacing: Space.s, crossAxisAlignment: WrapCrossAlignment.center, children: [
              FilterButton(active: _activeFilters, onPressed: _filters),
              FilterChip(
                avatar: Icon(Icons.accessibility_new_rounded, size: 18, color: _matchNeeds ? p.onPrimary : p.primary),
                showCheckmark: false,
                label: const Text('Selon mes besoins'),
                labelStyle: TextStyle(color: _matchNeeds ? p.onPrimary : p.onSurface),
                selected: _matchNeeds,
                onSelected: (v) => _refilter(() => _matchNeeds = v),
              ),
              if (_bounds != null)
                InputChip(
                  avatar: const Icon(Icons.crop_free_rounded, size: 18),
                  label: const Text('Zone de la carte'),
                  onDeleted: () => _refilter(() => _bounds = null),
                  deleteButtonTooltipMessage: 'Retirer la limite de zone',
                ),
            ]),
          ),
        ),
    ]);
  }

  Widget _placesTab() {
    final simple = context.simplified;
    return Column(children: [
      Expanded(
        child: _map
            // Carte : l'en-tête garde au plus la moitié de la hauteur (texte 200 %, petit écran).
            ? LayoutBuilder(
                builder: (context, c) => Column(children: [
                  ConstrainedBox(constraints: BoxConstraints(maxHeight: c.maxHeight / 2), child: SingleChildScrollView(child: _header())),
                  Expanded(child: _results()),
                ]),
              )
            // Liste : l'en-tête défile avec les lieux et leur laisse toute la place.
            : _list(_items),
      ),
      // À portée de pouce : le choix le plus fréquent, ou en affichage simplifié l'unique grand bouton.
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
        child: simple
            ? PrimaryAction(icon: Icons.tune_rounded, label: 'Choisir les filtres', onPressed: _filters)
            : SizedBox(
                width: double.infinity,
                child: SegmentChoice<bool>(options: const [(false, 'Liste'), (true, 'Carte')], selected: _map, onChanged: _setMap),
              ),
      ),
    ]);
  }

  /// Ce qui remplace la liste : attente, échec, rien à montrer. Null s'il y a des lieux.
  Widget? _state() {
    if (_loading && _items.isEmpty) {
      return const Skeleton(label: 'Recherche des lieux');
    }
    if (_error != null) return ErrorPanel.from(_error!, onRetry: _load);
    if (_items.isEmpty && !_map) {
      return EmptyState(
          icon: Icons.search_off_rounded,
          title: 'Aucun lieu trouvé',
          body: _bounds != null
              ? 'Aucun lieu dans cette zone. Déplacez la carte ou retirez la limite de zone.'
              : _dataset == 'real'
                  ? ref.read(seuilProvider) ? 'Aucun résultat à Nancy. Essayez une autre catégorie ou retirez un filtre.' : 'Les données réelles couvrent pour l’instant Nancy et Vandœuvre-lès-Nancy. Essayez une autre catégorie ou désactivez « Selon mes besoins ».'
                  : 'Essayez une autre catégorie ou désactivez le filtre « Selon mes besoins ».',
          action: _activeFilters == 0 ? null : FilledButton.icon(onPressed: _clearFilters, icon: const Icon(Icons.filter_alt_off_rounded), label: const Text('Effacer les filtres')),
      );
    }
    return null;
  }

  Widget _results() => switch (_state()) { final w? => SingleChildScrollView(child: w), null => _immersiveMap(_items) };

  /// Nombre affiché / total réel côté serveur : on ne laisse pas croire que la liste est complète.
  String _countLabel(int n) {
    final real = _dataset == 'real';
    final all = plural(_total, real ? 'lieu réel' : 'lieu fictif (démo)', real ? 'lieux réels' : 'lieux fictifs (démo)');
    return n < _total ? '$n sur $all' : all;
  }

  Widget _list(List<PlaceSummary> items) {
    final p = context.palette;
    final state = _state();
    final more = items.length < _total;
    return ListView.builder(
      key: const PageStorageKey('places-list'),
      padding: const EdgeInsets.only(bottom: Space.m),
      itemCount: state != null ? 2 : items.length + 2 + (more ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == 0) return _header();
        if (state != null) return state;
        const side = EdgeInsets.symmetric(horizontal: Space.m);
        if (i == 1) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: Semantics(
              liveRegion: true,
              child: Text(
                '${_countLabel(items.length)}${_category == null ? '' : ' · ${categoryLabels[_category]}'}${_matchNeeds ? ', compatibles avec vos besoins connus' : ''}',
                style: TextStyle(color: p.muted),
              ),
            ),
          );
        }
        if (i == items.length + 2) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: OutlinedButton.icon(
              key: const Key('places-more'),
              onPressed: _loadingMore ? null : () => _load(more: true),
              icon: _loadingMore ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.expand_more_rounded),
              label: Text(_loadingMore ? 'Chargement…' : 'Afficher plus (${plural(_total - items.length, 'restant')})'),
            ),
          );
        }
        final pl = items[i - 2];
        return Padding(
          padding: side,
          child: Column(children: [
            if (i > 2) const Divider(),
            PlaceCard(place: pl, flat: true, onTap: () => context.push('/places/${pl.id}')),
          ]),
        );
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
