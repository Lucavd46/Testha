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
  late bool _map = ref.read(settingsProvider).exploreMapFirst;

  static const _quickCategories = ['RESTAURANT', 'BAR', 'CONCERT_VENUE', 'NIGHTCLUB', 'CINEMA', 'MUSEUM', 'HOTEL', 'SPORT', 'TOILET'];

  PlaceQuery get _query => PlaceQuery(q: _q, category: _category, matchMyNeeds: _matchNeeds);

  @override
  Widget build(BuildContext context) {
    final places = ref.watch(placesProvider(_query));
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Explorer'),
        actions: [
          IconButton(tooltip: 'Mes favoris', icon: const Icon(Icons.favorite_rounded), onPressed: () => context.push('/favorites')),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (v) => setState(() => _q = v.trim()),
            decoration: InputDecoration(
              labelText: 'Rechercher un lieu',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(tooltip: 'Lancer la recherche', icon: const Icon(Icons.arrow_forward_rounded), onPressed: () => setState(() => _q = _search.text.trim())),
            ),
          ),
        ),
        SizedBox(
          height: 60,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            children: [
              FilterChip(
                avatar: Icon(Icons.accessibility_new_rounded, size: 18, color: _matchNeeds ? p.onPrimary : p.primary),
                label: const Text('Selon mes besoins'),
                selected: _matchNeeds,
                onSelected: (v) => setState(() => _matchNeeds = v),
              ),
              const SizedBox(width: Space.s),
              for (final c in _quickCategories) ...[
                ChoiceChip(
                  label: Text(categoryLabels[c]!),
                  selected: _category == c,
                  onSelected: (v) => setState(() => _category = v ? c : null),
                ),
                const SizedBox(width: Space.s),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.view_list_rounded), tooltip: 'Vue liste', label: Text('Liste')),
                ButtonSegment(value: true, icon: Icon(Icons.map_rounded), tooltip: 'Vue carte', label: Text('Carte')),
              ],
              selected: {_map},
              onSelectionChanged: (v) {
                setState(() => _map = v.first);
                final s = ref.read(settingsProvider);
                ref.read(settingsProvider.notifier).update(s.copyWith(exploreMapFirst: _map));
              },
            ),
          ),
        ),
        Expanded(
          child: AsyncView<List<PlaceSummary>>(
            value: places,
            onRetry: () => ref.invalidate(placesProvider(_query)),
            loadingLabel: 'Recherche des lieux',
            builder: (items) {
              if (items.isEmpty) {
                return const EmptyState(icon: Icons.search_off_rounded, title: 'Aucun lieu trouvé', body: 'Essayez une autre catégorie ou désactivez le filtre « Selon mes besoins ».');
              }
              if (_map) {
                return Padding(
                  padding: const EdgeInsets.all(Space.m),
                  child: ExploreMap(places: items, onSelect: (pl) => context.push('/places/${pl.id}')),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl),
                itemCount: items.length + 1,
                separatorBuilder: (_, _) => const SizedBox(height: Space.s),
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return Semantics(
                      liveRegion: true,
                      child: Text('${items.length} lieu(x)${_matchNeeds ? ' compatibles avec vos besoins connus' : ''}', style: TextStyle(color: p.muted)),
                    );
                  }
                  final pl = items[i - 1];
                  return PlaceCard(place: pl, onTap: () => context.push('/places/${pl.id}'));
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
