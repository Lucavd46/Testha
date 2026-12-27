import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/pieces.dart';
import '../../core/api/repository.dart';
import '../../core/notifications/reminders.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart' show syncReminders;
import '../together/widgets.dart' show showOptions;
import '../profile/needs_consent.dart';
import 'deposit_screens.dart' show depositHow;
import 'piece_screens.dart' show ValidityLine, showCopy;
import 'pieces_store.dart';

export '../../design/widgets/actions.dart' show BottomActionBar;

/// Freedom Admin : suivi personnel des démarches (MDPH, AAH, PCH, RQTH, CMI).
/// Privé, jamais partagé ; aucun document reçu par le serveur ; actions principales en bas de l'écran.

const adminKindLabels = {
  'MDPH': 'Dossier MDPH',
  'AAH': 'AAH',
  'PCH': 'PCH',
  'RQTH': 'RQTH',
  'CMI': 'Carte mobilité inclusion',
  'OTHER': 'Autre démarche',
};
const adminKindIcons = {
  'MDPH': Icons.folder_shared_rounded,
  'AAH': Icons.savings_rounded,
  'PCH': Icons.handshake_rounded,
  'RQTH': Icons.work_rounded,
  'CMI': Icons.credit_card_rounded,
  'OTHER': Icons.description_rounded,
};
const _months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

/// « 2027-05-10 » → « 10 mai 2027 ».
String frDate(String? d) {
  if (d == null || d.length < 10) return 'non renseignée';
  final p = d.split('-').map(int.parse).toList();
  return '${p[2]} ${_months[p[1] - 1]} ${p[0]}';
}

String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
bool _overdue(String dueOn) => dueOn.compareTo(_iso(DateTime.now())) < 0;

