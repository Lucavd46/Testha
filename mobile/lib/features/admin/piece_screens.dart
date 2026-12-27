import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/pieces.dart';
import '../../core/api/repository.dart';
import '../../core/api/trips.dart' show dayKey, dayOf;
import '../../core/device/papers.dart';
import '../../core/device/phone_lock.dart';
import '../../core/notifications/reminders.dart';
import '../../core/offline/private_files.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../equipment/equipment_screens.dart' show leaveTo, saveError;
import '../life/life_providers.dart' show syncReminders;
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../profile/needs_consent.dart';
import '../together/chat_pane.dart' show newTogetherClientId;
import 'admin_screens.dart' show frDate;
import 'paper_view.dart';
import 'piece_reading.dart';
import 'pieces_store.dart';

/// Validité dite avec des mots et une icône, jamais par la seule couleur.
(IconData, Color, String) validityLook(PieceVersion v, Palette p) => switch (v.state) {
      'expired' => (Icons.error_rounded, p.danger, 'Plus valable depuis le ${frDate(v.until)}'),
      'soon' => (Icons.schedule_rounded, p.declared, 'Valable jusqu’au ${frDate(v.until)}, bientôt'),
      'ok' => (Icons.check_circle_rounded, p.verified, 'Valable jusqu’au ${frDate(v.until)}'),
      _ => (Icons.help_outline_rounded, p.muted, 'Validité non renseignée'),
    };

class ValidityLine extends StatelessWidget {
  final PieceVersion version;
  const ValidityLine(this.version, {super.key});
  @override
  Widget build(BuildContext context) {
    final (icon, color, text) = validityLook(version, context.palette);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, size: 20, color: color), const SizedBox(width: Space.xs), Expanded(child: Text(text, style: TextStyle(color: version.state == 'unknown' ? context.palette.muted : null, fontWeight: version.state == 'expired' ? FontWeight.w700 : null)))]);
  }
}

/// Où est le fichier : sur ce téléphone, ailleurs, ou nulle part.
String copyText(PieceVersion v, bool? here) => v.copyRemoved
    ? 'Copie retirée'
    : v.fileName == null
        ? 'Sans copie'
        : here == null
            ? 'Copie : recherche…'
            : here
                ? 'Copie chiffrée sur ce téléphone'
                : 'Copie absente de ce téléphone';

void refreshPieces(WidgetRef ref) {
  ref.invalidate(piecesProvider);
  ref.invalidate(hasCopyProvider);
  ref.invalidate(adminCaseProvider);
  // Une validité change les rappels de l'appareil.
  unawaited(syncReminders(ref.read(repositoryProvider), ref.read(reminderSchedulerProvider)));
}

Future<void> showCopy(BuildContext context, WidgetRef ref, String title, String versionId) async {
  if (!await openCopies(context, ref)) return;
  try {
    final paper = await readCopy(ref, versionId);
    if (!context.mounted) return;
    if (paper == null) return showMessage(context, 'Cette copie n’est pas sur ce téléphone.');
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PaperScreen(title: title, bytes: paper.bytes, mime: paper.mime)));
  } catch (e) {
    if (context.mounted) showMessage(context, pieceError(e));
  }
}

/// Mes pièces, réutilisables d'un dossier à l'autre.
class PiecesScreen extends ConsumerWidget {
  const PiecesScreen({super.key});

