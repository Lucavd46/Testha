import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../api/repository.dart';
import '../auth/auth_controller.dart';
import '../settings/app_settings.dart';

/// Service de notification du téléphone (Google FCM). Rien n'y est enregistré avant l'accord de la personne.
abstract class PushGateway {
  /// Vrai si cette version de l'application contient la configuration Firebase.
  Future<bool> supported();

  /// Inscrit l'appareil et renvoie son identifiant d'installation.
  Future<String> register();
  Future<void> unregister();

  /// Une notification est arrivée pendant que l'application est ouverte.
  Stream<void> get received;
}

class FirebasePushGateway implements PushGateway {
  static const _timeout = Duration(seconds: 20);

  @override
  Future<bool> supported() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      return true;
    } catch (_) {
      return false; // google-services.json absent de cette version
    }
  }

  @override
  Future<String> register() async {
    final m = FirebaseMessaging.instance;
    final fid = m.onRegistered.first.timeout(_timeout);
    // Si l'inscription échoue, l'attente ci-dessus ne doit pas remonter comme une erreur à part.
    fid.ignore();
    await m.register().timeout(_timeout);
    return fid;
  }

  @override
  Future<void> unregister() => FirebaseMessaging.instance.unregister().timeout(_timeout);

  @override
  Stream<void> get received => FirebaseMessaging.onMessage.map((_) {});
}

final pushGatewayProvider = Provider<PushGateway>((ref) => FirebasePushGateway());

class PushController extends Notifier<PushState> {
  PushGateway get _gateway => ref.read(pushGatewayProvider);
  Repository get _repo => ref.read(repositoryProvider);

  @override
  PushState build() {
    ref.listen(authProvider.select((a) => a.status), (before, status) {
      if (status == AuthStatus.signedIn) {
        unawaited(refresh());
      } else if (status == AuthStatus.signedOut && state.active) {
        // Le serveur oublie l'appareil avec la session ; Google aussi, même si la déconnexion se fait hors ligne.
        state = const PushState();
        unawaited(_forget());
      } else {
        state = const PushState();
      }
    });
    return const PushState();
  }

  Future<void> _forget() async {
    try {
      await _gateway.unregister();
    } catch (_) {/* sans réseau : le serveur, lui, n'envoie plus rien à cette session */}
  }

  bool get _usable => ref.read(authProvider).status == AuthStatus.signedIn && !ref.read(settingsProvider).demo;

  /// À la connexion et au démarrage. Un appareil déjà accepté est réinscrit : son identifiant peut avoir changé.
  Future<void> refresh() async {
    if (!_usable || !await _gateway.supported()) return;
    try {
      final next = await _repo.pushState();
      if (!ref.mounted || !_usable) return;
      state = next;
      if (next.active) await _repo.acceptPush(await _gateway.register());
    } catch (_) {/* hors ligne : nouvel essai au prochain démarrage */}
  }

  /// Après l'accord explicite de la personne.
  Future<void> enable() async {
    final fid = await _gateway.register();
    try {
      await _repo.acceptPush(fid);
    } catch (_) {
      await _forget();
      rethrow;
    }
    if (ref.mounted) state = const PushState(available: true, active: true);
  }

  Future<void> disable() async {
    await _repo.stopPush();
    if (ref.mounted) state = PushState(available: state.available);
    await _forget();
  }
}

final pushProvider = NotifierProvider<PushController, PushState>(PushController.new);

/// Pour les tests : aucun service Google.
class RecordingPushGateway implements PushGateway {
  RecordingPushGateway({this.isSupported = false});
  bool isSupported;
  final calls = <String>[];
  final messages = StreamController<void>.broadcast();
  @override
  Future<bool> supported() async => isSupported;
  @override
  Future<String> register() async {
    calls.add('register');
    return 'fid-de-test';
  }
  @override
  Future<void> unregister() async => calls.add('unregister');
  @override
  Stream<void> get received => messages.stream;
}
