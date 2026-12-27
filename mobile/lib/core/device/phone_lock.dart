import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

/// Déverrouillage du téléphone lui-même : code, schéma, doigt ou visage, selon ce que la personne utilise déjà.
/// Aucun mot de passe de plus à taper ni à retenir.
abstract class PhoneLock {
  /// false : le téléphone n'a pas (ou plus) de verrouillage d'écran.
  Future<bool> available();
  Future<bool> unlock(String reason);
}

class DeviceLock implements PhoneLock {
  final _auth = LocalAuthentication();
  @override
  Future<bool> available() async {
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> unlock(String reason) async {
    try {
      return await _auth.authenticate(localizedReason: reason, persistAcrossBackgrounding: true);
    } catch (_) {
      // Annulé, trop d'essais ou plateforme sans verrouillage : rien ne s'ouvre.
      return false;
    }
  }
}

final phoneLockProvider = Provider<PhoneLock>((ref) => DeviceLock());