  Future<void> _lock(BuildContext context, WidgetRef ref, bool on) async {
    final lock = ref.read(pieceLockProvider.notifier);
    if (!on) {
      // Retirer la protection demande la même preuve que l'ouvrir.
      if (await openCopies(context, ref) && await ref.read(pieceLockProvider.future)) await lock.save(false);
      return;
    }
    if (!await ref.read(phoneLockProvider).available()) {
      if (context.mounted) showMessage(context, 'Ce téléphone n’a pas de verrouillage d’écran. Ajoutez un code dans ses réglages, puis revenez.');
      return;
    }
    if (await lock.ask()) {
      await lock.save(true);
      if (context.mounted) showDone(context, 'Copies protégées');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(piecesProvider), p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes pièces')),
      bottomNavigationBar: BottomActionBar(children: [PrimaryAction(key: const Key('piece-add'), label: 'Ajouter une pièce', icon: Icons.add_rounded, onPressed: () => context.push('/admin/pieces/add'))]),
      body: AsyncView<List<Piece>>(
        value: v,
        onRetry: () => ref.invalidate(piecesProvider),
        builder: (items) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          if (items.isEmpty)
            const EmptyState(icon: Icons.description_rounded, title: 'Aucune pièce', body: 'Ajoutez une carte d’identité ou un justificatif une seule fois, puis choisissez-le dans chaque dossier.'),
          for (final x in items)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(
                key: Key('piece-${x.id}'),
                onTap: () => context.push('/admin/pieces/${x.id}'),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(x.name, style: Theme.of(context).textTheme.titleMedium),
                      Text('${pieceCategories[x.category] ?? 'Autre'}${x.cases.isEmpty ? ', dans aucun dossier' : ', dans ${plural(x.cases.length, 'dossier')}'}', style: TextStyle(color: p.muted)),
                      ValidityLine(x.latest),
                      Text(copyText(x.latest, ref.watch(hasCopyProvider(x.latest.id)).value), style: TextStyle(color: p.muted)),
                    ]),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ]),
              ),
            ),
          const SizedBox(height: Space.m),
          SwitchListTile(
            key: const Key('piece-lock'), contentPadding: EdgeInsets.zero, value: ref.watch(pieceLockProvider).value ?? false,
            title: const Text('Demander le code du téléphone'),
            subtitle: const Text('Pour ouvrir ou envoyer une copie : code, doigt ou visage, comme pour déverrouiller ce téléphone.'),
            onChanged: (on) => _lock(context, ref, on),
          ),
          const SizedBox(height: Space.s),
          Text('Les copies sont chiffrées et restent sur ce téléphone : UNLIMITED ne les reçoit pas. Elles sont effacées si vous vous déconnectez ou désinstallez l’application. Gardez vos originaux.', style: TextStyle(color: p.muted)),
        ]),
      ),
    );
  }
}

/// Une pièce, ses versions et les dossiers qui l'utilisent.
class PieceScreen extends ConsumerStatefulWidget {
  final String id;
  const PieceScreen({super.key, required this.id});
  @override
  ConsumerState<PieceScreen> createState() => _PieceScreenState();
}

