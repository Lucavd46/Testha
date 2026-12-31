/// Environnement de compilation (audit V2 : séparer dev et production).
///
///   flutter build apk --dart-define=APP_ENV=prod \
///     --dart-define=API_URL=https://api.exemple.fr \
///     --dart-define=APPROVED_HOSTS=api.exemple.fr
///
/// En production : HTTPS obligatoire, hôte présent dans APPROVED_HOSTS, et l'adresse
/// du serveur n'est plus modifiable depuis l'app.
const kAppEnv = String.fromEnvironment('APP_ENV', defaultValue: 'dev');
const kApprovedHostsRaw = String.fromEnvironment('APPROVED_HOSTS', defaultValue: '');

class EnvPolicy {
  final bool isProd;
  final Set<String> approvedHosts;
  const EnvPolicy({required this.isProd, required this.approvedHosts});

  static final current = EnvPolicy(
    isProd: kAppEnv == 'prod',
    approvedHosts: kApprovedHostsRaw.split(',').map((h) => h.trim().toLowerCase()).where((h) => h.isNotEmpty).toSet(),
  );

  /// Le réglage « Serveur » n'existe qu'en développement et en APK de test.
  bool get allowsServerOverride => !isProd;

  /// null si l'URL est acceptable, sinon la raison du refus (en français).
  String? check(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return 'Adresse invalide';
    if (uri.scheme != 'https' && uri.scheme != 'http') return 'Seules les adresses http(s) sont acceptées';
    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      return 'Saisissez une adresse sans identifiants, paramètres ni fragment.';
    }
    if (isProd) {
      if (uri.scheme != 'https') return 'HTTPS obligatoire en production';
      if (!approvedHosts.contains(uri.host.toLowerCase())) return 'Serveur non approuvé pour cette version de l’app';
    }
    return null;
  }
}
