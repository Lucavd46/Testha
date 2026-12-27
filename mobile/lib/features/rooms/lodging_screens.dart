import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/lodgings.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/needs_consent.dart';
import '../together/chat_pane.dart' show newTogetherClientId;
import '../trips/trip_change.dart' show tripProvider;
import 'room_sheets.dart';

final lodgingsProvider = FutureProvider.autoDispose<List<LodgingBrief>>((ref) => ref.watch(repositoryProvider).lodgings());
final lodgingProvider = FutureProvider.autoDispose.family<Lodging, String>((ref, id) => ref.watch(repositoryProvider).lodging(id));

/// Icône, couleur et mot d'un verdict : jamais la couleur seule.
(IconData, Color, String) roomLook(String state, Palette p) => switch (state) {
      'ok' => (Icons.check_circle_rounded, p.verified, 'Convient'),
      'tight' => (Icons.compress_rounded, p.declared, 'Juste'),
      'no' => (Icons.block_rounded, p.danger, 'Ne convient pas'),
      'noted' => (Icons.straighten_rounded, p.muted, 'Noté'),
      'old' => (Icons.history_rounded, p.declared, 'Ancien'),
      'photo' => (Icons.photo_camera_rounded, p.declared, 'À confirmer'),
      'opposed' => (Icons.compare_arrows_rounded, p.declared, 'Contradictoire'),
      _ => (Icons.help_rounded, p.unknown, 'Inconnu'),
    };

/// Fiches de chambres d'un hôtel d'Explorer ou d'une nuit de voyage.
class LodgingsScreen extends ConsumerStatefulWidget {
  final String? placeId, name, tripId, itemId;
  const LodgingsScreen({super.key, this.placeId, this.name, this.tripId, this.itemId});
  @override
  ConsumerState<LodgingsScreen> createState() => _LodgingsScreenState();
}

class _LodgingsScreenState extends ConsumerState<LodgingsScreen> {
  final _clientId = newTogetherClientId();
  bool _busy = false;

  Future<void> _start() async {
    if (_busy) return;
    var name = widget.name;
    name ??= await showAppSheet<String>(context, title: 'Quel hébergement ?', form: true, builder: (_) => const TextSheet(label: 'Nom', action: 'Continuer', max: 120));
    if (name == null || !mounted) return;
    // Les repères personnels sont des besoins : même accord qu'ailleurs.
    if (!await ensureNeedsConsent(context, ref) || !mounted) return;
    setState(() => _busy = true);
    try {
      final l = await ref.read(repositoryProvider).createLodging({'clientId': _clientId, 'name': name, 'placeId': widget.placeId, 'tripId': widget.tripId, 'itemId': widget.itemId});
      if (!mounted) return;
      ref.invalidate(lodgingsProvider);
      if (widget.tripId != null) ref.invalidate(tripProvider(widget.tripId!));
      context.pushReplacement('/rooms/${l.id}');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, ApiException.from(e).message);
      }
    }
  }

  Future<void> _link(LodgingBrief b) async {
    setState(() => _busy = true);
    try {
      final r = ref.read(repositoryProvider);
      final l = await r.lodging(b.id);
      await r.changeLodging(l.id, l.version, {'op': 'link', 'tripId': widget.tripId, 'itemId': widget.itemId});
      if (!mounted) return;
      ref.invalidate(lodgingsProvider);
      ref.invalidate(tripProvider(widget.tripId!));
      context.pushReplacement('/rooms/${l.id}');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, ApiException.from(e).message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Vérifier une chambre')),
      bottomNavigationBar: BottomActionBar(children: [PrimaryAction(key: const Key('lodging-new'), label: 'Commencer une fiche', icon: Icons.add_rounded, busy: _busy, onPressed: _start)]),
      body: AsyncView<List<LodgingBrief>>(
        value: ref.watch(lodgingsProvider),
        onRetry: () => ref.invalidate(lodgingsProvider),
        builder: (all) {
          final here = widget.itemId != null ? all.where((l) => l.itemId == widget.itemId).toList() : widget.placeId != null ? all.where((l) => l.placeId == widget.placeId).toList() : all;
          final free = widget.itemId == null ? const <LodgingBrief>[] : all.where((l) => l.itemId == null).toList();
          Widget card(LodgingBrief l, {bool link = false}) => Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: GlassCard(
                  key: Key('lodging-${l.id}'),
                  onTap: _busy ? null : () => link ? _link(l) : context.push('/rooms/${l.id}'),
                  child: Row(children: [
                    Icon(Icons.bed_rounded, color: p.primary, size: 28),
                    const SizedBox(width: Space.m),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(l.name, style: Theme.of(context).textTheme.titleMedium),
                        Text(l.chosen == null ? plural(l.rooms, 'chambre notée', 'chambres notées') : 'Chambre ${l.chosen}. ${roomStatus(l.review, l.problems, l.toAsk)}', style: TextStyle(color: p.muted)),
                        if (link) const Text('Utiliser pour cette nuit', style: TextStyle(fontWeight: FontWeight.w700)),
                      ]),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ]),
                ),
              );
          return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            Text('Notez ce que l’hôtel vous répond, chambre par chambre. Rien n’est publié ni réservé.', style: TextStyle(color: p.muted)),
            const SizedBox(height: Space.m),
            for (final l in here) card(l),
            if (here.isEmpty && free.isEmpty) const EmptyState(icon: Icons.bed_rounded, title: 'Aucune fiche pour l’instant', body: 'Une fiche compare les chambres d’un hôtel, ligne par ligne, avec vos propres repères.'),
            if (free.isNotEmpty) ...[const SectionHeader('Fiches déjà commencées'), for (final l in free) card(l, link: true)],
          ]);
        },
      ),
    );
  }
}

