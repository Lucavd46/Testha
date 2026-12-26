import 'package:flutter/foundation.dart';

List<String> _strings(Object? v) => (v as List? ?? const []).cast<String>();
DateTime? _date(Object? v) => v == null ? null : DateTime.parse(v as String);

/// Réglages publics de l'inscription.
@immutable
class AuthConfig {
  const AuthConfig({this.inviteRequired = false, this.minAge = 15});
  AuthConfig.fromJson(Map<String, dynamic> j) : this(inviteRequired: j['inviteRequired'] == true, minAge: j['minAge'] as int? ?? 15);

  final bool inviteRequired;
  /// Seuil d'âge déclaré à l'inscription.
  final int minAge;
}

/// Information « Vos données » : écrite et versionnée côté serveur, texte provisoire.
class PrivacyText {
  PrivacyText.fromJson(Map<String, dynamic> j)
      : version = j['version'] as String,
        title = j['title'] as String,
        notice = j['notice'] as String,
        intro = j['intro'] as String,
        sections = [for (final s in j['sections'] as List) (title: (s as Map)['title'] as String, points: _strings(s['points']))],
        missing = [for (final m in j['missing'] as List) (label: (m as Map)['label'] as String, value: m['value'] as String)],
        emergency = j['emergency'] as String;

  final String version, title, notice, intro, emergency;
  final List<({String title, List<String> points})> sections;
  /// Informations obligatoires qui manquent encore, affichées comme telles.
  final List<({String label, String value})> missing;
}

/// Une ligne de l'historique des accords.
class ConsentRecord {
  ConsentRecord.fromJson(Map<String, dynamic> j)
      : type = j['type'] as String,
        version = j['version'] as String? ?? '',
        granted = j['granted'] == true,
        createdAt = DateTime.parse(j['createdAt'] as String);
  final String type, version;
  final bool granted;
  final DateTime createdAt;
}

/// Retour de bêta. Dans la boîte de l'équipe, l'auteur n'est jamais transmis.
class BetaFeedback {
  BetaFeedback.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        kind = j['kind'] as String,
        message = j['message'] as String,
        screen = j['screen'] as String?,
        appVersion = j['appVersion'] as String?,
        androidVersion = j['androidVersion'] as String?,
        status = j['status'] as String,
        statusAt = _date(j['statusAt']),
        createdAt = DateTime.parse(j['createdAt'] as String);
  final String id, kind, message, status;
  final String? screen, appVersion, androidVersion;
  final DateTime? statusAt;
  final DateTime createdAt;
}

class BetaInbox {
  BetaInbox.fromJson(Map<String, dynamic> j)
      : items = [for (final i in j['items'] as List) BetaFeedback.fromJson((i as Map).cast())],
        counts = (j['counts'] as Map).cast<String, int>();
  final List<BetaFeedback> items;
  final Map<String, int> counts;
}