class AdminScreen extends ConsumerWidget {
  const AdminScreen({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final kind = await showOptions<String>(
      context,
      title: 'Quelle démarche suivre ?',
      body: 'Vous pourrez préciser les dates ensuite. Rien n’est envoyé à un organisme.',
      options: [for (final e in adminKindLabels.entries) (icon: adminKindIcons[e.key]!, label: e.value, value: e.key, danger: false)],
    );
    if (kind == null || !context.mounted) return;
    try {
      if (!await ensureNeedsConsent(context, ref)) {
        if (context.mounted) showMessage(context, consentMissing);
        return;
      }
      final c = await ref.read(repositoryProvider).createAdminCase({'kind': kind});
      ref.invalidate(adminCasesProvider);
      if (context.mounted) context.push('/admin/cases/${c.id}');
    } catch (e) {
      if (context.mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final cases = ref.watch(adminCasesProvider);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes démarches'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: () => ref.invalidate(adminCasesProvider), icon: const Icon(Icons.refresh_rounded)),
      ]),
      bottomNavigationBar: BottomActionBar(children: [
        PrimaryAction(onPressed: () => _create(context, ref), icon: Icons.add_rounded, label: 'Suivre une démarche'),
      ]),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(adminCasesProvider),
        child: AsyncView(
          value: cases,
          onRetry: () => ref.invalidate(adminCasesProvider),
          loadingLabel: 'Chargement des démarches',
          builder: (items) => ListView(
            padding: const EdgeInsets.all(Space.m),
            children: [
              GlassCard(
                key: const Key('my-pieces'),
                onTap: () => context.push('/admin/pieces'),
                child: Row(children: [
                  Icon(Icons.description_rounded, color: p.primary),
                  const SizedBox(width: Space.m),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Mes pièces', style: TextStyle(fontWeight: FontWeight.w700)), Text('Enregistrées une fois, utilisables dans plusieurs dossiers', style: TextStyle(color: p.muted))])),
                  const Icon(Icons.chevron_right_rounded),
                ]),
              ),
              const SizedBox(height: Space.m),
              if (items.isEmpty)
                const EmptyState(
                  icon: Icons.folder_open_rounded,
                  title: 'Aucune démarche suivie',
                  body: 'Suivez un dossier MDPH, une AAH, une PCH, une RQTH ou une carte mobilité inclusion : pièces à rassembler, délais officiels et rappels.',
                )
              else
                for (final c in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: GlassCard(
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        minTileHeight: kPrimaryTap + 16,
                        contentPadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 6),
                        leading: Icon(adminKindIcons[c.kind] ?? Icons.description_rounded, color: p.primary),
                        title: Text(c.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(c.statusLabel, style: TextStyle(color: p.muted)),
                          if (c.nextDeadline case final d?)
                            Text('${_overdue(d.dueOn) ? 'Échéance dépassée' : 'Prochaine échéance'} : ${frDate(d.dueOn)}',
                                style: TextStyle(color: _overdue(d.dueOn) ? p.danger : p.onSurface, fontWeight: FontWeight.w700)),
                        ]),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.push('/admin/cases/${c.id}'),
                      ),
                    ),
                  ),
              const SizedBox(height: Space.m),
              // Information de confiance : en bas et sans carte, elle ne pousse plus les démarches vers le bas.
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.lock_rounded, size: 20, color: p.accent),
                const SizedBox(width: Space.s),
                Expanded(child: Text('Vos démarches restent privées : jamais partagées dans Together ni dans le Freedom Pass. Aucun document n’est déposé dans UNLIMITED.', style: TextStyle(color: p.muted))),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class AdminCaseScreen extends ConsumerStatefulWidget {
  final String id;
  const AdminCaseScreen({super.key, required this.id});
  @override
  ConsumerState<AdminCaseScreen> createState() => _AdminCaseScreenState();
}

class _AdminCaseScreenState extends ConsumerState<AdminCaseScreen> {
  bool _busy = false;
  /// Partie affichée : 0 à faire, 1 dossier, 2 comprendre.
  int _part = 0;

  Future<void> _do(Future<void> Function(Repository r) f, {String? done}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
    });
    final repo = ref.read(repositoryProvider);
    final scheduler = ref.read(reminderSchedulerProvider);
    try {
      await f(repo);
      ref.invalidate(adminCaseProvider(widget.id));
      ref.invalidate(adminCasesProvider);
      // Échéances changées : rappels de l'appareil reprogrammés (planning et démarches ensemble).
      unawaited(syncReminders(repo, scheduler));
      if (done != null && mounted) showDone(context, done);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<String?> _pickDate(String? current, String help) async {
    final now = DateTime.now();
    final init = current == null ? now : DateTime.parse(current);
    final d = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 25),
      helpText: help,
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );
    return d == null ? null : _iso(d);
  }

  Future<void> _status(AdminCase c) async {
    final guide = await ref.read(adminGuideProvider.future);
    if (!mounted) return;
    final s = await showOptions<String>(context, title: 'Où en est la démarche ?', options: [
      for (final st in guide.statuses) (icon: st.key == c.status ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, label: st.label, value: st.key, danger: false),
    ]);
    if (s == null || s == c.status) return;
    final body = <String, dynamic>{'status': s};
    // Une seule interaction de plus, et seulement quand la date compte pour les délais.
    if (s == 'SUBMITTED' && c.submittedOn == null) {
      final d = await _pickDate(null, 'Date de dépôt');
      if (d != null) body['submittedOn'] = d;
    }
    if (s == 'DECIDED' && c.decidedOn == null) {
      final d = await _pickDate(null, 'Date de la notification');
      if (d != null) body['decidedOn'] = d;
    }
    await _do((r) => r.updateAdminCase(c.id, body), done: 'Statut mis à jour');
  }

  Future<void> _date(AdminCase c, String field, String help) async {
    final d = await _pickDate(switch (field) { 'submittedOn' => c.submittedOn, 'decidedOn' => c.decidedOn, _ => c.rightsEndOn }, help);
    if (d != null) await _do((r) => r.updateAdminCase(c.id, {field: d}), done: 'Date enregistrée, échéances recalculées');
  }