String roomStatus(String? review, List<String> problems, List<String> toAsk) => [
      if (problems.isNotEmpty) '${plural(problems.length, 'point ne convient pas', 'points ne conviennent pas')}.',
      if (toAsk.isNotEmpty) '${plural(toAsk.length, 'point')} à demander.',
      if (problems.isEmpty && toAsk.isEmpty) 'Aucun point bloquant connu.',
      if (review == 'to_do') 'À relire.',
    ].join(' ');

/// Comparaison ligne par ligne. Empilée plutôt qu'en tableau : lisible à 200 % et avec un lecteur d'écran.
class LodgingScreen extends ConsumerStatefulWidget {
  final String id;
  const LodgingScreen({super.key, required this.id});
  @override
  ConsumerState<LodgingScreen> createState() => _LodgingScreenState();
}

class _LodgingScreenState extends ConsumerState<LodgingScreen> {
  bool _busy = false;
  final _message = TextEditingController();
  String? _filled;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  /// Enregistre un changement. Renvoie le message d'erreur, ou null si tout va bien.
  Future<String?> _save(Lodging l, Json change, [String? done]) async {
    if (_busy) return 'Un enregistrement est en cours.';
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).changeLodging(l.id, l.version, change);
      if (!mounted) return null;
      ref.invalidate(lodgingProvider(l.id));
      ref.invalidate(lodgingsProvider);
      if (l.tripId != null) ref.invalidate(tripProvider(l.tripId!));
      await ref.read(lodgingProvider(l.id).future);
      if (mounted && done != null) showDone(context, done);
      return null;
    } catch (e) {
      final err = ApiException.from(e);
      if (mounted && (err.code == 'lodging_changed' || err.code.endsWith('_gone'))) ref.invalidate(lodgingProvider(l.id));
      return err.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _do(Lodging l, Json change, [String? done]) async {
    final error = await _save(l, change, done);
    if (error != null && mounted) showMessage(context, error);
  }

  Future<String?> _ask(String title, String label, String action, {String? value, int max = 40, String? help}) =>
      showAppSheet<String>(context, title: title, form: true, builder: (_) => TextSheet(label: label, action: action, value: value, max: max, help: help));

  Future<void> _addRoom(Lodging l) async {
    final n = await _ask('Ajouter une chambre', 'Numéro ou nom', 'Ajouter', help: 'Le numéro exact compte : deux chambres du même hôtel peuvent être très différentes.');
    if (n != null && mounted) await _do(l, {'op': 'addRoom', 'label': n});
  }

  Future<void> _room(Lodging l, LodgingRoom r) async {
    final c = await showActionSheet<String>(context, title: 'Chambre ${r.label}', actions: const [
      (Icons.edit_rounded, 'Corriger le numéro', 'C’est la même chambre, ses mesures restent', 'fix'),
      (Icons.delete_rounded, 'Retirer cette chambre', 'Et ce que vous avez noté sur elle', 'remove'),
    ]);
    if (c == null || !mounted) return;
    if (c == 'fix') {
      final n = await _ask('Corriger le numéro', 'Numéro ou nom', 'Corriger', value: r.label, help: 'Si l’hôtel vous a donné une autre chambre, ajoutez-la plutôt : ses mesures ne sont pas les mêmes.');
      if (n != null && mounted) await _do(l, {'op': 'fixRoom', 'roomId': r.id, 'label': n});
    } else if (await confirmAction(context, title: 'Retirer la chambre ${r.label} ?', body: 'Ce que vous avez noté sur elle sera effacé. Les informations de l’immeuble restent.', action: 'Retirer') && mounted) {
      await _do(l, {'op': 'removeRoom', 'roomId': r.id});
    }
  }

  Future<void> _more(Lodging l) async {
    final c = await showActionSheet<String>(context, title: 'Cette fiche', actions: [
      (Icons.straighten_rounded, 'Ma marge : ${l.marginText}', 'Ajoutée à vos largeurs minimales', 'margin'),
      (Icons.playlist_add_rounded, 'Ajouter un critère', 'Lit réglable, barre d’appui…', 'criterion'),
      (Icons.label_rounded, 'Renommer', null, 'rename'),
      (Icons.delete_rounded, 'Supprimer la fiche', null, 'delete'),
    ]);
    if (c == null || !mounted) return;
    switch (c) {
      case 'margin':
        await showAppSheet<void>(context, title: 'Ma marge', form: true, builder: (_) => MeasureSheet(hint: 'Espace en plus que vous voulez garder, au total, au-delà de votre largeur minimale.', mm: l.marginMm, onSave: (v) => _save(l, {'op': 'margin', 'value': v})));
      case 'criterion':
        await showAppSheet<void>(context, title: 'Ajouter un critère', form: true, builder: (_) => CriterionSheet(onSave: (v) => _save(l, {'op': 'addCriterion', ...v})));
      case 'rename':
        final n = await _ask('Renommer', 'Nom', 'Garder ce nom', value: l.name, max: 120);
        if (n != null && mounted) await _do(l, {'op': 'rename', 'name': n});
      case 'delete':
        if (!await confirmAction(context, title: 'Supprimer cette fiche ?', body: 'Les chambres et les réponses notées seront effacées. Votre voyage et la fiche Explorer ne changent pas.', action: 'Supprimer') || !mounted) return;
        try {
          await ref.read(repositoryProvider).deleteLodging(l.id);
          if (!mounted) return;
          ref.invalidate(lodgingsProvider);
          if (l.tripId != null) ref.invalidate(tripProvider(l.tripId!));
          showDone(context, 'Fiche supprimée');
          context.canPop() ? context.pop() : context.go('/rooms');
        } catch (e) {
          if (mounted) showMessage(context, ApiException.from(e).message);
        }
    }
  }

  void _row(Lodging l, RoomRow r) => showAppSheet<void>(context, title: r.label, form: true, builder: (_) => RowSheet(lodgingId: l.id, rowKey: r.key, save: _save));

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(lodgingProvider(widget.id));
    final l = v.value;
    return Scaffold(
      appBar: AppBar(title: BarTitle(l?.name ?? 'Chambres'), actions: [
        if (l != null) IconButton(key: const Key('lodging-more'), tooltip: 'Options de la fiche', icon: const Icon(Icons.more_vert_rounded), onPressed: () => _more(l)),
      ]),
      bottomNavigationBar: l == null ? null : BottomActionBar(children: [PrimaryAction(key: const Key('room-add'), label: 'Ajouter une chambre', icon: Icons.add_rounded, onPressed: _busy ? null : () => _addRoom(l))]),
      body: AsyncView<Lodging>(value: v, onRetry: () => ref.invalidate(lodgingProvider(widget.id)), builder: _body),
    );
  }

  Widget _body(Lodging l) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    if (_filled != l.message) {
      // Le texte suit les points restants, sans effacer une version que la personne a retouchée.
      final untouched = _message.text == (_filled ?? '');
      _filled = l.message;
      // Après l'image : changer un champ déjà affiché pendant la construction est interdit.
      if (untouched) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _message.text = l.message ?? '';
        });
      }
    }
    final shown = l.rows.where((r) => !r.ignored).toList();
    final hidden = l.rows.where((r) => r.ignored).toList();
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Text(l.note, style: TextStyle(color: p.muted)),
      if (l.isDemo) const Padding(padding: EdgeInsets.only(top: Space.s), child: Align(alignment: Alignment.centerLeft, child: DemoBadge())),
      const SizedBox(height: Space.m),
      if (l.review == 'to_do')
        Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: GlassCard(
            key: const Key('review-needed'),
            tint: p.declared.withValues(alpha: 0.12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Semantics(liveRegion: true, child: Text('À relire pour la chambre ${l.chosen!.label}', style: t.titleMedium)),
              const Text('Les informations de l’immeuble restent. Celles d’une autre chambre ne comptent pas ici.'),
              const SizedBox(height: Space.s),
              OutlinedButton.icon(key: const Key('review-done'), onPressed: _busy ? null : () => _do(l, {'op': 'review'}, 'Relecture notée'), icon: const Icon(Icons.done_all_rounded), label: const Text('J’ai relu cette chambre')),
            ]),
          ),
        ),
      if (l.rooms.isEmpty)
        const EmptyState(icon: Icons.meeting_room_rounded, title: 'Quelle chambre ?', body: 'Ajoutez le numéro donné par l’hôtel. Vous pouvez en comparer plusieurs.')
      else
        for (final r in l.rooms) _roomCard(l, r),
      const SectionHeader('Tout l’immeuble'),
      _rows(l, shown.where((r) => r.building)),
      if (l.rooms.isNotEmpty) ...[const SectionHeader('Dans la chambre'), _rows(l, shown.where((r) => !r.building))],
      if (hidden.isNotEmpty) MoreContent(always: true, about: plural(hidden.length, 'critère ignoré', 'critères ignorés'), children: [_rows(l, hidden)]),
      if (l.message != null) ...[
        SectionHeader('À demander (${l.questions})'),
        TextField(key: const Key('room-message'), controller: _message, minLines: 4, maxLines: null, decoration: const InputDecoration(labelText: 'Texte à relire', helperText: 'Il ne parle ni de vos besoins ni de vos repères. L’app ne l’envoie pas.', helperMaxLines: 8, alignLabelWithHint: true)),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(
          key: const Key('room-copy'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: _message.text));
            if (mounted) showMessage(context, 'Texte copié. Rien n’a été envoyé.');
          },
          icon: const Icon(Icons.copy_rounded), label: const Text('Copier le texte'),
        ),
        if (l.contact?.phone != null) ...[
          const SizedBox(height: Space.s),
          OutlinedButton.icon(onPressed: () => launchUrl(Uri(scheme: 'tel', path: l.contact!.phone!.replaceAll(RegExp(r'[^+\d]'), ''))), icon: const Icon(Icons.phone_rounded), label: Text('Appeler ${l.name}')),
        ],
      ],
    ]);
  }

  Widget _roomCard(Lodging l, LodgingRoom r) {
    final p = context.palette;
    final chosen = r.id == l.chosenId;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        key: Key('room-${r.id}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: MergeSemantics(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Chambre ${r.label}', style: Theme.of(context).textTheme.titleMedium),
                  Text(roomStatus(null, r.problems, r.toAsk), style: TextStyle(color: p.muted)),
                  if (r.problems.isNotEmpty) Text('Ne convient pas : ${r.problems.join(', ')}.', style: TextStyle(color: p.danger, fontWeight: FontWeight.w700)),
                  if (r.tight.isNotEmpty) Text('Sous votre marge : ${r.tight.join(', ')}.', style: TextStyle(color: p.declared)),
                ]),
              ),
            ),
            IconButton(tooltip: 'Options de la chambre ${r.label}', onPressed: _busy ? null : () => _room(l, r), icon: const Icon(Icons.more_horiz_rounded)),
          ]),
          const SizedBox(height: Space.s),
          if (chosen)
            Row(children: [Icon(Icons.check_circle_rounded, color: p.primary), const SizedBox(width: Space.s), Expanded(child: Text(l.review == 'done' ? 'Chambre retenue, relue' : 'Chambre retenue', style: const TextStyle(fontWeight: FontWeight.w700)))])
          else
            OutlinedButton(key: Key('choose-${r.id}'), onPressed: _busy ? null : () => _do(l, {'op': 'choose', 'roomId': r.id}), child: Text('Retenir la chambre ${r.label}')),
        ]),
      ),
    );
  }

  Widget _rows(Lodging l, Iterable<RoomRow> rows) => GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (n, r) in rows.indexed) ...[
            if (n > 0) const Divider(height: 1),
            ListRow(
              key: Key('row-${r.key}'),
              onTap: _busy ? null : () => _row(l, r),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (r.wantText != null) Text('Votre repère : ${r.wantText!.toLowerCase()}', style: TextStyle(color: context.palette.muted)),
                    if (r.building) RoomVerdict(r.cells['building']!) else for (final room in l.rooms) RoomVerdict(r.cells[room.id]!, room: room.label),
                  ]),
                ),
                Icon(Icons.edit_rounded, size: 20, color: context.palette.muted),
              ]),
            ),
          ],
        ]),
      );
}

/// Une valeur et son verdict, pour une chambre ou pour l'immeuble.
class RoomVerdict extends StatelessWidget {
  final RoomCell cell;
  final String? room;
  const RoomVerdict(this.cell, {super.key, this.room});
  @override
  Widget build(BuildContext context) {
    final (icon, color, word) = roomLook(cell.state, context.palette);
    return Padding(
      padding: const EdgeInsets.only(top: Space.xs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: Space.s),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(TextSpan(children: [
              if (room != null) TextSpan(text: 'Chambre $room : '),
              if (cell.state != 'unknown') TextSpan(text: '${cell.text}. '),
              TextSpan(text: word, style: TextStyle(color: color, fontWeight: FontWeight.w700)),
            ])),
            if (cell.why != null) Text(cell.why!, style: TextStyle(color: context.palette.muted)),
          ]),
        ),
      ]),
    );
  }
}
