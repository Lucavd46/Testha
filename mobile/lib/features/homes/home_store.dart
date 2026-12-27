import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/homes.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../core/offline/private_files.dart';
import '../life/life_providers.dart' show isOfflineError;
import '../profile/needs_consent.dart';
import '../together/chat_pane.dart' show newTogetherClientId;

/// Ce qui reste sur le téléphone, chiffré et effacé à la déconnexion : la fiche pour visiter sans réseau,
/// la visite en cours, et les photos. Les photos ne sont jamais envoyées.
const _list = 'homelist';
String _kit(String id) => 'homekit-$id';
String _visit(String id) => 'homevisit-$id';
String _pics(String id) => 'homepics-$id';
String _pic(String id, String pic) => 'homepic-$id-$pic';

Future<Json?> _read(PrivateFiles files, String name) async {
  final f = await files.get(name);
  if (f == null) return null;
  try {
    return (jsonDecode(utf8.decode(f.bytes)) as Map).cast();
  } catch (_) {
    return null;
  }
}

// ─── Visite en cours ─────────────────────────────────────────────

/// Réponse telle qu'écrite : une mesure à moitié tapée est gardée aussi.
class VisitAnswer {
  String typed;
  String unit;
  String? choice;
  String note;
  VisitAnswer({this.typed = '', this.unit = 'cm', this.choice, this.note = ''});
  VisitAnswer.fromJson(Json j) : typed = j['typed'] as String, unit = j['unit'] as String, choice = j['choice'] as String?, note = j['note'] as String;
  Json toJson() => {'typed': typed, 'unit': unit, 'choice': choice, 'note': note};
  double? get measure => double.tryParse(typed.trim().replaceAll(',', '.'));
  bool get empty => typed.trim().isEmpty && choice == null && note.trim().isEmpty;
}

class VisitDraft {
  final String visitId, on;
  /// Questions de cette visite, figées à son début : la reprise retrouve les mêmes.
  final List<String> keys;
  final Map<String, VisitAnswer> answers;
  /// Question affichée. [keys].length : le récapitulatif.
  int index;
  /// Terminée par la personne : reste à envoyer.
  bool finished;
  VisitDraft({required this.on, required this.keys}) : visitId = newTogetherClientId(), answers = {}, index = 0, finished = false;
  VisitDraft.fromJson(Json j)
      : visitId = j['visitId'] as String,
        on = j['on'] as String,
        keys = (j['keys'] as List).cast(),
        answers = {for (final e in (j['answers'] as Map).entries) e.key as String: VisitAnswer.fromJson((e.value as Map).cast())},
        index = j['index'] as int,
        finished = j['finished'] as bool;
  Json toJson() => {'visitId': visitId, 'on': on, 'keys': keys, 'answers': {for (final e in answers.entries) e.key: e.value.toJson()}, 'index': index, 'finished': finished};

  VisitAnswer of(String key) => answers[key] ??= VisitAnswer();
  int get done => keys.where((k) => !(answers[k]?.empty ?? true)).length;

  Json toBody(Home h) => {
        'visitId': visitId,
        'on': on,
        'answers': [
          for (final k in keys)
            if (answers[k] case final a? when !a.empty)
              {
                'key': k,
                'label': h.row(k)?.label ?? 'Point retiré',
                'value': a.choice ?? (a.measure == null ? null : {'value': a.measure, 'unit': a.unit}),
                'note': a.note.trim().isEmpty ? null : a.note.trim(),
              },
        ],
      };
}

Future<VisitDraft?> readVisit(PrivateFiles files, String homeId) async {
  final j = await _read(files, _visit(homeId));
  return j == null ? null : VisitDraft.fromJson(j);
}

Future<void> keepVisit(PrivateFiles files, String homeId, VisitDraft d, {int? session}) => files.put(_visit(homeId), utf8.encode(jsonEncode(d)), session: session);
Future<void> dropVisit(PrivateFiles files, String homeId) => files.remove(_visit(homeId));