  /// Un seul champ dans une feuille : quitter sans enregistrer demande d'abord.
  Future<String?> _ask({required String title, required String label, required String example, required String action, int max = 120, int lines = 1}) {
    final text = TextEditingController();
    return showAppSheet<String>(
      context,
      form: true,
      title: title,
      builder: (ctx) => UnsavedGuard(
        value: () => text.text,
        child: ListenableBuilder(
          listenable: text,
          builder: (ctx, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: text, autofocus: true, maxLines: lines, maxLength: max, decoration: InputDecoration(labelText: label, helperText: example)),
            const SizedBox(height: Space.s),
            PrimaryAction(label: action, onPressed: text.text.trim().isEmpty ? null : () => Navigator.pop(ctx, text.text.trim())),
          ]),
        ),
      ),
    );
  }

  /// Choisir la pièce d'une ligne : déjà enregistrée, nouvelle, ou aucune.
  Future<void> _slot(AdminCase c, String slot, String label, SlotPiece? now, {MyItem? item}) async {
    var known = const <Piece>[];
    if (item?.kind != 'step') {
      try {
        known = await ref.read(piecesProvider.future);
      } catch (e) {
        if (mounted) showMessage(context, ApiException.from(e).message);
        return;
      }
    }
    if (!mounted) return;
    final a = await showActionSheet<String>(context, title: label, actions: [
      if (now != null) (Icons.description_rounded, 'Ouvrir « ${now.name} »', 'Voir, remplacer, corriger les dates', 'open'),
      if (item?.kind != 'step') ...[
        (Icons.add_rounded, 'Ajouter une nouvelle pièce', null, 'new'),
        for (final x in known) if (x.id != now?.id) (Icons.link_rounded, 'Utiliser « ${x.name} »', x.cases.isEmpty ? null : 'Déjà dans ${plural(x.cases.length, 'dossier')}', x.id),
      ],
      if (now != null) (Icons.link_off_rounded, 'Ne plus utiliser cette pièce ici', 'Elle reste dans « Mes pièces »', 'none'),
      if (item != null) (Icons.delete_outline_rounded, 'Retirer cette ligne de ma liste', null, 'remove'),
    ]);
    if (a == null || !mounted) return;
    switch (a) {
      case 'open':
        await context.push('/admin/pieces/${now!.id}');
      case 'new':
        // Le nom proposé reste court : le libellé officiel est une phrase.
        await context.push(Uri(path: '/admin/pieces/add', queryParameters: {'caseId': c.id, 'slot': slot, if (item != null) 'label': label.length > 80 ? label.substring(0, 80) : label}).toString());
      case 'remove':
        await _do((r) => r.deleteCaseItem(c.id, slot), done: 'Ligne retirée');
      default:
        await _do((r) => r.setCasePiece(c.id, slot, a == 'none' ? null : a), done: a == 'none' ? 'Pièce détachée' : 'Pièce choisie');
    }
    ref.invalidate(piecesProvider);
  }

  Future<void> _addItem(AdminCase c) async {
    final kind = await showActionSheet<String>(context, title: 'Ajouter à ma liste', actions: const [(Icons.description_rounded, 'Une pièce', 'Un document demandé en plus', 'piece'), (Icons.checklist_rounded, 'Une étape', 'Un rendez-vous, un appel, une copie à faire', 'step')]);
    if (kind == null || !mounted) return;
    final label = await _ask(title: kind == 'piece' ? 'Pièce en plus' : 'Étape', label: 'Quoi ?', example: kind == 'piece' ? 'Exemple : attestation de l’employeur' : 'Exemple : prendre rendez-vous avec le médecin', action: 'Ajouter');
    if (label != null) await _do((r) => r.addCaseItem(c.id, kind, label), done: 'Ajouté à votre liste');
  }

  Future<void> _addDeadline(AdminCase c) async {
    final label = await _ask(title: 'Nouvelle échéance', label: 'Quoi ?', example: 'Exemple : envoyer la photo d’identité', action: 'Choisir la date');
    if (label == null || !mounted) return;
    final d = await _pickDate(null, 'Date de l’échéance');
    if (d != null) await _do((r) => r.addAdminDeadline(c.id, label, d), done: 'Échéance ajoutée');
  }

  Future<void> _note(AdminCase c) async {
    final text = await _ask(title: 'Ajouter une note', label: 'Note', example: 'Exemple : appel à la MDPH, dossier complet', action: 'Enregistrer', max: 1000, lines: 4);
    if (text != null) await _do((r) => r.addAdminNote(c.id, text), done: 'Note ajoutée');
  }

  Future<void> _letter(AdminCase c) async {
    final tpl = await showOptions<String>(context, title: 'Préparer un courrier', body: 'Un brouillon à relire et compléter. UNLIMITED ne l’envoie jamais.', options: const [
      (icon: Icons.help_outline_rounded, label: 'Demander où en est le dossier', value: 'follow_up', danger: false),
      (icon: Icons.gavel_rounded, label: 'Contester une décision (recours préalable)', value: 'appeal', danger: false),
      (icon: Icons.autorenew_rounded, label: 'Lettre d’accompagnement d’un renouvellement', value: 'renewal_cover', danger: false),
    ]);
    if (tpl == null || !mounted) return;
    try {
      final l = await ref.read(repositoryProvider).adminLetter(c.id, tpl);
      ref.invalidate(adminCaseProvider(widget.id));
      if (mounted) await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AdminLetterScreen(letter: l)));
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  Future<void> _more(AdminCase c) async {
    final a = await showOptions<String>(context, title: c.title, options: const [
      (icon: Icons.note_add_rounded, label: 'Ajouter une note', value: 'note', danger: false),
      (icon: Icons.delete_outline_rounded, label: 'Supprimer la démarche', value: 'delete', danger: true),
    ]);
    if (!mounted) return;
    if (a == 'note') return _note(c);
    if (a == 'delete' && await confirmAction(context, title: 'Supprimer la démarche ?', body: 'Ses échéances et son historique seront effacés définitivement.', action: 'Supprimer')) {
      await _do((r) => r.deleteAdminCase(c.id));
      if (mounted) context.pop();
    }
  }

  bool _stacked(BuildContext context) => MediaQuery.textScalerOf(context).scale(14) >= 18 || MediaQuery.sizeOf(context).width < 400;

  Widget _statusButton(AdminCase c) => FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)),
        onPressed: _busy ? null : () => _status(c),
        icon: const Icon(Icons.flag_rounded),
        label: const Text('Statut'),
      );

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(adminCaseProvider(widget.id));
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: BarTitle(value.value?.title ?? 'Démarche')),
      bottomNavigationBar: value.value == null
          ? null
          : BottomActionBar(children: [
              // Texte agrandi ou écran étroit : « Statut » passe sur sa propre ligne, aucun libellé n'est coupé.
              if (_stacked(context)) _statusButton(value.requireValue),
              HandRow(children: [
                IconButton.outlined(
                  style: IconButton.styleFrom(minimumSize: Size.square(context.u.primaryTap)),
                  tooltip: 'Plus d’actions',
                  onPressed: _busy ? null : () => _more(value.requireValue),
                  icon: const Icon(Icons.more_horiz_rounded),
                ),
                const SizedBox(width: Space.s),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)),
                    onPressed: _busy ? null : () => _letter(value.requireValue),
                    icon: const Icon(Icons.edit_note_rounded),
                    label: const Text('Courrier'),
                  ),
                ),
                if (!_stacked(context)) ...[const SizedBox(width: Space.s), Expanded(child: _statusButton(value.requireValue))],
              ]),
            ]),
      body: AsyncView(
        value: value,
        onRetry: () => ref.invalidate(adminCaseProvider(widget.id)),
        loadingLabel: 'Chargement de la démarche',
        skeleton: SkeletonKind.detail,
        builder: (c) {
          final todo = <Widget>[
            const SectionHeader('Échéances'),
            if (c.deadlines.isEmpty)
              const GlassCard(child: Text('Renseignez la date de dépôt, de décision ou de fin des droits : les délais officiels seront calculés.'))
            else
              GlassCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (final d in c.deadlines)
                    CheckboxListTile(
                      controlAffinity: ListTileControlAffinity.leading,
                      value: d.done,
                      onChanged: _busy ? null : (v) => _do((r) => r.setAdminDeadlineDone(d.id, v ?? false)),
                      title: Text(d.label),
                      subtitle: Text('${!d.done && _overdue(d.dueOn) ? 'Dépassée : ' : ''}${frDate(d.dueOn)}${d.auto ? ' · calculée' : ''}',
                          style: TextStyle(color: !d.done && _overdue(d.dueOn) ? p.danger : p.muted, fontWeight: !d.done && _overdue(d.dueOn) ? FontWeight.w700 : null)),
                      secondary: d.auto
                          ? null
                          : IconButton(tooltip: 'Supprimer l’échéance « ${d.label} »', icon: const Icon(Icons.delete_outline_rounded), onPressed: _busy ? null : () async {
                              if (await confirmAction(context, title: 'Supprimer cette échéance ?', body: '« ${d.label} », ${frDate(d.dueOn)}. Son rappel sera supprimé aussi. Si c’est fait, cochez-la plutôt.', action: 'Supprimer') && mounted) {
                                await _do((r) => r.deleteAdminDeadline(d.id), done: 'Échéance supprimée');
                              }
                            }),
                    ),
                ]),
              ),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _busy ? null : () => _addDeadline(c), icon: const Icon(Icons.add_alarm_rounded), label: const Text('Ajouter une échéance'))),
            if (c.checklist.isNotEmpty) ...[
              SectionHeader('Liste officielle (${c.requiredDone}/${c.requiredCount} obligatoires)'),
              if (c.sources.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Text('Relue par UNLIMITED le ${frDate(c.sources.first.readOn)}. Votre organisme peut demander autre chose.', style: TextStyle(color: p.muted))),
              GlassCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (final i in c.checklist)
                    _PieceRow(
                      key: Key('slot-${i.key}'), label: '${i.label}${i.required ? '' : ' (facultatif)'}', hint: i.hint, done: i.done, piece: i.piece,
                      onDone: _busy ? null : (v) => _do((r) => r.setAdminChecklist(c.id, i.key, v)),
                      onPiece: _busy ? null : () => _slot(c, i.key, i.label, i.piece),
                    ),
                ]),
              ),
            ],
            const SectionHeader('Ma liste'),
            if (c.mine.isEmpty) const Text('Une pièce demandée en plus, une étape à ne pas oublier : ajoutez-la ici.'),
            if (c.mine.isNotEmpty)
              GlassCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (final i in c.mine)
                    _PieceRow(
                      key: Key('slot-${i.key}'), label: i.label, hint: i.kind == 'step' ? 'Étape' : null, done: i.done, piece: i.piece, step: i.kind == 'step',
                      onDone: _busy ? null : (v) => _do((r) => r.setCaseItem(c.id, i.key, v)),
                      onPiece: _busy ? null : () => _slot(c, i.key, i.label, i.piece, item: i),
                    ),
                ]),
              ),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(key: const Key('item-add'), onPressed: _busy ? null : () => _addItem(c), icon: const Icon(Icons.playlist_add_rounded), label: const Text('Ajouter à ma liste'))),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(key: const Key('case-export'), onPressed: () => context.push('/admin/cases/${c.id}/export'), icon: const Icon(Icons.picture_as_pdf_rounded), label: const Text('Réunir les pièces dans un PDF')),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(key: const Key('case-deposit'), onPressed: () => context.push('/admin/cases/${c.id}/deposit'), icon: const Icon(Icons.outbox_rounded), label: const Text('Noter un dépôt')),
            Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: Text('Cocher une pièce indique seulement que vous l’avez. Aucun document n’est déposé dans UNLIMITED : les copies restent sur ce téléphone.', style: TextStyle(color: p.muted)),
            ),
          ];
          final file = <Widget>[
            const SectionHeader('Dates du dossier'),
            GlassCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [
                _DateRow(label: 'Dépôt', value: c.submittedOn, onTap: () => _date(c, 'submittedOn', 'Date de dépôt')),
                _DateRow(label: 'Notification de la décision', value: c.decidedOn, onTap: () => _date(c, 'decidedOn', 'Date de la notification')),
                _DateRow(label: 'Fin des droits', value: c.rightsEndOn, onTap: () => _date(c, 'rightsEndOn', 'Date de fin des droits')),
              ]),
            ),
            const SectionHeader('Dépôts notés'),
            if (c.deposits.isEmpty) const Text('Aucun. Après avoir remis votre dossier, notez-le pour garder la liste de ce que vous avez donné.'),
            for (final d in c.deposits) _DepositCard(deposit: d, busy: _busy, onOpen: (x) => showCopy(context, ref, x.name, x.versionId), onDelete: () async {
              if (await confirmAction(context, title: 'Retirer ce dépôt noté ?', body: 'La liste de ce qui a été remis sera perdue. Le statut et la date du dossier ne changent pas.', action: 'Retirer') && mounted) await _do((r) => r.deleteDeposit(c.id, d.id), done: 'Dépôt retiré');
            }),
            const SectionHeader('Historique'),
            GlassCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final h in c.history)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: Text('${h.createdAt.toLocal().day.toString().padLeft(2, '0')}/${h.createdAt.toLocal().month.toString().padLeft(2, '0')}/${h.createdAt.toLocal().year} : ${h.note}'),
                  ),
              ]),
            ),
          ];
          final guide = <Widget>[
            if (c.facts.isNotEmpty) ...[
              const SectionHeader('Ce qu’il faut savoir'),
              GlassCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final f in c.facts) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $f')),
                  Text('Renouvellement : ${c.renewalText}', style: TextStyle(color: p.muted)),
                ]),
              ),
              const SectionHeader('Sources officielles'),
              GlassCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (final s in c.sources)
                    ListTile(
                      leading: Icon(Icons.verified_rounded, color: p.accent),
                      title: Text(s.label),
                      subtitle: Text([
                        if (s.publisherCheckedOn != null) 'Vérifiée par l’éditeur le ${frDate(s.publisherCheckedOn)}',
                        'Relue par UNLIMITED le ${frDate(s.readOn)}',
                      ].join('\n')),
                      trailing: const Icon(Icons.open_in_new_rounded),
                      onTap: () => launchUrl(Uri.parse(s.url), mode: LaunchMode.externalApplication),
                    ),
                ]),
              ),
            ],
          ];
          return ListView(padding: const EdgeInsets.all(Space.m), children: [
            // Où j'en suis, sans carte : c'est le titre de la page.
            if (c.guideName != c.title) ...[Text(c.guideName, style: t.titleMedium), const SizedBox(height: 2)],
            Text(c.guideShort, style: TextStyle(color: p.muted)),
            const SizedBox(height: Space.s),
            Row(children: [
              Icon(Icons.flag_rounded, color: p.primary, size: 22),
              const SizedBox(width: Space.s),
              Expanded(child: Text(c.statusLabel, semanticsLabel: 'Statut : ${c.statusLabel}', style: t.titleMedium?.copyWith(color: p.primary, fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: Space.s),
            // Page longue coupée en trois ; en affichage simplifié, la suite attend derrière « Voir plus ».
            if (!context.simplified) ...[
              SegmentChoice<int>(options: [const (0, 'À faire'), const (1, 'Dossier'), if (c.facts.isNotEmpty) const (2, 'Comprendre')], selected: _part, onChanged: (v) => setState(() => _part = v)),
              ...switch (_part) { 1 => file, 2 => guide, _ => todo },
            ] else ...[
              ...todo,
              MoreContent(about: 'dates, historique, sources', children: [...file, ...guide]),
            ],
            const SizedBox(height: Space.l),
          ]);
        },
      ),
    );
  }
}

