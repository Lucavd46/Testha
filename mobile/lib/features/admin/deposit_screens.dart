import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/pieces.dart';
import '../../core/api/repository.dart';
import '../../core/api/trips.dart' show dayKey, dayOf;
import '../../core/device/papers.dart';
import '../../core/export/export_file.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../equipment/equipment_screens.dart' show leaveTo, saveError;
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../together/chat_pane.dart' show newTogetherClientId;
import 'admin_screens.dart' show frDate;
import 'paper_view.dart';
import 'piece_screens.dart';
import 'pieces_store.dart';

const depositHow = {
  'online': ('En ligne', Icons.computer_rounded),
  'mail': ('Par courrier', Icons.local_post_office_rounded),
  'desk': ('Au guichet', Icons.storefront_rounded),
  'other': ('Autrement', Icons.more_horiz_rounded),
};

/// Pièces choisies d'un dossier, listes officielle et personnelle réunies.
List<({String label, SlotPiece piece})> chosenPieces(AdminCase c) => [
      for (final i in c.checklist) if (i.piece != null) (label: i.label, piece: i.piece!),
      for (final i in c.mine) if (i.piece != null) (label: i.label, piece: i.piece!),
    ];
List<String> missingPieces(AdminCase c) => [for (final i in c.checklist) if (i.required && !i.done) i.label, for (final i in c.mine) if (i.kind == 'piece' && !i.done) i.label];

/// Noter un dépôt déjà fait par la personne. Fige la liste des versions remises.
class DepositScreen extends ConsumerStatefulWidget {
  final String caseId;
  const DepositScreen({super.key, required this.caseId});
  @override
  ConsumerState<DepositScreen> createState() => _DepositScreenState();
}