class _PieceScreenState extends ConsumerState<PieceScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() f, [String? done]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      refreshPieces(ref);
      if (mounted && done != null) showDone(context, done);
    } catch (e) {
      if (mounted) showMessage(context, pieceError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _version(Piece x, PieceVersion v, bool here) async {
    final a = await showActionSheet<String>(context, title: '${x.name}, version ${v.number}', actions: [
      if (here) (Icons.visibility_rounded, 'Voir la copie', null, 'see'),
      (Icons.event_rounded, 'Corriger les dates', null, 'dates'),
      if (v.fileName != null) (Icons.delete_outline_rounded, 'Retirer la copie', 'Du téléphone ; la fiche et les dépôts notés restent', 'copy'),
    ]);
    if (a == null || !mounted) return;
    final repo = ref.read(repositoryProvider);
    if (a == 'see') return showCopy(context, ref, x.name, v.id);
    if (a == 'dates') {
      final d = await showAppSheet<(String?, String?)>(context, title: 'Dates de la version ${v.number}', form: true, builder: (_) => _DatesSheet(issuedOn: v.issuedOn, validUntil: v.validUntil));
      if (d != null) await _run(() => repo.setPieceDates(x.id, v.id, issuedOn: d.$1, validUntil: d.$2), 'Dates enregistrées');
      return;
    }
    final used = v.deposits.isEmpty ? '' : ' Cette version a été remise pour ${v.deposits.map((d) => d.title).join(', ')} : la liste du dépôt reste, mais vous ne pourrez plus relire ce qui a été remis.';
    if (!await confirmAction(context, title: 'Retirer cette copie ?', body: 'Le fichier est effacé de ce téléphone. Votre original n’est pas touché.$used', action: 'Retirer la copie') || !mounted) return;
    await _run(() async {
      await ref.read(privateFilesProvider).remove(copyName(v.id));
      await repo.removePieceCopy(x.id, v.id);
    }, 'Copie retirée');
  }

  Future<void> _delete(Piece x) async {
    if (!await confirmAction(context, title: 'Effacer « ${x.name} » ?', body: 'Toutes ses versions et ses copies sont effacées, et ${x.cases.isEmpty ? 'aucun dossier ne l’utilise' : 'elle quitte ${plural(x.cases.length, 'dossier')}'}. Les dépôts déjà notés gardent la liste écrite de ce qui a été remis.', action: 'Effacer') || !mounted) return;
    await _run(() async {
      for (final v in x.versions) {
        await ref.read(privateFilesProvider).remove(copyName(v.id));
      }
      await ref.read(repositoryProvider).deletePiece(x.id);
      if (mounted) leaveTo(context, '/admin/pieces');
    }, 'Pièce effacée');
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(piecesProvider);
    final x = v.value?.where((e) => e.id == widget.id).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: BarTitle(x?.name ?? 'Pièce'), actions: [if (x != null) IconButton(key: const Key('piece-delete'), tooltip: 'Effacer cette pièce', onPressed: _busy ? null : () => _delete(x), icon: const Icon(Icons.delete_outline_rounded))]),
      bottomNavigationBar: x == null ? null : BottomActionBar(children: [PrimaryAction(key: const Key('piece-replace'), label: 'Remplacer par une nouvelle version', icon: Icons.autorenew_rounded, busy: _busy, onPressed: () => context.push('/admin/pieces/add?pieceId=${x.id}'))]),
      body: AsyncView<List<Piece>>(
        value: v,
        onRetry: () => ref.invalidate(piecesProvider),
        builder: (_) => x == null ? const EmptyState(icon: Icons.description_rounded, title: 'Cette pièce n’existe plus', body: 'Revenez à la liste de vos pièces.') : _body(x),
      ),
    );
  }

  Widget _body(Piece x) {
    final p = context.palette, t = Theme.of(context).textTheme;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Text(pieceCategories[x.category] ?? 'Autre', style: TextStyle(color: p.muted)),
      const SectionHeader('Dans vos dossiers'),
      if (x.cases.isEmpty) const Text('Aucun pour l’instant. Ouvrez une démarche, puis choisissez cette pièce dans sa liste.'),
      for (final c in x.cases)
        ListRow(
          onTap: () => context.push('/admin/cases/${c.id}'),
          child: Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(c.title, style: const TextStyle(fontWeight: FontWeight.w700)), Text(c.statusLabel, style: TextStyle(color: p.muted))])), const Icon(Icons.chevron_right_rounded)]),
        ),
      const SectionHeader('Versions'),
      for (final v in x.versions)
        Builder(builder: (context) {
          final here = ref.watch(hasCopyProvider(v.id)).value;
          return Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: GlassCard(
              key: Key('version-${v.number}'),
              onTap: _busy ? null : () => _version(x, v, here == true),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Version ${v.number}${v == x.latest ? ', actuelle' : ''}', style: t.titleMedium),
                    if (v.issuedOn != null) Text('Datée du ${frDate(v.issuedOn)}'),
                    ValidityLine(v),
                    Text(copyText(v, here), style: TextStyle(color: p.muted)),
                    for (final d in v.deposits) Text('Remise le ${frDate(d.on)} pour ${d.title}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                ),
                const Icon(Icons.more_horiz_rounded),
              ]),
            ),
          );
        }),
    ]);
  }
}

class _DatesSheet extends StatefulWidget {
  final String? issuedOn, validUntil;
  const _DatesSheet({required this.issuedOn, required this.validUntil});
  @override
  State<_DatesSheet> createState() => _DatesSheetState();
}

class _DatesSheetState extends State<_DatesSheet> {
  late String? _issued = widget.issuedOn, _until = widget.validUntil;
  @override
  Widget build(BuildContext context) => UnsavedGuard(
        value: () => '$_issued $_until',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PieceDate(role: DateRole.issued, value: _issued, onChanged: (v) => setState(() => _issued = v)),
          PieceDate(role: DateRole.until, value: _until, onChanged: (v) => setState(() => _until = v)),
          saveError(context, _wrong(_issued, _until)),
          const SizedBox(height: Space.m),
          PrimaryAction(key: const Key('dates-save'), label: 'Enregistrer les dates', onPressed: _wrong(_issued, _until) != null ? null : () => Navigator.pop(context, (_issued, _until))),
        ]),
      );
}

String? _wrong(String? issued, String? until) => issued != null && until != null && issued.compareTo(until) > 0 ? 'La fin de validité est avant la date du document.' : null;