/// Une ligne à cocher et, à côté, la pièce qui y répond. Une pièce choisie coche la ligne.
class _PieceRow extends StatelessWidget {
  final String label;
  final String? hint;
  final bool done, step;
  final SlotPiece? piece;
  final ValueChanged<bool>? onDone;
  final VoidCallback? onPiece;
  const _PieceRow({super.key, required this.label, this.hint, required this.done, this.piece, this.step = false, required this.onDone, required this.onPiece});
  @override
  Widget build(BuildContext context) {
    final x = piece;
    return CheckboxListTile(
      controlAffinity: ListTileControlAffinity.leading,
      value: done,
      onChanged: onDone == null || x != null ? null : (v) => onDone!(v ?? false),
      title: Text(label, style: TextStyle(color: context.palette.onSurface)),
      subtitle: x == null
          ? hint == null ? null : Text(hint!)
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${x.name}, version ${x.version.number}', style: TextStyle(color: context.palette.onSurface, fontWeight: FontWeight.w700)), ValidityLine(x.version)]),
      secondary: IconButton(tooltip: step ? 'Options : $label' : x == null ? 'Choisir une pièce : $label' : 'Pièce choisie : $label', icon: Icon(step ? Icons.more_horiz_rounded : x == null ? Icons.attach_file_rounded : Icons.description_rounded), onPressed: onPiece),
    );
  }
}