class _DepositScreenState extends ConsumerState<DepositScreen> {
  final _id = newTogetherClientId();
  final _reference = TextEditingController();
  String _on = dayKey(DateTime.now());
  String? _how, _error;
  Piece? _proof;
  bool _busy = false;

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  Future<void> _pickProof() async {
    try {
      final all = await ref.read(piecesProvider.future);
      if (!mounted) return;
      final proofs = [...all.where((p) => p.category == 'proof'), ...all.where((p) => p.category != 'proof')];
      if (proofs.isEmpty) return showMessage(context, 'Aucune pièce enregistrée. Vous pourrez ajouter un accusé de réception dans « Mes pièces ».');
      final id = await showActionSheet<String>(context, title: 'Votre preuve de dépôt', actions: [for (final p in proofs) (Icons.receipt_long_rounded, p.name, null, p.id), if (_proof != null) (Icons.close_rounded, 'Aucune', null, '')]);
      if (id != null && mounted) setState(() => _proof = proofs.where((p) => p.id == id).firstOrNull);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  Future<void> _save() async {
    if (_how == null) return setState(() => _error = 'Dites comment vous l’avez déposé.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = _reference.text.trim();
      await ref.read(repositoryProvider).addDeposit(widget.caseId, {'id': _id, 'on': _on, 'how': _how, 'reference': r.isEmpty ? null : r, 'proofId': _proof?.id});
      refreshPieces(ref);
      ref.invalidate(adminCasesProvider);
      if (!mounted) return;
      showDone(context, 'Dépôt noté');
      leaveTo(context, '/admin/cases/${widget.caseId}');
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(adminCaseProvider(widget.caseId));
    return UnsavedGuard(
      value: () => '$_how${_reference.text}${_proof?.id}',
      child: Scaffold(
        appBar: AppBar(title: const BarTitle('Noter un dépôt')),
        bottomNavigationBar: v.value == null ? null : BottomActionBar(children: [saveError(context, _error), PrimaryAction(key: const Key('deposit-save'), label: 'Noter ce dépôt', busy: _busy, onPressed: _save)]),
        body: AsyncView<AdminCase>(value: v, onRetry: () => ref.invalidate(adminCaseProvider(widget.caseId)), builder: _body),
      ),
    );
  }

  Widget _body(AdminCase c) {
    final p = context.palette, pieces = chosenPieces(c), missing = missingPieces(c);
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Text(c.title, style: Theme.of(context).textTheme.titleLarge),
      const Text('Pour garder la trace d’un dossier que vous avez déjà remis. UNLIMITED n’envoie rien à l’administration.'),
      const SizedBox(height: Space.m),
      AnswerRow(
        key: const Key('deposit-on'), icon: Icons.today_rounded, label: 'Déposé le', value: frDate(_on),
        onTap: () async {
          final now = DateTime.now();
          final d = await showDatePicker(context: context, initialDate: dayOf(_on), firstDate: DateTime(now.year - 5), lastDate: now, helpText: 'Date de dépôt');
          if (d != null) setState(() => _on = dayKey(d));
        },
      ),
      const SectionHeader('Comment ?'),
      RadioGroup<String>(
        groupValue: _how,
        onChanged: (h) => setState(() => _how = h),
        child: Column(children: [for (final e in depositHow.entries) RadioListTile<String>(key: Key('how-${e.key}'), contentPadding: EdgeInsets.zero, value: e.key, title: Text(e.value.$1), secondary: Icon(e.value.$2, color: p.primary))]),
      ),
      const SizedBox(height: Space.s),
      TextField(key: const Key('deposit-ref'), controller: _reference, maxLength: 60, decoration: const InputDecoration(labelText: 'Référence', helperText: 'Facultatif : numéro d’envoi ou de dossier', helperMaxLines: 8)),
      AnswerRow(key: const Key('deposit-proof'), icon: Icons.receipt_long_rounded, label: 'Preuve de dépôt', value: _proof?.name ?? 'Aucune', onTap: _pickProof),
      SectionHeader(pieces.isEmpty ? 'Aucune pièce choisie' : 'Ce qui sera noté comme remis'),
      if (pieces.isEmpty) const Text('Le dépôt sera noté sans liste de pièces.'),
      for (final x in pieces)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${x.piece.name}, version ${x.piece.version.number}', style: const TextStyle(fontWeight: FontWeight.w700)), Text(x.label, style: TextStyle(color: p.muted)), ValidityLine(x.piece.version)]))),
        ),
      if (missing.isNotEmpty) ...[
        const SectionHeader('Noté comme manquant'),
        for (final m in missing) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Text('• $m')),
      ],
      const SizedBox(height: Space.s),
      Text('Cette liste ne changera plus, même si vous remplacez une pièce plus tard.', style: TextStyle(color: p.muted)),
    ]);
  }
}

/// Un seul PDF avec les copies choisies : montré page par page, puis confié à l'application choisie.
class CaseExportScreen extends ConsumerStatefulWidget {
  final String caseId;
  const CaseExportScreen({super.key, required this.caseId});
  @override
  ConsumerState<CaseExportScreen> createState() => _CaseExportScreenState();
}