/// Une date facultative, avec les lectures possibles quand le document est ambigu.
class PieceDate extends StatelessWidget {
  final DateRole role;
  final String? value;
  final List<ReadDate> read;
  final ValueChanged<String?> onChanged;
  const PieceDate({super.key, required this.role, required this.value, required this.onChanged, this.read = const []});
  @override
  Widget build(BuildContext context) {
    final label = role == DateRole.issued ? 'Date du document' : 'Valable jusqu’au';
    final mine = read.where((r) => r.role == role).toList();
    final doubt = mine.length > 1 || mine.any((r) => !isSure(r));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AnswerRow(
        key: Key('date-${role.name}'), icon: role == DateRole.issued ? Icons.today_rounded : Icons.event_available_rounded, label: label, value: frDate(value),
        onTap: () async {
          final now = DateTime.now();
          final d = await showDatePicker(context: context, initialDate: value == null ? now : dayOf(value!), firstDate: DateTime(1950), lastDate: DateTime(now.year + 30), helpText: label);
          if (d != null) onChanged(dayKey(d));
        },
      ),
      if (doubt) ...[
        Text('À choisir : le document peut se lire de plusieurs façons.', key: Key('doubt-${role.name}'), style: TextStyle(color: context.palette.declared, fontWeight: FontWeight.w700)),
        for (final r in mine)
          for (final o in r.options)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: OutlinedButton.icon(
                key: Key('read-${role.name}-$o'), onPressed: () => onChanged(o), icon: Icon(value == o ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded),
                label: Text('${frDate(o)}, écrit « ${r.written} »', semanticsLabel: '$label : ${frDate(o)}, écrit ${r.written}${value == o ? ', choisi' : ''}'),
              ),
            ),
      ],
      if (value != null) Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => onChanged(null), child: Text('Enlever cette date', semanticsLabel: 'Enlever la date : $label'))),
    ]);
  }
}

/// Ajouter une pièce, ou une nouvelle version d'une pièce.
class PieceFormScreen extends ConsumerStatefulWidget {
  final String? pieceId, caseId, slot, label;
  const PieceFormScreen({super.key, this.pieceId, this.caseId, this.slot, this.label});
  @override
  ConsumerState<PieceFormScreen> createState() => _PieceFormScreenState();
}

