import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/auth/auth_controller.dart';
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
      _ => i.title,
    };

/// Activité Together (null : pas de profil, ou pas encore chargée). Rafraîchie tant que l'application est active.
class TogetherActivityController extends Notifier<TogetherActivity?> {
  Map<String, TogetherActivityItem>? _seen;
  bool _noProfile = false;

  @override
  TogetherActivity? build() {
    // À la déconnexion, rien du compte précédent ne reste en mémoire.
    ref.listen(authProvider.select((a) => a.status), (_, status) {
      if (status == AuthStatus.signedIn) return;
      _seen = null;
      _noProfile = false;
      state = null;
    });
    return null;
  }

  /// [force] : après une action dans Together, même si aucun profil n'existait jusque-là.
  Future<void> refresh({bool force = false}) async {
    if (ref.read(authProvider).status != AuthStatus.signedIn || (_noProfile && !force)) return;
    final TogetherActivity next;
    try {
      next = await ref.read(repositoryProvider).togetherActivity();
    } catch (e) {
      if (!ref.mounted) return;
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
    if (!ref.mounted) return;
    _noProfile = false;
    final before = _seen;
    _seen = {for (final i in next.items) i.key: i};
    state = next;
    if (before != null) {
      await _alert([for (final i in next.items) if (before[i.key] == null || i.at.isAfter(before[i.key]!.at)) i], next.prefs);
    }
  }

  Future<void> _alert(List<TogetherActivityItem> fresh, TogetherPrefs prefs) async {
    if (!ref.read(settingsProvider).togetherAlerts || prefs.isQuietAt(DateTime.now())) return;
    final active = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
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
/// Android peut suspendre l'application en arrière-plan : sans service de push, aucune alerte n'arrive alors.
class TogetherWatcher extends ConsumerStatefulWidget {
  final Widget child;
  const TogetherWatcher({super.key, required this.child});
  @override
  ConsumerState<TogetherWatcher> createState() => _TogetherWatcherState();
}

class _TogetherWatcherState extends ConsumerState<TogetherWatcher> {
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(onResume: _refresh);
  late final Timer _timer = Timer.periodic(const Duration(seconds: 60), (_) => _refresh());

  void _refresh() => unawaited(ref.read(togetherActivityProvider.notifier).refresh());

  @override
  void initState() {
    super.initState();
    _lifecycle;
    _timer;
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _refresh(); });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authProvider.select((a) => a.status), (_, status) {
      if (status == AuthStatus.signedIn) _refresh();
    });
    return widget.child;
  }
}
