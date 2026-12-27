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

/// Partage un texte seul (remplaçable dans les tests).
typedef TextSharer = Future<void> Function(String text);
final textSharerProvider = Provider<TextSharer>((ref) => (text) async {
      await SharePlus.instance.share(ShareParams(text: text));
    });

Future<void> shareTextFile(FileSharer share, {required String name, required String mimeType, required String text}) => shareBytes(share, name: name, mimeType: mimeType, bytes: utf8.encode(text));

/// Écrit [bytes] dans un fichier temporaire privé, le propose au partage, puis l'efface, même en cas d'échec.
/// L'application choisie travaille sur la copie faite par le partage, pas sur ce fichier.
Future<void> shareBytes(FileSharer share, {required String name, required String mimeType, required List<int> bytes}) async {
  // Un nom de fichier importé ne doit pas pouvoir désigner un autre dossier.
  final safe = name.replaceAll(RegExp(r'[/\\]'), '_');
  if (kIsWeb) return share(XFile.fromData(Uint8List.fromList(bytes), mimeType: mimeType, name: safe), safe);
  final dir = Directory.systemTemp.createTempSync('unlimited-export-');
  try {
    final file = File('${dir.path}/$safe')..writeAsBytesSync(bytes, flush: true);
    await share(XFile(file.path, mimeType: mimeType, name: safe), safe);
  } finally {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}
