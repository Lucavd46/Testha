import '../../core/api/trips.dart' show dayKey;

/// Ce qui se lit dans un document déjà sur le téléphone, par règles simples et sans réseau.
/// Tout reste une proposition : rien n'est enregistré avant la confirmation de la personne.
enum DateRole { issued, until }

/// [options] : plusieurs lectures possibles d'une même écriture ; la personne choisit.
typedef ReadDate = ({DateRole role, String written, List<String> options});
typedef Reading = ({String? category, String? name, List<ReadDate> dates});

const pieceCategories = <String, String>{
  'identity': 'Identité',
  'address': 'Domicile',
  'medical': 'Médical',
  'form': 'Formulaire',
  'decision': 'Décision ou notification',
  'income': 'Ressources',
  'bank': 'Banque',
  'proof': 'Preuve de dépôt',
  'other': 'Autre',
};

/// Du plus précis au plus général : le premier trouvé l'emporte.
final _kinds = <(String, String, RegExp)>[
  ('proof', 'Preuve de dépôt', RegExp(r'accuse de (reception|depot|enregistrement)|preuve de depot|recommande avec avis')),
  ('decision', 'Notification de décision', RegExp(r'notification de decision|commission des droits|cdaph')),
  ('medical', 'Certificat médical', RegExp(r'certificat medical|cerfa.{0,20}15695')),
  ('form', 'Formulaire de demande', RegExp(r'cerfa|formulaire de demande')),
  ('identity', 'Pièce d’identité', RegExp(r"carte (nationale )?d.?identite|passeport|titre de sejour|\bcni\b")),
  ('bank', 'RIB', RegExp(r'releve d.?identite bancaire|\brib\b|\biban\b')),
  ('address', 'Justificatif de domicile', RegExp(r"justificatif de domicile|quittance|facture d.?(electricite|eau|energie)|attestation d.?hebergement|taxe d.?habitation")),
  ('income', 'Avis d’impôt', RegExp(r'avis d.?impot|avis de situation declarative|bulletin de (paie|salaire)')),
  ('medical', 'Document médical', RegExp(r'ordonnance|compte.?rendu|medecin|medical')),
];

String _plain(String s) {
  const from = 'àâäáãçéèêëíîïìñóôöòõúùûüÿ’', to = "aaaaaceeeeiiiinooooouuuuy'";
  final b = StringBuffer();
  for (final c in s.toLowerCase().split('')) {
    final i = from.indexOf(c);
    b.write(c == 'œ' ? 'o' : i < 0 ? c : to[i]);
  }
  return '$b';
}

const _months = ['janvier', 'fevrier', 'mars', 'avril', 'mai', 'juin', 'juillet', 'aout', 'septembre', 'octobre', 'novembre', 'decembre'];
final _date = RegExp('(?<!\\d)(?:(\\d{4})-(\\d{2})-(\\d{2})|(\\d{1,2})\\s*[/.-]\\s*(\\d{1,2})\\s*[/.-]\\s*(\\d{4}|\\d{2})|(\\d{1,2})(?:er)?\\s+(${_months.join('|')})\\s+(\\d{4}))(?!\\d)');
final _untilWords = RegExp(r"valable (jusqu|au)|valide (jusqu|au)|validite|expir|fin de(s)? (droit|validite)|jusqu'au");
final _issuedWords = RegExp(r"delivre|etabli|fait (a|le)|en date du|emis|date d'emission|date du document|le medecin");
final _otherWords = RegExp(r'\bnee?\b|naissance');

String? _day(int y, int m, int d) {
  if (y < 1900 || y > 2100 || m < 1 || m > 12 || d < 1) return null;
  final x = DateTime(y, m, d);
  return x.month == m ? dayKey(x) : null;
}

/// Lectures possibles d'une date écrite : un jour et un mois interchangeables donnent deux lectures.
List<String> _options(RegExpMatch m) {
  if (m[1] != null) return [?_day(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!))];
  if (m[7] != null) return [?_day(int.parse(m[9]!), _months.indexOf(m[8]!) + 1, int.parse(m[7]!))];
  final a = int.parse(m[4]!), b = int.parse(m[5]!), y = int.parse(m[6]!) + (m[6]!.length == 2 ? 2000 : 0);
  return {?_day(y, b, a), ?_day(y, a, b)}.toList();
}

/// Une année sur deux chiffres reste douteuse, même avec une seule lecture.
bool isSure(ReadDate d) => d.options.length == 1 && !RegExp(r'^\d{1,2}\D+\d{1,2}\D+\d{2}$').hasMatch(d.written);

Reading readPiece(String text, String fileName) {
  final t = _plain(text).replaceAll(RegExp(r'\s+'), ' ');
  final f = _plain(fileName).replaceAll(RegExp(r'[_-]+'), ' ');
  final kind = _kinds.where((k) => k.$3.hasMatch(t)).firstOrNull ?? _kinds.where((k) => k.$3.hasMatch(f)).firstOrNull;
  final dates = <ReadDate>[];
  var from = 0;
  for (final m in _date.allMatches(t)) {
    // Le rôle vient des mots juste avant, sans remonter au-delà de la date précédente.
    final before = t.substring(m.start - from > 60 ? m.start - 60 : from, m.start);
    from = m.end;
    int last(RegExp r) => r.allMatches(before).fold(-1, (a, x) => x.start);
    final u = last(_untilWords), i = last(_issuedWords), o = last(_otherWords);
    if (u < 0 && i < 0 || o > u && o > i) continue;
    final role = u > i ? DateRole.until : DateRole.issued;
    final options = _options(m);
    if (options.isEmpty || dates.any((d) => d.role == role && d.written == m[0])) continue;
    dates.add((role: role, written: m[0]!, options: options));
  }
  return (category: kind?.$1, name: kind?.$2, dates: dates.take(6).toList());
}

/// Date à proposer d'avance pour [role] : seulement s'il n'y a qu'une lecture possible dans tout le document.
String? sureDate(Reading r, DateRole role) {
  final all = r.dates.where((d) => d.role == role).toList();
  return all.length == 1 && isSure(all.single) ? all.single.options.single : null;
}
