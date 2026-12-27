import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/homes.dart';
import '../../core/api/trips.dart' show dayKey, dayText;
import '../../core/device/papers.dart';
import '../../core/offline/private_files.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../admin/pieces_store.dart' show pieceError;
import 'home_store.dart';

/// Ajoute une photo choisie par la personne. Vrai si elle est gardée.
Future<bool> pickHomePhoto(BuildContext context, WidgetRef ref, String homeId, {String? key}) async {
  try {
    if ((await ref.read(homePhotosProvider(homeId).future)).length >= maxPhotos) {
      if (context.mounted) showMessage(context, 'Au plus $maxPhotos photos par logement : effacez-en une avant.');
      return false;
    }
    final bytes = await ref.read(homePhotoPickerProvider)();
    if (bytes == null) return false;
    final photo = await ref.read(papersProvider).prepare(bytes, 'image/jpeg');
    await addPhoto(ref.read(privateFilesProvider), homeId, photo.bytes, key: key, on: dayKey(DateTime.now()));
    ref.invalidate(homePhotosProvider(homeId));
    if (context.mounted) showMessage(context, 'Photo gardée sur ce téléphone.');
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, pieceError(e));
    return false;
  }
}

/// Photos d'un logement : une ligne par photo, sans carrousel ni geste de glissement.
class HomePhotos extends ConsumerWidget {
  final Home home;
  const HomePhotos({super.key, required this.home});

  Future<void> _open(BuildContext context, WidgetRef ref, HomePhoto x, String name) async {
    final remove = await showAppSheet<bool>(context, title: name, builder: (_) => _PhotoSheet(homeId: home.id, photo: x, name: name));
    if (remove != true || !context.mounted) return;
    if (!await confirmAction(context, title: 'Effacer cette photo ?', body: 'Elle n’existe que sur ce téléphone, sauf si vous l’avez aussi dans votre galerie.', action: 'Effacer')) return;
    await removePhoto(ref.read(privateFilesProvider), home.id, x.id);
    ref.invalidate(homePhotosProvider(home.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette, all = ref.watch(homePhotosProvider(home.id)).value ?? const <HomePhoto>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (n, x) in all.indexed)
        Builder(builder: (context) {
          final name = 'Photo ${n + 1}${x.key == null ? '' : ', ${home.row(x.key!)?.label ?? 'point retiré'}'}';
          return ListRow(
            key: Key('photo-${x.id}'),
            onTap: () => _open(context, ref, x, name),
            child: Row(children: [
              ExcludeSemantics(child: SizedBox.square(dimension: 56, child: HomePhotoView(homeId: home.id, id: x.id, width: 160))),
              const SizedBox(width: Space.m),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: const TextStyle(fontWeight: FontWeight.w700)), Text(dayText(x.on), style: TextStyle(color: p.muted))])),
              const Icon(Icons.chevron_right_rounded),
            ]),
          );
        }),
      OutlinedButton.icon(key: const Key('photo-add'), onPressed: () => pickHomePhoto(context, ref, home.id), icon: const Icon(Icons.add_photo_alternate_rounded), label: const Text('Ajouter une photo')),
      const SizedBox(height: Space.xs),
      Text('Les photos restent chiffrées sur ce téléphone, sans leur position GPS. UNLIMITED ne les reçoit pas. Elles sont effacées si vous vous déconnectez.', style: TextStyle(color: p.muted)),
    ]);
  }
}

class HomePhotoView extends ConsumerWidget {
  final String homeId, id;
  final int? width;
  const HomePhotoView({super.key, required this.homeId, required this.id, this.width});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = ref.watch(homePhotoProvider((homeId, id)));
    if (b.isLoading) return const SizedBox.shrink();
    final bytes = b.value;
    if (bytes == null) return const Icon(Icons.broken_image_rounded);
    return Image.memory(bytes, cacheWidth: width, fit: width == null ? BoxFit.contain : BoxFit.cover, excludeFromSemantics: true, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded));
  }
}

class _PhotoSheet extends StatelessWidget {
  final String homeId, name;
  final HomePhoto photo;
  const _PhotoSheet({required this.homeId, required this.photo, required this.name});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(image: true, label: name, child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6), child: HomePhotoView(homeId: homeId, id: photo.id))),
        const SizedBox(height: Space.m),
        OutlinedButton.icon(key: const Key('photo-remove'), onPressed: () => Navigator.pop(context, true), icon: const Icon(Icons.delete_outline_rounded), label: const Text('Effacer cette photo')),
      ]);
}
