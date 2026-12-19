import 'dart:math' as math;
import '../../core/api/models.dart';

/// Groupe de lieux proches à un niveau de zoom donné (un seul lieu = marqueur individuel).
class PlaceCluster {
  final List<PlaceSummary> places;
  final double latitude;
  final double longitude;
  const PlaceCluster(this.places, this.latitude, this.longitude);
  bool get isSingle => places.length == 1;
  int get count => places.length;

  /// Niveau d'accessibilité dominant, prudent : on n'affiche « vérifié » que si tous le sont.
  String get level {
    if (isSingle) return places.first.accessLevel;
    final levels = places.map((p) => p.accessLevel).toSet();
    if (levels.length == 1) return levels.first;
    return 'mixed';
  }
}

/// Projection Web Mercator en pixels (tuiles de 512 px, comme MapLibre).
(double, double) _project(double lat, double lon, double zoom) {
  final scale = 512 * math.pow(2, zoom).toDouble();
  final x = (lon + 180) / 360 * scale;
  final s = math.sin(lat.clamp(-85.05, 85.05) * math.pi / 180);
  final y = (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * scale;
  return (x, y);
}

/// Regroupement glouton par distance en pixels (déterministe : ordre d'entrée conservé).
/// Au-delà de [maxZoom], aucun regroupement : chaque lieu reste sélectionnable.
List<PlaceCluster> clusterPlaces(List<PlaceSummary> places, double zoom, {double radiusPx = 44, double maxZoom = 16}) {
  if (zoom >= maxZoom) return [for (final p in places) PlaceCluster([p], p.latitude, p.longitude)];
  final pts = [for (final p in places) _project(p.latitude, p.longitude, zoom)];
  final used = List<bool>.filled(places.length, false);
  final out = <PlaceCluster>[];
  final r2 = radiusPx * radiusPx;
  for (var i = 0; i < places.length; i++) {
    if (used[i]) continue;
    used[i] = true;
    final members = [places[i]];
    for (var j = i + 1; j < places.length; j++) {
      if (used[j]) continue;
      final dx = pts[i].$1 - pts[j].$1, dy = pts[i].$2 - pts[j].$2;
      if (dx * dx + dy * dy <= r2) {
        used[j] = true;
        members.add(places[j]);
      }
    }
    final lat = members.map((m) => m.latitude).reduce((a, b) => a + b) / members.length;
    final lon = members.map((m) => m.longitude).reduce((a, b) => a + b) / members.length;
    out.add(PlaceCluster(members, lat, lon));
  }
  return out;
}