class _PieceFormScreenState extends ConsumerState<PieceFormScreen> {
  /// Le même identifiant à chaque essai : un envoi répété après une coupure ne crée pas de doublon.
  final _versionId = newTogetherClientId();
  late final _name = TextEditingController(text: widget.label ?? '');
  late String _category = widget.slot == null ? 'other' : _slotCategory[widget.slot] ?? 'other';
  Paper? _paper;
  String? _file, _issued, _until, _error;
  Reading? _reading;
  bool _busy = false;
  static const _slotCategory = {'form': 'form', 'medical': 'medical', 'hearing': 'medical', 'vision': 'medical', 'id': 'identity', 'address': 'address'};
  bool get _replace => widget.pieceId != null;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final f = await ref.read(piecePickerProvider)();
      if (f == null) return;
      if (f.bytes.length > 10 * 1024 * 1024) return setState(() => _error = 'Fichier trop lourd : 10 Mo au plus.');
      final ext = f.name.split('.').last.toLowerCase();
      final paper = await ref.read(papersProvider).prepare(f.bytes, ext == 'pdf' ? 'application/pdf' : 'image/$ext');
      if (!mounted) return;
      final r = readPiece(paper.text, f.name);
      setState(() {
        _paper = paper;
        // Une photo est convertie : son nom suit.
        _file = paper.mime == 'application/pdf' ? f.name : f.name.replaceFirst(RegExp(r'\.[^.]+$'), '.jpg');
        if (_file!.length > 120) _file = _file!.substring(_file!.length - 120);
        _reading = r;
        // Le classement déjà choisi par la personne, ou par la ligne du dossier, n'est pas écrasé.
        if (_name.text.trim().isEmpty && r.name != null) _name.text = r.name!;
        if (_category == 'other' && r.category != null) _category = r.category!;
        _issued = sureDate(r, DateRole.issued);
        _until = sureDate(r, DateRole.until);
      });
    } catch (e) {
      if (mounted) setState(() => _error = pieceError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (!_replace && _name.text.trim().isEmpty) return setState(() => _error = 'Donnez un nom à cette pièce.');
    if (!await askNeedsConsent(context, ref)) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(repositoryProvider), paper = _paper;
    final files = ref.read(privateFilesProvider), session = files.session;
    try {
      final version = {'id': _versionId, 'issuedOn': _issued, 'validUntil': _until, 'file': paper == null ? null : {'name': _file, 'mime': paper.mime, 'size': paper.bytes.length}};
      if (_replace) {
        await repo.addPieceVersion(widget.pieceId!, version);
      } else {
        await repo.addPiece({'name': _name.text.trim(), 'category': _category, 'version': version, if (widget.caseId != null && widget.slot != null) 'use': {'caseId': widget.caseId, 'slot': widget.slot}});
      }
      if (paper != null) await files.put(copyName(_versionId), paper.bytes, session: session);
      refreshPieces(ref);
      if (!mounted) return;
      showDone(context, _replace ? 'Nouvelle version enregistrée' : 'Pièce enregistrée');
      leaveTo(context, widget.caseId == null ? '/admin/pieces' : '/admin/cases/${widget.caseId}');
    } catch (e) {
      if (mounted) setState(() => _error = pieceError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, paper = _paper, wrong = _wrong(_issued, _until);
    final read = _reading;
    final proposed = read != null && (read.category != null || read.dates.isNotEmpty);
    return UnsavedGuard(
      value: () => '${_name.text}|$_file|$_issued|$_until',
      child: Scaffold(
        appBar: AppBar(title: BarTitle(_replace ? 'Nouvelle version' : 'Ajouter une pièce')),
        bottomNavigationBar: BottomActionBar(children: [
          saveError(context, _error ?? wrong),
          PrimaryAction(key: const Key('piece-save'), label: proposed ? 'C’est exact, enregistrer' : 'Enregistrer', busy: _busy, onPressed: wrong != null ? null : _save),
        ]),
        body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          if (_replace) const Padding(padding: EdgeInsets.only(bottom: Space.m), child: Text('Les dossiers à préparer utiliseront cette version. Les dépôts déjà notés gardent l’ancienne.')),
          if (paper == null) ...[
            OutlinedButton.icon(key: const Key('piece-pick'), onPressed: _busy ? null : _pick, icon: const Icon(Icons.attach_file_rounded), label: const Text('Choisir un PDF ou une photo')),
            const SizedBox(height: Space.xs),
            Text('Facultatif. La copie reste chiffrée sur ce téléphone, sans la position GPS des photos. UNLIMITED ne la reçoit pas.', style: TextStyle(color: p.muted)),
          ] else
            GlassCard(
              key: const Key('piece-file'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(_file!, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(plural(paper.pages, 'page'), style: TextStyle(color: p.muted)),
                Wrap(spacing: Space.s, children: [
                  TextButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PaperScreen(title: _file!, bytes: paper.bytes, mime: paper.mime))), icon: const Icon(Icons.visibility_rounded), label: const Text('Voir')),
                  TextButton.icon(onPressed: _busy ? null : _pick, icon: const Icon(Icons.swap_horiz_rounded), label: const Text('Changer de fichier')),
                ]),
              ]),
            ),
          if (_busy) const Padding(padding: EdgeInsets.only(top: Space.s), child: LinearProgressIndicator(semanticsLabel: 'En cours')),
          if (read != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.m),
              child: Text(proposed ? 'Proposé d’après le document, lu sur ce téléphone. Vérifiez chaque ligne.' : 'Rien n’a pu être lu dans ce document. Remplissez ce que vous savez.', key: const Key('piece-reading'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          if (!_replace) ...[
            const SizedBox(height: Space.m),
            TextField(key: const Key('piece-name'), controller: _name, maxLength: 80, maxLines: null, decoration: const InputDecoration(labelText: 'Nom')),
            const SizedBox(height: Space.s),
            DropdownButtonFormField<String>(
              key: ValueKey('category-$_category'), initialValue: _category, isExpanded: true, itemHeight: null,
              decoration: const InputDecoration(labelText: 'Type'),
              items: [for (final e in pieceCategories.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _category = v!),
            ),
          ],
          const SectionHeader('Dates, si le document en porte'),
          PieceDate(role: DateRole.issued, value: _issued, read: read?.dates ?? const [], onChanged: (v) => setState(() => _issued = v)),
          PieceDate(role: DateRole.until, value: _until, read: read?.dates ?? const [], onChanged: (v) => setState(() => _until = v)),
        ]),
      ),
    );
  }
}

