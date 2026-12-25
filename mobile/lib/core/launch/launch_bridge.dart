import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/autonomy/autonomy.dart' show shortcutCatalog, openRouteWith;
import '../../router.dart';
import '../auth/auth_controller.dart';
import '../settings/app_settings.dart';

/// Canal avec l'activité Android : un raccourci du widget d'écran d'accueil demande d'ouvrir un écran.
const launchChannel = MethodChannel('app.unlimited/launch');

/// Seuls les écrans du catalogue de raccourcis peuvent être ouverts de l'extérieur
/// (l'activité principale est exportée : une autre application pourrait envoyer n'importe quelle valeur).
bool isAllowedLaunchRoute(String? route) => route != null && shortcutCatalog.values.any((s) => s.route == route);

/// Raccourcis transmis au widget (trois premiers) et à l'appui long sur l'icône (quatre premiers) :
/// ceux que la personne a choisis et ordonnés dans l'application, sinon ceux d'origine.
List<Map<String, String>> systemShortcuts(List<String> chosen) {
  final ids = chosen.where(shortcutCatalog.containsKey).take(4).toList();
  return [
    for (final id in ids.isEmpty ? kDefaultShortcuts : ids) {'id': id, 'label': shortcutCatalog[id]!.label, 'route': shortcutCatalog[id]!.route},
  ];
}

class PendingLaunchRoute extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? route) => state = isAllowedLaunchRoute(route) ? route : null;
  String? take() {
    final r = state;
    state = null;
    return r;
  }
}

final pendingLaunchRouteProvider = NotifierProvider<PendingLaunchRoute, String?>(PendingLaunchRoute.new);

/// Reçoit les demandes du widget Android (démarrage à froid et application déjà ouverte)
/// et ouvre l'écran une fois la personne connectée (jamais avant la connexion ni pendant l'accueil).
class LaunchBridge extends ConsumerStatefulWidget {
  const LaunchBridge({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<LaunchBridge> createState() => _LaunchBridgeState();
}

class _LaunchBridgeState extends ConsumerState<LaunchBridge> {
  @override
  void initState() {
    super.initState();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    launchChannel.setMethodCallHandler((call) async {
      if (call.method == 'route') ref.read(pendingLaunchRouteProvider.notifier).set(call.arguments as String?);
    });
    launchChannel.invokeMethod<String>('takeRoute').then((r) {
      if (mounted) ref.read(pendingLaunchRouteProvider.notifier).set(r);
    }).catchError((Object _) {});
    _publish(ref.read(settingsProvider).shortcuts);
  }

  void _publish(List<String> shortcuts) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    launchChannel.invokeMethod<void>('setShortcuts', systemShortcuts(shortcuts)).catchError((Object _) {});
  }

  @override
  void dispose() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) launchChannel.setMethodCallHandler(null);
    super.dispose();
  }

  void _maybeOpen() {
    final auth = ref.read(authProvider);
    if (auth.status != AuthStatus.signedIn || auth.needsOnboarding) return;
    if (ref.read(pendingLaunchRouteProvider) == null) return;
    // Laisser le routeur terminer sa redirection (écran de démarrage → accueil) avant d'empiler l'écran.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ref.read(pendingLaunchRouteProvider.notifier).take();
      if (route != null) openRouteWith(ref.read(routerProvider), route);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(pendingLaunchRouteProvider, (_, _) => _maybeOpen());
    ref.listen(authProvider, (_, _) => _maybeOpen());
    ref.listen(settingsProvider.select((s) => s.shortcuts), (_, next) => _publish(next));
    return widget.child;
  }
}
