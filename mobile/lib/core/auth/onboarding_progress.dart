import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../settings/app_settings.dart';

/// Reprise du premier lancement après fermeture de l'application.
///
/// Seul le NOM de l'étape est gardé sur le téléphone. Les réponses, qui peuvent parler de santé, partent au serveur
/// étape par étape et ne sont jamais écrites ici.
class OnboardingProgress {
  const OnboardingProgress(this._ref);
  final Ref _ref;
  static const _step = 'onboardingStep', _welcome = 'welcomeSeen';

  /// Étape en cours, ou null si le premier lancement est terminé (ou n'a jamais commencé).
  String? get step => _ref.read(sharedPrefsProvider).getString(_step);
  Future<void> save(String step) => _ref.read(sharedPrefsProvider).setString(_step, step);
  Future<void> clear() => _ref.read(sharedPrefsProvider).remove(_step);

  /// La présentation règle déjà le confort d'affichage : inutile de le redemander après l'inscription.
  bool get welcomeSeen => _ref.read(sharedPrefsProvider).getBool(_welcome) ?? false;
  Future<void> markWelcomeSeen() => _ref.read(sharedPrefsProvider).setBool(_welcome, true);
}

final onboardingProgressProvider = Provider<OnboardingProgress>(OnboardingProgress.new);
