import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/api/trips.dart';
import '../../core/export/export_file.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show clockText;
import '../rooms/lodging_screens.dart' show roomLook;
import 'trip_change.dart';
import 'trip_dossier.dart';
import 'trip_screen.dart' show itemKinds;

/// Choix d'un fichier par la personne (remplaçable dans les tests).
typedef TicketPicker = Future<({String name, Uint8List bytes})?> Function();
final ticketPickerProvider = Provider<TicketPicker>((ref) => () async {
      final files = await FilePicker.pickFiles(dialogTitle: 'Choisir un billet', type: FileType.custom, allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg']);
      return files.isEmpty ? null : (name: files.first.name, bytes: await files.first.readAsBytes());
    });

/// Tout ce qu'il faut sous la main pendant le voyage, y compris en mode avion.
class TripDossierScreen extends ConsumerStatefulWidget {
  final String id;
  const TripDossierScreen({super.key, required this.id});
  @override
  ConsumerState<TripDossierScreen> createState() => _TripDossierScreenState();
}

class _TripDossierScreenState extends ConsumerState<TripDossierScreen> {
  bool _busy = false;
  /// Références montrées à la demande, et masquées à nouveau en quittant l'écran.
  final _shown = <String>{};

  /// La page du voyage, restée dessous, garde l'ancienne lecture en vie : relire à l'ouverture, sinon le mode avion ne se voit pas.
  @override
  void initState() {
    super.initState();
    if (!ref.exists(dossierProvider(widget.id))) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.invalidate(dossierProvider(widget.id));
    });
  }

  Future<void> _run(Future<void> Function() f, [String? done]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      if (mounted && done != null) showDone(context, done);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(Trip t) async {
    final f = await ref.read(ticketPickerProvider)();
    if (f == null || !mounted) return;
    if (f.bytes.length > 2 * 1024 * 1024) return showMessage(context, 'Fichier trop lourd : 2 Mo au plus. Une capture d’écran du billet est souvent plus légère.');
    final choice = t.items.isEmpty
        ? ''
        : await showActionSheet<String>(context, title: 'Ce billet sert à…', actions: [for (final i in t.items) (itemKinds[i.kind]!.$1, i.title, dayTitle(i.date), i.id), (Icons.folder_rounded, 'Tout le voyage', null, '')]);
    if (choice == null || !mounted) return;
    await _run(() async {
      await ref.read(repositoryProvider).addTripDocument(t.id, name: f.name, bytes: f.bytes, itemId: choice.isEmpty ? null : choice);
      ref.invalidate(dossierProvider(t.id));
      ref.invalidate(tripProvider(t.id));
    }, 'Pièce ajoutée au dossier');
  }

  Future<void> _document(Trip t, TripDocument d, bool offline) async {
    final c = await showActionSheet<String>(context, title: d.name, actions: [
      if (d.image) (Icons.visibility_rounded, 'Voir', null, 'see'),
      (Icons.open_in_new_rounded, d.image ? 'Envoyer à une autre application' : 'Ouvrir avec une autre application', 'Cette application recevra le fichier', 'share'),
      if (!offline) (Icons.delete_rounded, 'Retirer du dossier', 'Du compte et de ce téléphone', 'delete'),
    ]);
    if (c == null || !mounted) return;
    if (c == 'delete') {
      if (!await confirmAction(context, title: 'Retirer « ${d.name} » ?', body: 'Le fichier est effacé du dossier. L’original, sur votre téléphone ou dans vos e-mails, n’est pas touché.', action: 'Retirer') || !mounted) return;
      return _run(() async {
        await ref.read(repositoryProvider).deleteTripDocument(t.id, d.id);
        ref.invalidate(dossierProvider(t.id));
        ref.invalidate(tripProvider(t.id));
      }, 'Pièce retirée');
    }
    await _run(() async {
      final bytes = Uint8List.fromList(await openDocument(ref, t.id, d.id));
      if (!mounted) return;
      if (c == 'see') {
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _TicketView(name: d.name, bytes: bytes)));
      } else {
        await shareBytes(ref.read(fileSharerProvider), name: d.name, mimeType: d.mime, bytes: bytes);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(dossierProvider(widget.id));
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Dossier de voyage')),
      body: AsyncView<Dossier>(value: v, onRetry: () => ref.invalidate(dossierProvider(widget.id)), builder: _body),
    );
  }

  Widget _body(Dossier d) {
    final p = context.palette;
    final t = d.trip;
    final at = d.kept == null ? '' : DateFormat("d MMMM 'à' HH 'h' mm", 'fr_FR').format(d.kept!);
    final loose = t.documents.where((x) => t.item(x.itemId) == null).toList();
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Semantics(header: true, child: Text(t.title, style: Theme.of(context).textTheme.headlineSmall)),
      Text(spanDays(t.startsOn, t.endsOn), style: TextStyle(color: p.muted)),
      const SizedBox(height: Space.m),
      if (d.offline)
        GlassCard(
          key: const Key('dossier-offline'),
          tint: p.declared.withValues(alpha: 0.12),
          child: MergeSemantics(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.airplanemode_active_rounded, color: p.declared),
              const SizedBox(width: Space.s),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Hors ligne', style: TextStyle(fontWeight: FontWeight.w700)), Text('Copie du $at. Un changement fait depuis n’y figure pas.')])),
            ]),
          ),
        )
      else
        GlassCard(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: SwitchListTile(
            key: const Key('dossier-keep'), contentPadding: EdgeInsets.zero, value: d.kept != null,
            title: const Text('Garder sur ce téléphone'),
            subtitle: Text(d.kept == null ? 'Pour l’ouvrir en mode avion, billets compris. La copie est chiffrée, et effacée si vous vous déconnectez.' : 'Copie chiffrée du $at, lisible en mode avion.'),
            onChanged: _busy ? null : (on) => _run(() => on ? keepDossier(ref, t.id) : forgetDossier(ref, t.id), on ? 'Dossier gardé sur ce téléphone' : 'Copie effacée de ce téléphone'),
          ),
        ),
      if (_busy) const Padding(padding: EdgeInsets.only(top: Space.s), child: LinearProgressIndicator(semanticsLabel: 'En cours')),
      if (t.items.isEmpty) const Padding(padding: EdgeInsets.only(top: Space.m), child: Text('Ce voyage n’a pas encore d’étape.')),
      for (final day in {for (final i in t.items) i.date}.toList()..sort()) ...[
        SectionHeader(dayTitle(day)),
        for (final i in t.items.where((i) => i.date == day).toList()..sort((a, b) => a.start.compareTo(b.start))) _card(t, i, d.offline),
      ],
      if (loose.isNotEmpty) ...[const SectionHeader('Pour tout le voyage'), GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final x in loose) _file(t, x, d.offline)]))],
      const SizedBox(height: Space.m),
      if (!d.offline) ...[
        OutlinedButton.icon(key: const Key('ticket-add'), onPressed: _busy ? null : () => _import(t), icon: const Icon(Icons.attach_file_rounded), label: const Text('Ajouter un billet')),
        const SizedBox(height: Space.xs),
        Text('PDF ou image, 2 Mo au plus. Seulement les fichiers que vous choisissez.', style: TextStyle(color: p.muted)),
      ],
    ]);
  }

  Widget _card(Trip t, TripItem i, bool offline) {
    final p = context.palette;
    final o = i.original;
    final show = _shown.contains(i.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        key: Key('card-${i.id}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [Icon(itemKinds[i.kind]!.$1, color: p.primary), const SizedBox(width: Space.s), Expanded(child: Text(i.title, style: Theme.of(context).textTheme.titleMedium))]),
              Text(i.kind == 'stay'
                  ? 'Chambre dès ${clockText(i.start)}${i.until == null ? '' : ', clés jusqu’à ${clockText(i.until!)}'}. Départ ${dayText(i.endDate)} avant ${clockText(i.end)}.'
                  : '${clockText(i.start)} à ${clockText(i.end)}${i.endDate == i.date ? '' : ', ${dayText(i.endDate)}'}'),
              if (i.kind == 'leg') Text('${i.json['from']} à ${i.json['to']}'),
              if (i.who != null) Text('Avec ${i.who}'),
              if (o != null) Text('Heures du billet : ${o['date'] == i.date ? '' : '${dayText(o['date'] as String)}, '}${clockText(o['start'] as String)} à ${clockText(o['end'] as String)}', style: TextStyle(color: p.declared, fontWeight: FontWeight.w700)),
              if (i.address != null) Text(i.address!),
              if (i.note != null) Text(i.note!, style: TextStyle(color: p.muted)),
            ]),
          ),
          if (i.ref != null)
            Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: Space.s, children: [
              Text(show ? 'Référence : ${i.ref}' : 'Référence : ${i.refMasked}', key: Key('ref-${i.id}'), semanticsLabel: show ? 'Référence : ${i.ref!.split('').join(' ')}' : 'Référence masquée', style: const TextStyle(fontWeight: FontWeight.w700)),
              TextButton(key: Key('show-${i.id}'), onPressed: () => setState(() => show ? _shown.remove(i.id) : _shown.add(i.id)), child: Text(show ? 'Masquer' : 'Montrer', semanticsLabel: '${show ? 'Masquer' : 'Montrer'} la référence de ${i.title}')),
            ]),
          if (i.contact != null) ...[
            const SizedBox(height: Space.xs),
            Text('Contact : ${i.contact!.name}'),
            if (i.contact!.phone != null)
              OutlinedButton.icon(onPressed: () => launchUrl(Uri(scheme: 'tel', path: i.contact!.phone!.replaceAll(RegExp(r'[^+\d]'), ''))), icon: const Icon(Icons.phone_rounded), label: Text(i.contact!.phone!, semanticsLabel: 'Appeler ${i.contact!.name}')),
          ],
          if (t.room(i.id) case final r? when r.lines.isNotEmpty)
            MoreContent(always: true, about: 'chambre ${r.brief.chosen}', children: [
              for (final l in r.lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: MergeSemantics(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(roomLook(l.state, p).$1, size: 20, color: roomLook(l.state, p).$2),
                      const SizedBox(width: Space.s),
                      Expanded(child: Text('${l.label} : ${l.state == 'unknown' ? '' : '${l.text}, '}${roomLook(l.state, p).$3.toLowerCase()}')),
                    ]),
                  ),
                ),
            ]),
          for (final d in t.documents.where((d) => d.itemId == i.id)) _file(t, d, offline),
        ]),
      ),
    );
  }

  Widget _file(Trip t, TripDocument d, bool offline) => ListRow(
        key: Key('doc-${d.id}'),
        onTap: _busy ? null : () => _document(t, d, offline),
        child: Row(children: [
          Icon(d.image ? Icons.image_rounded : Icons.picture_as_pdf_rounded, color: context.palette.primary),
          const SizedBox(width: Space.m),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(d.name, style: const TextStyle(fontWeight: FontWeight.w700)), Text(d.about, style: TextStyle(color: context.palette.muted))])),
          const Icon(Icons.more_horiz_rounded),
        ]),
      );
}

