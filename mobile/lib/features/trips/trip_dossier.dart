import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/api/trips.dart';
import '../../core/offline/private_files.dart';
import '../life/life_providers.dart' show isOfflineError;

/// Dossier d'un voyage. [kept] : date de la copie gardée sur ce téléphone, null s'il n'y en a pas.
/// [offline] : affiché depuis cette copie, faute de réseau.
typedef Dossier = ({Trip trip, DateTime? kept, bool offline});

/// Un seul préfixe par voyage : tout s'efface d'un coup.
String _json(String id) => 'trip-$id-dossier';
String _doc(String id, String docId) => 'trip-$id-doc-$docId';

/// Attente du serveur quand une copie est déjà sur le téléphone.
const dossierPatience = Duration(seconds: 5);

final dossierProvider = FutureProvider.autoDispose.family<Dossier, String>((ref, id) async {
  final repo = ref.watch(repositoryProvider);
  final files = ref.watch(privateFilesProvider);
  final session = files.session;
  final old = await files.get(_json(id));
  try {
    // Une copie est là : ne pas faire attendre toutes les tentatives réseau, comptées en dizaines de secondes.
    final asked = repo.tripDossierJson(id);
    final j = await (old == null ? asked : asked.timeout(dossierPatience, onTimeout: () => throw ApiException(null, 'timeout', 'Le serveur ne répond pas.')));
    final trip = Trip.fromJson(j);
    if (old == null) return (trip: trip, kept: null, offline: false);
    await _keep(repo, files, id, j, session);
    return (trip: trip, kept: DateTime.now(), offline: false);
  } catch (e) {
    // Voyage supprimé depuis un autre appareil : la copie ne doit pas lui survivre.
    if (ApiException.from(e).status == 404) await files.remove('trip-$id');
    if (old == null || !isOfflineError(ApiException.from(e))) rethrow;
    return (trip: Trip.fromJson((jsonDecode(utf8.decode(old.bytes)) as Map).cast()), kept: old.at, offline: true);
  }
});

/// Les pièces d'abord : un dossier gardé est un dossier complet. Une pièce retirée du serveur disparaît aussi d'ici.
Future<void> _keep(Repository repo, PrivateFiles files, String id, Map<String, dynamic> j, int session) async {
  final docs = Trip.fromJson(j).documents;
  final old = await files.get(_json(id));
  if (old != null) {
    final now = {for (final d in docs) d.id};
    for (final d in Trip.fromJson((jsonDecode(utf8.decode(old.bytes)) as Map).cast()).documents) {
      if (!now.contains(d.id)) await files.remove(_doc(id, d.id));
    }
  }
  for (final d in docs) {
    if (await files.get(_doc(id, d.id)) == null) await files.put(_doc(id, d.id), await repo.tripDocument(id, d.id), session: session);
  }
  await files.put(_json(id), utf8.encode(jsonEncode(j)), session: session);
}

/// « Garder sur ce téléphone »
Future<void> keepDossier(WidgetRef ref, String id) async {
  final repo = ref.read(repositoryProvider);
  final files = ref.read(privateFilesProvider);
  final session = files.session;
  await _keep(repo, files, id, await repo.tripDossierJson(id), session);
  ref.invalidate(dossierProvider(id));
}

Future<void> forgetDossier(WidgetRef ref, String id) async {
  await ref.read(privateFilesProvider).remove('trip-$id');
  ref.invalidate(dossierProvider(id));
}

/// Après un changement : la copie suit si elle existe (voir [dossierProvider]). Sans réseau, sa date reste affichée.
void refreshDossier(WidgetRef ref, String id) => ref.invalidate(dossierProvider(id));

/// Contenu d'une pièce : la copie du téléphone d'abord, sinon le serveur.
Future<List<int>> openDocument(WidgetRef ref, String id, String docId) async {
  final repo = ref.read(repositoryProvider);
  final local = await ref.read(privateFilesProvider).get(_doc(id, docId));
  return local?.bytes ?? await repo.tripDocument(id, docId);
}