/// Envoie une visite terminée. Le brouillon n'est effacé qu'après la réponse du serveur ; le même envoi répété ne compte qu'une fois.
Future<void> sendVisit(Repository repo, PrivateFiles files, Home h, VisitDraft d) async {
  final session = files.session;
  final body = d.toBody(h);
  if ((body['answers'] as List).isNotEmpty) {
    final j = await repo.sendHomeVisit(h.id, body);
    await files.put(_kit(h.id), utf8.encode(jsonEncode(j)), session: session);
  }
  if (session == files.session) await dropVisit(files, h.id);
}

/// null : aucune ; false : en cours ; true : terminée, à envoyer.
final visitStateProvider = FutureProvider.autoDispose.family<bool?, String>((ref, id) async => (await readVisit(ref.watch(privateFilesProvider), id))?.finished);

// ─── Lecture ─────────────────────────────────────────────────────

/// Filtre de montant mensuel, en centimes. Choisi pour cette session, jamais enregistré dans les critères.
class HomeFilter extends Notifier<int?> {
  @override
  int? build() => null;
  void set(int? cents) => state = cents;
}

final homeFilterProvider = NotifierProvider<HomeFilter, int?>(HomeFilter.new);

/// La liste, ou sa copie du téléphone : sans elle, une visite commencée serait introuvable sans réseau.
final homesProvider = FutureProvider.autoDispose<HomeList>((ref) async {
  final repo = ref.watch(repositoryProvider), files = ref.watch(privateFilesProvider), max = ref.watch(homeFilterProvider);
  final session = files.session;
  try {
    final j = await repo.homesJson(max);
    // Filtrée, elle cacherait des logements au prochain essai sans réseau.
    if (max == null) await files.put(_list, utf8.encode(jsonEncode(j)), session: session);
    return HomeList.fromJson(j);
  } catch (e) {
    if (!isOfflineError(ApiException.from(e))) rethrow;
    final f = await files.get(_list);
    if (f == null) rethrow;
    return HomeList.fromJson((jsonDecode(utf8.decode(f.bytes)) as Map).cast(), savedAt: f.at);
  }
});
final homeSearchProvider = FutureProvider.autoDispose<HomeSearch>((ref) => ref.watch(repositoryProvider).homeSearch());

/// La fiche, ou sa copie du téléphone sans réseau. Une visite terminée hors réseau part d'abord.
final listingProvider = FutureProvider.autoDispose.family<Home, String>((ref, id) async {
  final repo = ref.watch(repositoryProvider), files = ref.watch(privateFilesProvider);
  final session = files.session;
  try {
    var j = await repo.homeJson(id);
    final waiting = await readVisit(files, id);
    if (waiting != null && waiting.finished) {
      try {
        await sendVisit(repo, files, Home.fromJson(j), waiting);
        j = await repo.homeJson(id);
        if (ref.mounted) ref.invalidate(visitStateProvider(id));
      } catch (_) {
        // Refusée ou coupée : elle reste à envoyer, l'écran de visite dit pourquoi.
      }
    }
    await files.put(_kit(id), utf8.encode(jsonEncode(j)), session: session);
    return Home.fromJson(j);
  } catch (e) {
    final err = ApiException.from(e);
    // Supprimée ailleurs : sa copie n'a plus de raison d'être.
    if (err.status == 404) await forgetHome(files, id);
    if (!isOfflineError(err)) rethrow;
    final f = await files.get(_kit(id));
    if (f == null) rethrow;
    return Home.fromJson((jsonDecode(utf8.decode(f.bytes)) as Map).cast(), savedAt: f.at);
  }
});

Future<void> forgetHome(PrivateFiles files, String id) async {
  // La liste gardée la nomme encore : elle sera reprise du serveur à la prochaine lecture.
  for (final name in [_list, _kit(id), _visit(id), _pics(id), 'homepic-$id-']) {
    await files.remove(name);
  }
}