/// Billet en grand, sur fond blanc pour qu'un lecteur de code le lise.
class _TicketView extends StatelessWidget {
  final String name;
  final Uint8List bytes;
  const _TicketView({required this.name, required this.bytes});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: BarTitle(name)),
        body: ColoredBox(
          color: Colors.white,
          child: InteractiveViewer(
            maxScale: 6,
            child: Center(child: Image.memory(bytes, semanticLabel: 'Billet : $name', errorBuilder: (_, _, _) => const Padding(padding: EdgeInsets.all(Space.l), child: Text('Cette image ne peut pas être affichée.', style: TextStyle(color: Colors.black))))),
          ),
        ),
      );
}

/// Résumé à envoyer à un proche : un texte à part, sans rien du dossier.
class TripShareScreen extends ConsumerStatefulWidget {
  final String id;
  const TripShareScreen({super.key, required this.id});
  @override
  ConsumerState<TripShareScreen> createState() => _TripShareScreenState();
}

class _TripShareScreenState extends ConsumerState<TripShareScreen> {
  bool _address = false, _contact = false, _assist = false;
  TripSummary? _s;
  Object? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final mine = ++_request;
    try {
      final s = await ref.read(repositoryProvider).tripSummary(widget.id, address: _address, contact: _contact, assist: _assist);
      if (mounted && mine == _request) {
        setState(() {
          _s = s;
          _error = null;
        });
      }
    } catch (e) {
      // Surtout pas l'ancien texte : il ne correspond plus aux choix affichés.
      if (mounted && mine == _request) {
        setState(() {
          _s = null;
          _error = e;
        });
      }
    }
  }

  void _set(VoidCallback f) {
    setState(() {
      f();
      _s = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Partager un résumé')),
      bottomNavigationBar: BottomActionBar(children: [
        PrimaryAction(key: const Key('summary-send'), label: 'Choisir à qui l’envoyer', icon: Icons.ios_share_rounded, onPressed: s == null ? null : () => ref.read(textSharerProvider)(s.text)),
        OutlinedButton.icon(
          key: const Key('summary-copy'),
          onPressed: s == null
              ? null
              : () async {
                  await Clipboard.setData(ClipboardData(text: s.text));
                  if (context.mounted) showDone(context, 'Résumé copié');
                },
          icon: const Icon(Icons.copy_rounded), label: const Text('Copier'),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        const Text('Voici le texte exact qui sera partagé. Rien ne part sans votre envoi.'),
        const SizedBox(height: Space.m),
        if (_error != null) ErrorPanel.from(_error!, onRetry: _load) else GlassCard(child: s == null ? const Skeleton(kind: SkeletonKind.line) : SelectableText(s.text, key: const Key('summary-text'))),
        const SizedBox(height: Space.m),
        SwitchListTile(key: const Key('with-address'), contentPadding: EdgeInsets.zero, value: _address, onChanged: (v) => _set(() => _address = v), title: const Text('Ajouter les adresses')),
        SwitchListTile(key: const Key('with-contact'), contentPadding: EdgeInsets.zero, value: _contact, onChanged: (v) => _set(() => _contact = v), title: const Text('Ajouter les contacts')),
        SwitchListTile(key: const Key('with-assist'), contentPadding: EdgeInsets.zero, value: _assist, onChanged: (v) => _set(() => _assist = v), title: const Text('Ajouter les aides prévues'), subtitle: const Text('Elles peuvent révéler un besoin.')),
        if (s != null) ...[
          const SizedBox(height: Space.s),
          Text('Pas dans ce texte : ${s.left.join(', ').toLowerCase()}.', key: const Key('summary-left'), style: TextStyle(color: p.muted)),
        ],
      ]),
    );
  }
}

/// Demande d'arrivée tardive : un brouillon, jamais envoyé par l'application.
class LateArrivalScreen extends ConsumerStatefulWidget {
  final String tripId, itemId;
  const LateArrivalScreen({super.key, required this.tripId, required this.itemId});
  @override
  ConsumerState<LateArrivalScreen> createState() => _LateArrivalScreenState();
}

class _LateArrivalScreenState extends ConsumerState<LateArrivalScreen> {
  final _text = TextEditingController();
  LateArrival? _d;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await ref.read(repositoryProvider).lateArrival(widget.tripId, widget.itemId);
      if (!mounted) return;
      _text.text = d.text;
      setState(() {
        _d = d;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final phone = d?.contact?.phone;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Demande d’arrivée tardive')),
      bottomNavigationBar: d == null
          ? null
          : BottomActionBar(children: [
              PrimaryAction(
                key: const Key('late-copy'), label: 'Copier le texte', icon: Icons.copy_rounded,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _text.text));
                  if (context.mounted) showMessage(context, 'Texte copié. Rien n’a été envoyé.');
                },
              ),
              OutlinedButton.icon(key: const Key('late-share'), onPressed: () => ref.read(textSharerProvider)(_text.text), icon: const Icon(Icons.ios_share_rounded), label: const Text('Choisir une application')),
            ]),
      body: _error != null
          ? ErrorPanel.from(_error!, onRetry: _load)
          : d == null
              ? const Skeleton()
              : ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
                  Text(d.note, key: const Key('late-note'), style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: Space.m),
                  TextField(key: const Key('late-text'), controller: _text, minLines: 6, maxLines: null, decoration: const InputDecoration(labelText: 'Texte à relire', alignLabelWithHint: true)),
                  const SectionHeader('Contacter l’hébergement'),
                  if (d.contact == null)
                    Text('Aucun contact noté dans ce voyage. Vous le trouverez sur votre réservation.', style: TextStyle(color: context.palette.muted))
                  else ...[
                    Text(d.contact!.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (phone != null) ...[
                      const SizedBox(height: Space.s),
                      OutlinedButton.icon(onPressed: () => launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^+\d]'), ''))), icon: const Icon(Icons.phone_rounded), label: Text(phone, semanticsLabel: 'Appeler ${d.contact!.name}')),
                    ],
                  ],
                ]),
    );
  }
}
