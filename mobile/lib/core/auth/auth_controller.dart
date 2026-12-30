import '../../seuil.dart';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../api/api_client.dart';
import '../launch/app_info.dart';
import '../launch/next_step.dart';
import '../notifications/reminders.dart';
import '../offline/offline_cache.dart';
import '../offline/private_files.dart';
import '../settings/app_settings.dart';
import 'onboarding_progress.dart';

enum AuthStatus { unknown, signedOut, signedIn }

class AuthState {
  final AuthStatus status;
  final String? displayName;
  /// Vrai après l'inscription, jusqu'à la fin de l'accueil (y compris si l'app a été fermée entre-temps).
  final bool needsOnboarding;
  const AuthState(this.status, {this.displayName, this.needsOnboarding = false});
}

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    ref.listen(sessionExpiredProvider, (_, _) {
      state = const AuthState(AuthStatus.signedOut);
      // Session révoquée (appareil perdu, par exemple) : même effacement que pour une déconnexion.
      unawaited(_wipeLocal());
    });
    _restore();
    return const AuthState(AuthStatus.unknown);
  }

  Future<void> _restore() async {
    ({String? access, String? refresh}) t = (access: null, refresh: null);
    try {
      t = await ref.read(tokenStorageProvider).read();
    } catch (_) {
      // Clé du téléphone perdue (sauvegarde restaurée, mise à jour) : se reconnecter vaut mieux qu'un écran de démarrage sans fin.
    }
    if (!ref.mounted || state.status != AuthStatus.unknown) return;
    if (ref.read(seuilProvider) && !ref.read(settingsProvider).demo && t.refresh == 'essai') {
      await ref.read(tokenStorageProvider).clear();
      await _wipeLocal();
      if (ref.mounted) state = const AuthState(AuthStatus.signedOut);
      return;
    }
    final signedIn = t.refresh != null;
    state = AuthState(signedIn ? AuthStatus.signedIn : AuthStatus.signedOut, needsOnboarding: signedIn && ref.read(onboardingProgressProvider).step != null);
  }

  Future<void> _save(Map<String, dynamic> r, {bool isNew = false}) async {
    if (isNew) await ref.read(onboardingProgressProvider).save('start');
    await ref.read(tokenStorageProvider).write(access: r['accessToken'] as String, refresh: r['refreshToken'] as String);
    state = AuthState(AuthStatus.signedIn, displayName: (r['user'] as Map?)?['displayName'] as String?, needsOnboarding: isNew);
  }

  Future<void> login(String email, String password) async {
    final r = await ref.read(apiProvider).post('/auth/login', {'email': email, 'password': password});
    await _save(r as Map<String, dynamic>);
  }

  /// Mode essai : aucune connexion, aucun compte ; données fictives embarquées dans l'application.
  Future<void> startDemo() async {
    if (!EnvPolicy.current.allowsServerOverride) return;
    if (ref.read(seuilProvider)) {
      if (state.status != AuthStatus.signedOut) return;
      ref.invalidate(demoServerProvider);
    } else {
      await _wipeLocal();
    }
    await ref.read(settingsProvider.notifier).update(ref.read(settingsProvider).copyWith(demo: true));
    await ref.read(tokenStorageProvider).write(access: 'essai', refresh: 'essai');
    state = const AuthState(AuthStatus.signedIn);
  }

  Future<void> _endDemo() async {
    final s = ref.read(settingsProvider);
    if (s.demo) await ref.read(settingsProvider.notifier).update(s.copyWith(demo: false));
  }

  /// Accueil terminé ou passé : il ne se rouvrira pas de lui-même.
  Future<void> onboardingDone() async {
    await ref.read(onboardingProgressProvider).clear();
    if (state.needsOnboarding) state = AuthState(state.status, displayName: state.displayName);
  }

  /// [minAge] : âge minimal que la personne vient de déclarer ; [privacyVersion] : version de « Vos données » qu'elle a lue.
  Future<void> register({required String email, required String password, required String displayName, required int minAge, String? privacyVersion, String? inviteCode}) async {
    final r = await ref.read(apiProvider).post('/auth/register', {
      'email': email,
      'password': password,
      'displayName': displayName,
      'acceptPrivacy': true,
      'confirmMinAge': minAge,
      'privacyVersion': ?privacyVersion,
      if (inviteCode != null && inviteCode.trim().isNotEmpty) 'inviteCode': inviteCode.trim(),
    });
    await _save(r as Map<String, dynamic>, isNew: true);
  }

  Future<void> logout() async {
    if (ref.read(isolatedTrialProvider)) {
      await forget();
      return;
    }
    final storage = ref.read(tokenStorageProvider);
    final t = await storage.read();
    if (t.refresh != null) {
      try {
        await ref.read(apiProvider).post('/auth/logout', {'refreshToken': t.refresh});
      } catch (_) {/* hors ligne : on efface quand même localement */}
    }
    await storage.clear();
    await _wipeLocal();
    await _endDemo();
    state = const AuthState(AuthStatus.signedOut);
  }

  /// Données personnelles locales (cache hors ligne, rappels programmés) : effacées à la déconnexion.
  Future<void> _wipeLocal() async {
    // Séparément : un échec sur l'un ne doit pas laisser l'autre en place.
    final steps = [ref.read(offlineCacheProvider).clear, ref.read(privateFilesProvider).clear, ref.read(reminderSchedulerProvider).cancelAll, ref.read(onboardingProgressProvider).clear];
    // Sans attendre : la réponse du téléphone ne doit jamais retenir la déconnexion.
    unawaited(clearSharedCopies());
    unawaited(clearNextStep());
    for (final step in steps) {
      try {
        await step();
      } catch (_) {}
    }
  }

  /// Après suppression du compte.
  Future<void> forget() async {
    if (ref.read(isolatedTrialProvider)) {
      await ref.read(tokenStorageProvider).clear();
      await ref.read(offlineCacheProvider).clear();
      await ref.read(privateFilesProvider).clear();
      await ref.read(reminderSchedulerProvider).cancelAll();
      state = const AuthState(AuthStatus.signedOut);
      await _endDemo();
      ref.invalidate(demoServerProvider);
      return;
    }
    await ref.read(tokenStorageProvider).clear();
    await _wipeLocal();
    await _endDemo();
    state = const AuthState(AuthStatus.signedOut);
  }
}

final authProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);
