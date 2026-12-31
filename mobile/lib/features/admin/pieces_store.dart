import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/pieces.dart';
import '../../core/api/repository.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/device/papers.dart';
import '../../core/device/phone_lock.dart';
import '../../core/offline/offline_cache.dart';
import '../../core/offline/private_files.dart';
import '../../design/widgets/common.dart';

final piecesProvider = FutureProvider.autoDispose<List<Piece>>((ref) => ref.watch(repositoryProvider).pieces());

/// Nom de la copie chiffrée sur ce téléphone. Il ne dit rien de la pièce.
String copyName(String versionId) => 'piece-$versionId';

/// La copie de cette version est-elle sur ce téléphone ? Le serveur ne le sait pas : il n'a que la fiche.
final hasCopyProvider = FutureProvider.autoDispose.family<bool, String>((ref, versionId) => ref.watch(privateFilesProvider).has(copyName(versionId)));

/// Copie prête à montrer ou à assembler.
Future<Paper?> readCopy(WidgetRef ref, String versionId) async {
  final papers = ref.read(papersProvider);
  final f = await ref.read(privateFilesProvider).get(copyName(versionId));
  if (f == null) return null;
  final pdf = f.bytes.length > 4 && String.fromCharCodes(f.bytes.take(4)) == '%PDF';
  return pdf ? await papers.prepare(f.bytes, 'application/pdf') : (bytes: f.bytes, mime: 'image/jpeg', pages: 1, text: '');
}

/// Fichier choisi par la personne (remplaçable dans les tests). Seul ce fichier est lu : aucune permission sur les autres.
typedef PiecePicker = Future<({String name, Uint8List bytes})?> Function();
/// Remplacé dans les parcours automatiques : ils ne peuvent pas utiliser la fenêtre de fichiers du système.
@visibleForTesting
PiecePicker? scriptedPicker;
final piecePickerProvider = Provider<PiecePicker>((ref) => () async {
      if (scriptedPicker case final pick?) return pick();
      final files = await FilePicker.pickFiles(dialogTitle: 'Choisir une pièce', type: FileType.custom, allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg']);
      return files.isEmpty ? null : (name: files.first.name, bytes: await files.first.readAsBytes());
    });

/// Protection des copies par le déverrouillage du téléphone. Réglage de ce téléphone, effacé à la déconnexion.
class PieceLock extends AsyncNotifier<bool> {
  static const _key = 'pieces-lock';
  /// Après un déverrouillage, ne pas redemander à chaque page.
  static const rest = Duration(minutes: 2);
  DateTime? _openedAt;

  @override
  Future<bool> build() async {
    // Autre session : ni l'ancien réglage, ni l'ancien déverrouillage.
    ref.watch(authProvider.select((a) => a.status));
    _openedAt = null;
    return (await ref.watch(offlineCacheProvider).get(_key))?.json == true;
  }

  Future<void> save(bool on) async {
    await ref.read(offlineCacheProvider).put(_key, on);
    _openedAt = null;
    state = AsyncData(on);
  }

  bool get resting => _openedAt != null && DateTime.now().difference(_openedAt!) < rest;
  Future<bool> ask() async {
    final ok = await ref.read(phoneLockProvider).unlock('Ouvrir les copies de vos pièces');
    if (ok) _openedAt = DateTime.now();
    return ok;
  }
}

final pieceLockProvider = AsyncNotifierProvider<PieceLock, bool>(PieceLock.new);

/// À appeler avant de montrer ou d'assembler une copie. false : rien ne s'ouvre.
Future<bool> openCopies(BuildContext context, WidgetRef ref) async {
  final lock = ref.read(pieceLockProvider.notifier);
  if (!await ref.read(pieceLockProvider.future) || lock.resting) return true;
  final can = await ref.read(phoneLockProvider).available();
  if (can) {
    if (await lock.ask()) return true;
    if (context.mounted) showMessage(context, 'Téléphone non déverrouillé : la copie reste fermée.');
    return false;
  }
  // Verrouillage retiré des réglages du téléphone : la promesse faite à la personne tient quand même.
  if (!context.mounted) return false;
  if (await confirmAction(context,
      title: 'Ce téléphone n’a plus de verrouillage',
      body: 'Vos copies sont protégées par le code du téléphone, qui n’existe plus. Remettez un code dans les réglages du téléphone, puis revenez. Sinon, vous pouvez retirer la protection : les copies seront effacées de ce téléphone, vos fiches resteront.',
      action: 'Effacer les copies et retirer la protection',
      cancel: 'Garder les copies fermées')) {
    await ref.read(privateFilesProvider).remove('piece-');
    await lock.save(false);
    ref.invalidate(hasCopyProvider);
    if (context.mounted) showDone(context, 'Copies effacées de ce téléphone');
  }
  return false;
}

/// Message à montrer pour toute erreur de lecture, d'accès au fichier ou de réseau.
String pieceError(Object e) => switch (e) {
      PaperException() => e.message,
      ApiException() => e.message,
      // Autorisation retirée entre-temps, fichier déplacé ou stockage retiré.
      _ => 'Ce fichier n’est plus accessible : il a été déplacé, effacé, ou l’accès a été retiré. Choisissez-le à nouveau.',
    };