class _DepositCard extends ConsumerWidget {
  final Deposit deposit;
  final bool busy;
  final ValueChanged<DepositedPiece> onOpen;
  final VoidCallback onDelete;
  const _DepositCard({required this.deposit, required this.busy, required this.onOpen, required this.onDelete});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = deposit, p = context.palette;
    Widget line(DepositedPiece x, String under) {
      final here = ref.watch(hasCopyProvider(x.versionId)).value == true;
      return ListRow(
        key: Key('given-${d.id}-${x.versionId}'),
        onTap: here ? () => onOpen(x) : null,
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${x.name}, version ${x.number}', style: const TextStyle(fontWeight: FontWeight.w700)), if (under.isNotEmpty) Text(under, style: TextStyle(color: p.muted)), if (!here) Text('Copie absente de ce téléphone', style: TextStyle(color: p.muted))])),
          if (here) const Icon(Icons.visibility_rounded),
        ]),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        key: Key('deposit-${d.id}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${frDate(d.on)}, ${depositHow[d.how]?.$1.toLowerCase() ?? 'autrement'}', style: Theme.of(context).textTheme.titleMedium)),
            IconButton(tooltip: 'Retirer le dépôt du ${frDate(d.on)}', onPressed: busy ? null : onDelete, icon: const Icon(Icons.delete_outline_rounded)),
          ]),
          if (d.reference != null) Text('Référence : ${d.reference}'),
          if (d.proof case final x?) line(x, 'Preuve de dépôt'),
          if (d.pieces.isEmpty) const Text('Aucune pièce notée.'),
          for (final x in d.pieces) line(x, x.label),
          if (d.missing.isNotEmpty) Text('Manquait : ${d.missing.join(', ')}', style: TextStyle(color: p.declared)),
        ]),
      ),
    );
  }
}

