import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/notifications/push.dart';
import '../../core/notifications/together_alerts.dart';
import '../../core/settings/app_settings.dart';
import '../../router.dart';

/// Phrase courte pour un élément d'activité ; aucun extrait de message n'existe côté application.
String activityLabel(TogetherActivityItem i) => switch (i.kind) {
      'MESSAGE' => '${i.count} ${i.count > 1 ? 'nouveaux messages' : 'nouveau message'} de ${i.title}',
      'GROUP_MESSAGE' => '${i.count} ${i.count > 1 ? 'nouveaux messages' : 'nouveau message'} dans ${i.title}',
      'CONTACT_INVITE' => '${i.title} souhaite devenir votre contact',
      'GROUP_INVITE' => 'Invitation au groupe ${i.title}',
      'OUTING' => 'Sortie proposée : ${i.title}',
      'RIDE_REQUEST' => 'Une demande pour votre trajet, groupe ${i.title}',
      'POLL' => 'Sondage à compléter : ${i.title}',
      'CONSULT' => 'Dites quand vous êtes libre : ${i.title}',
      'MEET' => 'Dites quand vous pouvez : ${i.title}',
      'HELP_ASK' => '${i.title} vous demande une aide',
      'HELP_CHANGE' => 'Une date a changé pour l’aide à ${i.title}',
      'HELP_ANSWER' => '${i.title} a répondu pour votre aide',
      _ => i.title,
    };

/// Ce qui change à l'écran quand l'activité change (nul : pas encore chargée). Limité à un groupe si demandé.
String? activitySignature(TogetherActivity? a, {String? groupId}) =>
    a?.items.where((i) => groupId == null || i.groupId == groupId).map((i) => '${i.key}:${i.count}').join('|');

/// Activité Together (null : pas de profil, ou pas encore chargée). Rafraîchie tant que l'application est active.
class TogetherActivityController extends Notifier<TogetherActivity?> {
  Map<String, TogetherActivityItem>? _seen;
  bool _noProfile = false;
  int _session = 0;

  @override
  TogetherActivity? build() {
    // À la déconnexion, rien du compte précédent ne reste en mémoire.
    ref.listen(authProvider.select((a) => a.status), (_, status) {
      if (status == AuthStatus.signedIn) return;
      _session++;
      _seen = null;
      _noProfile = false;
      state = null;
    });
    return null;
  }

  /// [force] : après une action dans Together, même si aucun profil n'existait jusque-là.
  /// [resuming] : au retour dans l'application. Ce qui est arrivé entre-temps a déjà été annoncé par notification push.
  Future<void> refresh({bool force = false, bool resuming = false}) async {
    if (ref.read(authProvider).status != AuthStatus.signedIn || (_noProfile && !force)) return;
    final session = _session;
    final TogetherActivity next;
    try {
      next = await ref.read(repositoryProvider).togetherActivity();
    } catch (e) {
      if (!ref.mounted || session != _session) return;
      // Sans profil Together (404), on cesse d'interroger le serveur. Hors ligne, on garde le dernier état.
      final status = ApiException.from(e).status;
      if (status == 404) {
        _noProfile = true;
        state = null;
      } else if (status == 403) {
        // Accès suspendu ou à confirmer : rien d'ancien ne reste affiché, et le retour d'accès n'envoie pas de rafale.
        _seen = null;
        state = null;
      }
      return;
    }
    // Réponse arrivée après une déconnexion : elle appartient au compte précédent.
    if (!ref.mounted || session != _session) return;
    _noProfile = false;
    final before = _seen;
    _seen = {for (final i in next.items) i.key: i};
    state = next;
    if (before != null && !(resuming && ref.read(pushProvider).active)) {
      await _alert([for (final i in next.items) if (before[i.key] == null || i.at.isAfter(before[i.key]!.at)) i], next.prefs);
    }
  }

  Future<void> _alert(List<TogetherActivityItem> fresh, TogetherPrefs prefs) async {
    if (!ref.read(settingsProvider).togetherAlerts || prefs.isQuietAt(DateTime.now())) return;
    final active = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    // En arrière-plan, la notification push suffit : pas de doublon.
    if (!active && ref.read(pushProvider).active) return;
    final here = ref.read(routerProvider).state.uri.toString();
    final items = fresh.where((i) => !(active && i.route == here)).toList();
    if (items.isEmpty) return;
    final alerts = ref.read(togetherAlertsProvider);
    if (!prefs.showDetails) {
      await alerts.show('all', title: 'UNLIMITED', body: 'Du nouveau dans Together', details: false);
      return;
    }
    for (final i in items.take(3)) {
      await alerts.show(i.key, title: 'Freedom Together', body: activityLabel(i), details: true);
    }
  }
}

final togetherActivityProvider = NotifierProvider<TogetherActivityController, TogetherActivity?>(TogetherActivityController.new);

/// Rafraîchit l'activité à la connexion, au retour dans l'application, puis chaque minute.
/// Android peut suspendre l'application en arrière-plan : seules les notifications push, si elles sont acceptées, arrivent alors.
class TogetherWatcher extends ConsumerStatefulWidget {
  final Widget child;
  const TogetherWatcher({super.key, required this.child});
  @override
  ConsumerState<TogetherWatcher> createState() => _TogetherWatcherState();
}

class _TogetherWatcherState extends ConsumerState<TogetherWatcher> {
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(onResume: () => _refresh(resuming: true));
  late final Timer _timer = Timer.periodic(const Duration(seconds: 60), (_) => _refresh());

  StreamSubscription<void>? _push;

  void _refresh({bool resuming = false}) => unawaited(ref.read(togetherActivityProvider.notifier).refresh(resuming: resuming));

  @override
  void initState() {
    super.initState();
    _lifecycle;
    _timer;
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _refresh(); });
    unawaited(ref.read(pushProvider.notifier).refresh());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer.cancel();
    _push?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authProvider.select((a) => a.status), (_, status) {
      if (status == AuthStatus.signedIn) _refresh();
    });
    // Application ouverte : la notification push ne s'affiche pas, elle actualise l'écran sans attendre la minute suivante.
    ref.listen(pushProvider.select((p) => p.active), (_, active) {
      _push?.cancel();
      _push = active ? ref.read(pushGatewayProvider).received.listen((_) => _refresh()) : null;
    });
    return widget.child;
  }
}
