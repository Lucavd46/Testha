import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../api/api_client.dart';
import '../notifications/reminders.dart';
import '../offline/offline_cache.dart';

enum AuthStatus { unknown, signedOut, signedIn }

class AuthState {
  final AuthStatus status;
  final String? displayName;
  /// Vrai juste après l'inscription : l'app ouvre l'onboarding.
  final bool needsOnboarding;
  const AuthState(this.status, {this.displayName, this.needsOnboarding = false});
}

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    ref.listen(sessionExpiredProvider, (_, _) => state = const AuthState(AuthStatus.signedOut));
    _restore();
    return const AuthState(AuthStatus.unknown);
  }

  Future<void> _restore() async {
    final t = await ref.read(tokenStorageProvider).read();
    state = AuthState(t.refresh != null ? AuthStatus.signedIn : AuthStatus.signedOut);
  }

  Future<void> _save(Map<String, dynamic> r, {bool isNew = false}) async {
    await ref.read(tokenStorageProvider).write(access: r['accessToken'] as String, refresh: r['refreshToken'] as String);
    state = AuthState(AuthStatus.signedIn, displayName: (r['user'] as Map?)?['displayName'] as String?, needsOnboarding: isNew);
  }

  Future<void> login(String email, String password) async {
    final r = await ref.read(apiProvider).post('/auth/login', {'email': email, 'password': password});
    await _save(r as Map<String, dynamic>);
  }

  Future<void> register({required String email, required String password, required String displayName, String? inviteCode}) async {
    final r = await ref.read(apiProvider).post('/auth/register', {
      'email': email,
      'password': password,
      'displayName': displayName,
      'acceptPrivacy': true,
      if (inviteCode != null && inviteCode.trim().isNotEmpty) 'inviteCode': inviteCode.trim(),
    });
    await _save(r as Map<String, dynamic>, isNew: true);
  }

  Future<void> logout() async {
    final storage = ref.read(tokenStorageProvider);
    final t = await storage.read();
    if (t.refresh != null) {
      try {
        await ref.read(apiProvider).post('/auth/logout', {'refreshToken': t.refresh});
      } catch (_) {/* hors ligne : on efface quand même localement */}
    }
    await storage.clear();
    await _wipeLocal();
    state = const AuthState(AuthStatus.signedOut);
  }

  /// Données personnelles locales (cache hors ligne, rappels programmés) : effacées à la déconnexion.
  Future<void> _wipeLocal() async {
    try {
      await ref.read(offlineCacheProvider).clear();
      await ref.read(reminderSchedulerProvider).cancelAll();
    } catch (_) {}
  }

  /// Après suppression du compte.
  Future<void> forget() async {
    await ref.read(tokenStorageProvider).clear();
    await _wipeLocal();
    state = const AuthState(AuthStatus.signedOut);
  }
}

final authProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);
