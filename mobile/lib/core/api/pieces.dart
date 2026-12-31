import 'outing_check.dart' show Json;

// F25 : pièces réutilisables d'un dossier à l'autre. Le serveur n'en connaît que la fiche, jamais le contenu.
Json _m(Object? o) => (o as Map).cast();
List<T> _l<T>(Object? o, T Function(Json) f) => [for (final x in o as List) f(_m(x))];

class PieceVersion {
  final String id;
  final int number;
  final String? issuedOn, validUntil, fileName, mime, until;
  final int? size;
  /// unknown : aucune date renseignée ; ok, soon, expired.
  final String state;
  final bool copyRemoved;
  final List<({String caseId, String title, String on})> deposits;
  PieceVersion.fromJson(Json j)
      : id = j['id'] as String, number = j['number'] as int,
        issuedOn = j['issuedOn'] as String?, validUntil = j['validUntil'] as String?, fileName = j['fileName'] as String?, mime = j['mime'] as String?, until = j['until'] as String?,
        size = j['size'] as int?, state = j['state'] as String, copyRemoved = j['copyRemoved'] == true,
        deposits = _l(j['deposits'] ?? const [], (d) => (caseId: d['caseId'] as String, title: d['title'] as String, on: d['on'] as String));
}

class Piece {
  final String id, name, category;
  /// La plus récente d'abord.
  final List<PieceVersion> versions;
  final List<({String id, String title, String statusLabel, String slot})> cases;
  Piece.fromJson(Json j)
      : id = j['id'] as String, name = j['name'] as String, category = j['category'] as String,
        versions = _l(j['versions'], PieceVersion.fromJson),
        cases = _l(j['cases'], (c) => (id: c['id'] as String, title: c['title'] as String, statusLabel: c['statusLabel'] as String, slot: c['slot'] as String));
  PieceVersion get latest => versions.first;
}

/// Pièce choisie pour une ligne : toujours sa dernière version.
class SlotPiece {
  final String id, name, category;
  final PieceVersion version;
  SlotPiece.fromJson(Json j) : id = j['id'] as String, name = j['name'] as String, category = j['category'] as String, version = PieceVersion.fromJson(_m(j['version']));
}

/// Ligne ajoutée par la personne : une pièce demandée en plus, ou une étape.
class MyItem {
  final String key, kind, label;
  final bool done;
  final SlotPiece? piece;
  MyItem.fromJson(Json j) : key = j['key'] as String, kind = j['kind'] as String, label = j['label'] as String, done = j['done'] as bool, piece = j['piece'] == null ? null : SlotPiece.fromJson(_m(j['piece']));
}

class DepositedPiece {
  final String label, pieceId, versionId, name;
  final int number;
  final String? issuedOn, validUntil, file;
  DepositedPiece.fromJson(Json j)
      : label = j['label'] as String? ?? '', pieceId = j['pieceId'] as String, versionId = j['versionId'] as String, name = j['name'] as String, number = j['number'] as int,
        issuedOn = j['issuedOn'] as String?, validUntil = j['validUntil'] as String?, file = j['file'] as String?;
}

/// Dépôt noté : la liste des versions remises ne change plus.
class Deposit {
  final String id, on, how;
  final String? reference;
  final List<DepositedPiece> pieces;
  final List<String> missing;
  final DepositedPiece? proof;
  Deposit.fromJson(Json j)
      : id = j['id'] as String, on = j['on'] as String, how = j['how'] as String, reference = j['reference'] as String?,
        pieces = _l(j['pieces'], DepositedPiece.fromJson), missing = (j['missing'] as List).cast(), proof = j['proof'] == null ? null : DepositedPiece.fromJson(_m(j['proof']));
}
