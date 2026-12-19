import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import '../../core/api/models.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import 'map_cluster.dart';

/// Carte MapLibre + OpenStreetMap (tuiles OpenFreeMap, sans clé).
/// La carte est un complément : la liste reste l'accès principal, accessible au lecteur d'écran.
const kMapStyle = String.fromEnvironment('MAP_STYLE_URL', defaultValue: 'https://tiles.openfreemap.org/styles/liberty');
const kMapStyleDark = String.fromEnvironment('MAP_STYLE_DARK_URL', defaultValue: 'https://tiles.openfreemap.org/styles/dark');

/// Style de carte selon la luminosité du thème (carte sombre en mode sombre).
String mapStyleFor(Brightness b) => b == Brightness.dark ? kMapStyleDark : kMapStyle;

/// Couleur et libellé d'un niveau d'accessibilité sur la carte (la légende reprend exactement ces paires).
(Color, String) mapLevel(Palette p, String level) => switch (level) {
      'verified_accessible' => (p.verified, 'Accessible, vérifié'),
      'declared_accessible' || 'partial' => (p.declared, 'Déclaré ou partiel'),
      'not_accessible' => (p.danger, 'Non accessible'),
      'mixed' => (p.primary, 'Groupe de lieux (niveaux variés)'),
      _ => (p.unknown, 'Information inconnue'),
    };

typedef MapBounds = ({double s, double w, double n, double e});

class ExploreMap extends StatefulWidget {
  final List<PlaceSummary> places;
  final String? selectedId;
  final ValueChanged<PlaceSummary> onSelect;
  /// Zone visible après chaque déplacement de la carte (pour « Rechercher dans cette zone »).
  final ValueChanged<MapBounds>? onVisibleRegion;
  const ExploreMap({super.key, required this.places, required this.onSelect, this.selectedId, this.onVisibleRegion});
  @override
  State<ExploreMap> createState() => _ExploreMapState();
}

class _ExploreMapState extends State<ExploreMap> {
  MapLibreMapController? _c;
  bool _styleReady = false;
  final Map<String, PlaceCluster> _byCircle = {};
  final Map<String, PlaceCluster> _bySymbol = {};
  double _zoom = 12.5;
  double _drawnZoom = -1;
  bool _drawing = false;
  bool _redraw = false;

  String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  Future<void> _draw({bool fit = false}) async {
    final c = _c;
    if (c == null || !_styleReady) return;
    if (_drawing) {
      _redraw = true;
      return;
    }
    _drawing = true;
    try {
      final p = context.palette;
      if (fit && widget.places.isNotEmpty) await _fit();
      final clusters = clusterPlaces(widget.places, _zoom);
      _drawnZoom = _zoom;
      await c.clearCircles();
      await c.clearSymbols();
      _byCircle.clear();
      _bySymbol.clear();
      // Le lieu sélectionné est dessiné en dernier (au-dessus), plus grand, avec un anneau iris.
      bool isSel(PlaceCluster k) => k.isSingle && k.places.first.id == widget.selectedId;
      clusters.sort((a, b) => (isSel(a) ? 1 : 0) - (isSel(b) ? 1 : 0));
      for (final k in clusters) {
        final selected = isSel(k);
        final circle = await c.addCircle(CircleOptions(
          geometry: LatLng(k.latitude, k.longitude),
          circleRadius: k.isSingle ? (selected ? 14 : 9) : (14 + math.min(10, math.log(k.count) * 3)).toDouble(),
          circleColor: _hex(mapLevel(p, k.level).$1),
          circleStrokeColor: selected ? _hex(p.primary) : '#FFFFFF',
          circleStrokeWidth: selected ? 5 : (k.isSingle ? 2.5 : 3),
        ));
        _byCircle[circle.id] = k;
        if (!k.isSingle) {
          final sym = await c.addSymbol(SymbolOptions(
            geometry: LatLng(k.latitude, k.longitude),
            textField: '${k.count}',
            textSize: 13,
            textColor: '#FFFFFF',
            textHaloColor: '#000000',
            textHaloWidth: 0.6,
          ));
          _bySymbol[sym.id] = k;
        }
      }
    } finally {
      _drawing = false;
    }
    if (_redraw) {
      _redraw = false;
      await _draw();
    }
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
    } else {
      await _c?.moveCamera(CameraUpdate.newLatLngBounds(LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)), left: 40, right: 40, top: 120, bottom: 220));
    }
    _zoom = _c?.cameraPosition?.zoom ?? _zoom;
  }

  Future<void> _onIdle() async {
    final c = _c;
    if (c == null) return;
    _zoom = c.cameraPosition?.zoom ?? _zoom;
    if ((_zoom - _drawnZoom).abs() >= 0.5) _draw();
    if (widget.onVisibleRegion != null) {
      final r = await c.getVisibleRegion();
      widget.onVisibleRegion!((s: r.southwest.latitude, w: r.southwest.longitude, n: r.northeast.latitude, e: r.northeast.longitude));
    }
  }

  void _onTap(Circle circle) => _tapCluster(_byCircle[circle.id]);
  void _onSymbolTap(Symbol s) => _tapCluster(_bySymbol[s.id]);

  void _tapCluster(PlaceCluster? k) {
    if (k == null) return;
    if (k.isSingle) {
      widget.onSelect(k.places.first);
    } else {
      // Toucher un groupe zoome dessus (et le sépare) plutôt que d'ouvrir une liste.
      _c?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(k.latitude, k.longitude), math.min(18, _zoom + 2)));
    }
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
    _c?.onCircleTapped.remove(_onTap);
    _c?.onSymbolTapped.remove(_onSymbolTap);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final first = widget.places.isNotEmpty ? widget.places.first : null;
    final style = mapStyleFor(Theme.of(context).brightness);
    return Semantics(
      label: 'Carte de ${widget.places.length} lieux. La vue liste offre les mêmes informations.',
      child: MapLibreMap(
        key: ValueKey(style),
        styleString: style,
        trackCameraPosition: true,
        // Ordre des couches, du bas vers le haut : le nombre d'un groupe s'affiche au-dessus de son cercle.
        annotationOrder: const [AnnotationType.fill, AnnotationType.line, AnnotationType.circle, AnnotationType.symbol],
        annotationConsumeTapEvents: const [AnnotationType.symbol, AnnotationType.circle],
        initialCameraPosition: CameraPosition(target: LatLng(first?.latitude ?? 48.6921, first?.longitude ?? 6.1844), zoom: 12.5),
        onMapCreated: (c) {
          _c = c;
          _styleReady = false;
          c.onCircleTapped.add(_onTap);
          c.onSymbolTapped.add(_onSymbolTap);
        },
        onStyleLoadedCallback: () {
          _styleReady = true;
          _draw(fit: true);
        },
        onCameraIdle: _onIdle,
        myLocationEnabled: false,
        compassEnabled: true,
        attributionButtonPosition: AttributionButtonPosition.bottomLeft,
      ),
    );
  }
}
