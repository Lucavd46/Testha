import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import '../../core/api/models.dart';
import '../../design/theme.dart';

/// Carte MapLibre + OpenStreetMap (tuiles OpenFreeMap, sans clé).
/// La carte est un complément : la liste reste l'accès principal, accessible au lecteur d'écran.
const kMapStyle = String.fromEnvironment('MAP_STYLE_URL', defaultValue: 'https://tiles.openfreemap.org/styles/liberty');

class ExploreMap extends StatefulWidget {
  final List<PlaceSummary> places;
  final ValueChanged<PlaceSummary> onSelect;
  const ExploreMap({super.key, required this.places, required this.onSelect});
  @override
  State<ExploreMap> createState() => _ExploreMapState();
}

class _ExploreMapState extends State<ExploreMap> {
  MapLibreMapController? _c;
  final Map<String, PlaceSummary> _byCircle = {};

  String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  Future<void> _draw() async {
    final c = _c;
    if (c == null) return;
    final p = context.palette;
    await c.clearCircles();
    _byCircle.clear();
    for (final pl in widget.places) {
      final color = switch (pl.accessLevel) {
        'verified_accessible' => p.verified,
        'declared_accessible' || 'partial' => p.declared,
        'not_accessible' => p.danger,
        _ => p.unknown,
      };
      final circle = await c.addCircle(CircleOptions(
        geometry: LatLng(pl.latitude, pl.longitude),
        circleRadius: 11,
        circleColor: _hex(color),
        circleStrokeColor: '#FFFFFF',
        circleStrokeWidth: 3,
      ));
      _byCircle[circle.id] = pl;
    }
  }

  @override
  void didUpdateWidget(covariant ExploreMap old) {
    super.didUpdateWidget(old);
    if (old.places != widget.places) _draw();
  }

  @override
  void dispose() {
    _c?.onCircleTapped.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final first = widget.places.isNotEmpty ? widget.places.first : null;
    return Semantics(
      label: 'Carte de ${widget.places.length} lieux. La liste offre les mêmes informations.',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: MapLibreMap(
          styleString: kMapStyle,
          initialCameraPosition: CameraPosition(target: LatLng(first?.latitude ?? 48.8566, first?.longitude ?? 2.3522), zoom: 12),
          onMapCreated: (c) {
            _c = c;
            c.onCircleTapped.add((circle) {
              final pl = _byCircle[circle.id];
              if (pl != null) widget.onSelect(pl);
            });
          },
          onStyleLoadedCallback: _draw,
          myLocationEnabled: false,
          compassEnabled: true,
        ),
      ),
    );
  }
}
