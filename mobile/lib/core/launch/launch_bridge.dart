import '../../seuil.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/autonomy/autonomy.dart' show shortcutCatalog, openRouteWith;
import '../../features/homes/home_forms.dart' show sharedAdProvider;
import '../../design/widgets/common.dart' show showMessage;
import '../../router.dart';
import '../api/api_client.dart' show tokenStorageProvider;
import '../auth/auth_controller.dart';
import '../settings/app_settings.dart';
import 'next_step.dart';

/// Canal avec l'activité Android : un raccourci du widget d'écran d'accueil demande d'ouvrir un écran.
const launchChannel = MethodChannel('app.unlimited/launch');

/// Seuls les écrans du catalogue de raccourcis peuvent être ouverts de l'extérieur
/// (l'activité principale est exportée : une autre application pourrait envoyer n'importe quelle valeur).
bool isAllowedLaunchRoute(String? route) => route != null && shortcutCatalog.values.any((s) => s.route == route);

/// Raccourcis transmis au widget (trois premiers) et à l'appui long sur l'icône (quatre premiers) :
/// ceux que la personne a choisis et ordonnés dans l'application, sinon ceux d'origine.
List<Map<String, String>> systemShortcuts(List<String> chosen, {bool beta = false}) {
  if (beta) {
    final active = chosen.where((id) => shortcutCatalog.containsKey(id) && !frozenPath(shortcutCatalog[id]!.route)).toList();
    return systemShortcuts(active.isEmpty ? const ['planner', 'outing', 'pass'] : active);
  }
  final ids = chosen.where(shortcutCatalog.containsKey).take(4).toList();
  return [
    for (final id in ids.isEmpty ? kDefaultShortcuts : ids) {'id': id, 'label': shortcutCatalog[id]!.label, 'route': shortcutCatalog[id]!.route},
  ];
}

/// Écran demandé. [account] : compte pour lequel le widget « Prochaine étape » l'avait préparé.
typedef LaunchRequest = ({String route, String? account});

/// Le plan d'une personne ne s'ouvre qu'avec le compte qui l'a transmis au widget ; le serveur revérifie ensuite les droits.
LaunchRequest? launchRequestOf(Object? raw) {
  final (route, account) = raw is Map ? (raw['route'] as String?, raw['account'] as String?) : (raw as String?, null);
  if (route == null) return null;
  final plan = account != null && RegExp(r'^/plans/[A-Za-z0-9-]{1,60}$').hasMatch(route);
  return plan || isAllowedLaunchRoute(route) ? (route: route, account: account) : null;
}

class PendingLaunchRoute extends Notifier<LaunchRequest?> {
  @override
  LaunchRequest? build() => null;
  void set(Object? raw) => state = launchRequestOf(raw);
  LaunchRequest? take() {
    final r = state;
    state = null;
    return r;
  }
}

final pendingLaunchRouteProvider = NotifierProvider<PendingLaunchRoute, LaunchRequest?>(PendingLaunchRoute.new);

/// Reçoit les demandes du widget Android (démarrage à froid et application déjà ouverte)
/// et ouvre l'écran une fois la personne connectée (jamais avant la connexion ni pendant l'accueil).
class LaunchBridge extends ConsumerStatefulWidget {
  const LaunchBridge({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<LaunchBridge> createState() => _LaunchBridgeState();
}

class _LaunchBridgeState extends ConsumerState<LaunchBridge> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    launchChannel.setMethodCallHandler((call) async {
      if (call.method == 'route') ref.read(pendingLaunchRouteProvider.notifier).set(call.arguments);
      if (call.method == 'text') ref.read(sharedAdProvider.notifier).set(call.arguments as String?);
    });
    launchChannel.invokeMethod<Object>('takeRoute').then((r) {
      if (mounted) ref.read(pendingLaunchRouteProvider.notifier).set(r);
    }).catchError((Object _) {});
    launchChannel.invokeMethod<String>('takeText').then((t) {
      if (mounted && t != null) ref.read(sharedAdProvider.notifier).set(t);
    }).catchError((Object _) {});
    _publish(ref.read(settingsProvider).shortcuts);
    WidgetsBinding.instance.addObserver(this);
  }

  /// Le widget est relu au retour dans l'application et quand on la quitte : c'est là qu'il va être regardé.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed || state == AppLifecycleState.hidden) _syncNextStep();
  }

  void _syncNextStep() {
    if (ref.read(authProvider).status == AuthStatus.signedIn) unawaited(ref.read(nextStepWidgetProvider).sync());
  }

  void _publish(List<String> shortcuts) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    launchChannel.invokeMethod<void>('setShortcuts', systemShortcuts(shortcuts, beta: ref.read(seuilProvider))).catchError((Object _) {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) launchChannel.setMethodCallHandler(null);
    super.dispose();
  }

  void _maybeOpen() {
    final auth = ref.read(authProvider);
    if (auth.status != AuthStatus.signedIn || auth.needsOnboarding) return;
    if (ref.read(pendingLaunchRouteProvider) == null && ref.read(sharedAdProvider) == null) return;
    // Laisser le routeur terminer sa redirection (écran de démarrage → accueil) avant d'empiler l'écran.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ref.read(pendingLaunchRouteProvider.notifier).take();
      if (route != null) unawaited(_open(route));
      // Annonce partagée : le formulaire la montre, la personne décide.
      if (!ref.read(seuilProvider) && ref.read(sharedAdProvider) != null) ref.read(routerProvider).push('/homes/new');
    });
  }

  Future<void> _open(LaunchRequest r) async {
    if (r.account != null && r.account != await currentAccount(ref.read(tokenStorageProvider))) {
      if (!mounted) return;
      final at = ref.read(routerProvider).routerDelegate.navigatorKey.currentContext;
      if (at != null && at.mounted) showMessage(at, 'Ce raccourci venait d’un autre compte. Rien n’a été ouvert.');
      return;
    }
    if (mounted) openRouteWith(ref.read(routerProvider), r.route);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(pendingLaunchRouteProvider, (_, _) => _maybeOpen());
    ref.listen(sharedAdProvider, (_, text) => text == null ? null : _maybeOpen());
    ref.listen(authProvider, (was, now) {
      _maybeOpen();
      if (now.status != AuthStatus.signedIn || was?.status == AuthStatus.signedIn) return;
      _syncNextStep();
    });
    ref.listen(settingsProvider.select((s) => s.shortcuts), (_, next) => _publish(next));
    return widget.child;
  }
}
