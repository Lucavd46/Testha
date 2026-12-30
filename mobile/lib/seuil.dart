import 'package:flutter_riverpod/flutter_riverpod.dart';

/// main active la bêta. Les tests isolés historiques montent leur propre scope.
final seuilProvider = Provider<bool>((ref) => false);

/// Comparer par segment, y compris pour un lien Android ou une route encodée.
bool frozenPath(String location) {
  final segments = Uri.parse(location).pathSegments;
  if (segments.isEmpty) return false;
  final root = segments.first.toLowerCase();
  return const {'life', 'calendar', 'help', 'together', 'admin', 'homes', 'rooms', 'trips'}.contains(root) ||
      (root == 'assistant' && segments.length > 1 && segments[1].toLowerCase() == 'briefing');
}