class _CaseExportScreenState extends ConsumerState<CaseExportScreen> {
  final _off = <String>{};
  final _name = TextEditingController(text: 'dossier');
  Uint8List? _pdf;
  List<String> _inside = const [];
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _build(List<({String label, SlotPiece piece})> all) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await openCopies(context, ref)) return;
      final parts = <Paper>[], names = <String>[];
      final seen = <String>{};
      for (final x in all) {
        final id = x.piece.version.id;
        if (_off.contains(id) || !seen.add(id)) continue;
        final paper = await readCopy(ref, id);
        if (paper == null) continue;
        parts.add(paper);
        names.add('${x.piece.name}, ${plural(paper.pages, 'page')}');
      }
      if (parts.isEmpty) {
        if (mounted) setState(() => _error = 'Choisissez au moins une copie présente sur ce téléphone.');
        return;
      }
      final pdf = await ref.read(papersProvider).bind(parts);
      if (mounted) {
        setState(() {
          _pdf = pdf;
          _inside = names;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = pieceError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _file {
    final n = _name.text.trim().replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').trim();
    return '${n.isEmpty ? 'dossier' : n}.pdf';
  }

  Future<void> _send() async {
    try {
      await shareBytes(ref.read(fileSharerProvider), name: _file, mimeType: 'application/pdf', bytes: _pdf!);
    } catch (_) {
      if (mounted) showMessage(context, 'Le partage ne s’est pas ouvert. Rien n’a été envoyé.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(adminCaseProvider(widget.caseId)), pdf = _pdf;
    final all = v.value == null ? const <({String label, SlotPiece piece})>[] : chosenPieces(v.requireValue);
    return PopScope(
      canPop: pdf == null,
      // Revenir depuis l'aperçu : l'assemblage est jeté, rien n'est parti.
      onPopInvokedWithResult: (did, _) {
        if (!did) setState(() => _pdf = null);
      },
      child: Scaffold(
        appBar: AppBar(title: BarTitle(pdf == null ? 'Préparer l’envoi' : 'Vérifier avant l’envoi')),
        bottomNavigationBar: v.value == null
            ? null
            : BottomActionBar(children: [
                saveError(context, _error),
                if (pdf == null)
                  PrimaryAction(key: const Key('export-build'), label: 'Assembler et vérifier', icon: Icons.picture_as_pdf_rounded, busy: _busy, onPressed: () => _build(all))
                else ...[
                  PrimaryAction(key: const Key('export-send'), label: 'Choisir où l’envoyer', icon: Icons.ios_share_rounded, onPressed: _send),
                  OutlinedButton(key: const Key('export-cancel'), onPressed: () => setState(() => _pdf = null), child: const Text('Annuler, ne rien envoyer')),
                ],
              ]),
        body: pdf != null ? _preview(pdf) : AsyncView<AdminCase>(value: v, onRetry: () => ref.invalidate(adminCaseProvider(widget.caseId)), builder: (_) => _choose(all)),
      ),
    );
  }

  Widget _choose(List<({String label, SlotPiece piece})> all) {
    final p = context.palette;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      const Text('Les copies cochées sont réunies dans un seul PDF, sur ce téléphone. Vous le verrez en entier avant de l’envoyer.'),
      const SizedBox(height: Space.m),
      if (all.isEmpty) const EmptyState(icon: Icons.description_rounded, title: 'Aucune pièce choisie', body: 'Choisissez d’abord des pièces dans la liste de cette démarche.'),
      for (final x in all)
        Builder(builder: (context) {
          final here = ref.watch(hasCopyProvider(x.piece.version.id)).value == true, id = x.piece.version.id;
          return CheckboxListTile(
            key: Key('export-$id'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
            value: here && !_off.contains(id),
            onChanged: here ? (on) => setState(() => on! ? _off.remove(id) : _off.add(id)) : null,
            title: Text(x.piece.name),
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(x.label), if (!here) Text('${copyText(x.piece.version, false)} : à joindre vous-même', style: TextStyle(color: p.declared, fontWeight: FontWeight.w700)), if (x.piece.version.state == 'expired') ValidityLine(x.piece.version)]),
          );
        }),
      const SizedBox(height: Space.m),
      TextField(key: const Key('export-name'), controller: _name, maxLength: 60, decoration: const InputDecoration(labelText: 'Nom du fichier', helperText: 'Il sera visible par la personne qui le reçoit.', helperMaxLines: 8, suffixText: '.pdf')),
    ]);
  }

  Widget _preview(Uint8List pdf) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        const Text('Voici exactement ce qui sera envoyé : ce nom de fichier et ces pages, rien d’autre.'),
        const SizedBox(height: Space.s),
        GlassCard(
          key: const Key('export-fields'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_file, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('${(pdf.length / 1024 / 1024).toStringAsFixed(1).replaceAll('.', ',')} Mo'),
            for (final n in _inside) Text('• $n'),
          ]),
        ),
        const SizedBox(height: Space.m),
        PaperView(bytes: pdf, mime: 'application/pdf'),
      ]);
}