class _DateRow extends StatelessWidget {
  final String label;
  final String? value;
  final VoidCallback onTap;
  const _DateRow({required this.label, required this.value, required this.onTap});
  @override
  Widget build(BuildContext context) => ListTile(
        minTileHeight: kPrimaryTap,
        title: Text(label),
        subtitle: Text(frDate(value)),
        trailing: Icon(Icons.edit_calendar_rounded, semanticLabel: 'Modifier la date : $label'),
        onTap: onTap,
      );
}

class AdminLetterScreen extends StatelessWidget {
  final AdminLetter letter;
  const AdminLetterScreen({super.key, required this.letter});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Brouillon de courrier')),
      bottomNavigationBar: BottomActionBar(children: [
        PrimaryAction(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: letter.body));
            if (context.mounted) showDone(context, 'Courrier copié : collez-le dans votre traitement de texte ou votre messagerie.');
          },
          icon: Icons.copy_rounded,
          label: 'Copier le courrier',
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(Space.m), children: [
        GlassCard(
          tint: p.declared.withValues(alpha: 0.14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(letter.notice, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: Space.xs),
            for (final c in letter.checks) Text('• $c'),
          ]),
        ),
        const SizedBox(height: Space.m),
        GlassCard(child: SelectableText(letter.body)),
      ]),
    );
  }
}