void refreshHomes(WidgetRef ref, [String? id]) {
  ref.invalidate(homesProvider);
  if (id != null) ref.invalidate(listingProvider(id));
}

/// Enregistre un changement de la fiche. Renvoie le message d'erreur, ou null.
Future<String?> saveHome(WidgetRef ref, BuildContext context, Home h, Json change) async {
  try {
    if (!await ensureNeedsConsent(context, ref)) return 'Rien n’est enregistré sans votre accord.';
    await ref.read(repositoryProvider).changeHome(h.id, h.version, change);
    refreshHomes(ref, h.id);
    await ref.read(listingProvider(h.id).future);
    return null;
  } catch (e) {
    final err = ApiException.from(e);
    if (err.status == 409) refreshHomes(ref, h.id);
    return err.message;
  }
}

Future<String?> saveSearch(WidgetRef ref, BuildContext context, HomeSearch s, Json change) async {
  try {
    if (!await ensureNeedsConsent(context, ref)) return 'Rien n’est enregistré sans votre accord.';
    await ref.read(repositoryProvider).changeHomeSearch(s.version, change);
    ref.invalidate(homeSearchProvider);
    ref.invalidate(listingProvider);
    refreshHomes(ref);
    await ref.read(homeSearchProvider.future);
    return null;
  } catch (e) {
    final err = ApiException.from(e);
    if (err.status == 409) ref.invalidate(homeSearchProvider);
    return err.message;
  }
}

// ─── Photos, sur ce téléphone seulement ──────────────────────────

/// [key] : critère photographié pendant une visite, ou null.
typedef HomePhoto = ({String id, String? key, String on});

final homePhotosProvider = FutureProvider.autoDispose.family<List<HomePhoto>, String>((ref, id) => _photos(ref.watch(privateFilesProvider), id));
Future<List<HomePhoto>> _photos(PrivateFiles files, String homeId) async {
  final j = await _read(files, _pics(homeId));
  return [for (final p in (j?['items'] as List?) ?? const []) (id: (p as Map)['id'] as String, key: p['key'] as String?, on: p['on'] as String)];
}

final homePhotoProvider = FutureProvider.autoDispose.family<Uint8List?, (String, String)>((ref, k) async => (await ref.watch(privateFilesProvider).get(_pic(k.$1, k.$2)))?.bytes);

const maxPhotos = 40;
Future<void> _keepPhotos(PrivateFiles files, String homeId, List<HomePhoto> all, int session) =>
    files.put(_pics(homeId), utf8.encode(jsonEncode({'items': [for (final p in all) {'id': p.id, 'key': p.key, 'on': p.on}]})), session: session);

/// [jpeg] : déjà redressée et sans position GPS.
Future<void> addPhoto(PrivateFiles files, String homeId, Uint8List jpeg, {required String? key, required String on}) async {
  final session = files.session, all = await _photos(files, homeId);
  final id = newTogetherClientId();
  await files.put(_pic(homeId, id), jpeg, session: session);
  await _keepPhotos(files, homeId, [...all, (id: id, key: key, on: on)], session);
}

Future<void> removePhoto(PrivateFiles files, String homeId, String id) async {
  final session = files.session;
  await _keepPhotos(files, homeId, [for (final p in await _photos(files, homeId)) if (p.id != id) p], session);
  await files.remove(_pic(homeId, id));
}

typedef PhotoPicker = Future<Uint8List?> Function();
/// Remplacé dans les parcours automatiques : ils ne peuvent pas utiliser la fenêtre de fichiers du système.
@visibleForTesting
PhotoPicker? scriptedPhoto;
final homePhotoPickerProvider = Provider<PhotoPicker>((ref) => () async {
      if (scriptedPhoto case final pick?) return pick();
      final files = await FilePicker.pickFiles(dialogTitle: 'Choisir une photo', type: FileType.image);
      return files.isEmpty ? null : files.first.readAsBytes();
    });
