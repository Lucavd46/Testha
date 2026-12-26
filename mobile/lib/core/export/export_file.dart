import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

/// Ouvre la feuille de partage du téléphone pour un fichier (remplaçable dans les tests).
typedef FileSharer = Future<void> Function(XFile file, String name);
final fileSharerProvider = Provider<FileSharer>((ref) => (file, name) async {
      await SharePlus.instance.share(ShareParams(files: [file], fileNameOverrides: [name]));
    });

/// Écrit [text] dans un fichier temporaire privé, le propose au partage, puis l'efface, même en cas d'échec.
/// L'application choisie travaille sur la copie faite par le partage, pas sur ce fichier.
Future<void> shareTextFile(FileSharer share, {required String name, required String mimeType, required String text}) async {
  if (kIsWeb) return share(XFile.fromData(utf8.encode(text), mimeType: mimeType, name: name), name);
  final dir = Directory.systemTemp.createTempSync('unlimited-export-');
  try {
    final file = File('${dir.path}/$name')..writeAsStringSync(text, flush: true);
    await share(XFile(file.path, mimeType: mimeType, name: name), name);
  } finally {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}
