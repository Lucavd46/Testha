import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import '../../core/api/models.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';

/// Carte MapLibre + OpenStreetMap (tuiles OpenFreeMap, sans clé).
/// La carte est un complément : la liste reste l'accès principal, accessible au lecteur d'écran.
const kMapStyle = String.fromEnvironment('MAP_STYLE_URL', defaultValue: 'https://tiles.openfreemap.org/styles/liberty');

/// Couleur et libellé d'un niveau d'accessibilité sur la carte (la légende reprend exactement ces paires).
(Color, String) mapLevel(Palette p, String level) => switch (level) {
      'verified_accessible' => (p.verified, 'Accessible, vérifié'),
      'declared_accessible' || 'partial' => (p.declared, 'Déclaré ou partiel'),
      'not_accessible' => (p.danger, 'Non accessible'),
      _ => (p.unknown, 'Information inconnue'),
    };

class ExploreMap extends StatefulWidget {
  final List<PlaceSummary> places;
  final String? selectedId;
  final ValueChanged<PlaceSummary> onSelect;
  const ExploreMap({super.key, required this.places, required this.onSelect, this.selectedId});
  @override
  State<ExploreMap> createState() => _ExploreMapState();
}

class _ExploreMapState extends State<ExploreMap> {
  MapLibreMapController? _c;
  bool _styleReady = false;
  final Map<String, PlaceSummary> _byCircle = {};

  String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  Future<void> _draw({bool fit = false}) async {
    final c = _c;
    if (c == null || !_styleReady) return;
    final p = context.palette;
    await c.clearCircles();
    _byCircle.clear();
    // Le lieu sélectionné est dessiné en dernier (au-dessus), plus grand, avec un anneau iris.
    final ordered = [...widget.places]..sort((a, b) => (a.id == widget.selectedId ? 1 : 0) - (b.id == widget.selectedId ? 1 : 0));
    for (final pl in ordered) {
      final selected = pl.id == widget.selectedId;
      final circle = await c.addCircle(CircleOptions(
        geometry: LatLng(pl.latitude, pl.longitude),
        circleRadius: selected ? 14 : 9,
        circleColor: _hex(mapLevel(p, pl.accessLevel).$1),
        circleStrokeColor: selected ? _hex(p.primary) : '#FFFFFF',
        circleStrokeWidth: selected ? 5 : 2.5,
      ));
      _byCircle[circle.id] = pl;
    }
    if (fit && widget.places.isNotEmpty) await _fit();
  }

  Future<void> _fit() async {
    final ps = widget.places;
    var s = ps.first.latitude, n = s, w = ps.first.longitude, e = w;
    for (final pl in ps) {
      s = math.min(s, pl.latitude);
      n = math.max(n, pl.latitude);
      w = math.min(w, pl.longitude);
      e = math.max(e, pl.longitude);
    }
    if ((n - s).abs() < 0.002 && (e - w).abs() < 0.002) {
      await _c?.moveCamera(CameraUpdate.newLatLngZoom(LatLng(s, w), 15));
      return;
    }
    await _c?.moveCamera(CameraUpdate.newLatLngBounds(LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)), left: 40, right: 40, top: 120, bottom: 220));
  }

  @override
  void didUpdateWidget(covariant ExploreMap old) {
    super.didUpdateWidget(old);
    if (old.places != widget.places) {
      _draw(fit: true);
    } else if (old.selectedId != widget.selectedId) {
      _draw();
      final sel = widget.places.where((p) => p.id == widget.selectedId).firstOrNull;
      if (sel != null) _c?.animateCamera(CameraUpdate.newLatLng(LatLng(sel.latitude, sel.longitude)));
    }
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
      label: 'Carte de ${widget.places.length} lieux. La vue liste offre les mêmes informations.',
      child: MapLibreMap(
        styleString: kMapStyle,
        initialCameraPosition: CameraPosition(target: LatLng(first?.latitude ?? 48.6921, first?.longitude ?? 6.1844), zoom: 12.5),
        onMapCreated: (c) {
          _c = c;
          c.onCircleTapped.add((circle) {
            final pl = _byCircle[circle.id];
            if (pl != null) widget.onSelect(pl);
          });
        },
        onStyleLoadedCallback: () {
          _styleReady = true;
          _draw(fit: true);
        },
        myLocationEnabled: false,
        compassEnabled: true,
        attributionButtonPosition: AttributionButtonPosition.bottomLeft,
      ),
    );
  }
}
