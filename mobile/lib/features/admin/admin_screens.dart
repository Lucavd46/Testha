import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/notifications/reminders.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart' show syncReminders;
import '../together/widgets.dart' show showOptions;
import '../profile/needs_consent.dart';

export '../../design/widgets/actions.dart' show BottomActionBar;

/// Freedom Admin : suivi personnel des démarches (MDPH, AAH, PCH, RQTH, CMI).
/// Privé, jamais partagé ; aucun document stocké ; actions principales en bas de l'écran.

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
              SectionHeader('Pièces à rassembler (${c.requiredDone}/${c.requiredCount} obligatoires)'),
              GlassCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (final i in c.checklist)
                    CheckboxListTile(
                      controlAffinity: ListTileControlAffinity.leading,
                      value: i.done,
                      onChanged: _busy ? null : (v) => _do((r) => r.setAdminChecklist(c.id, i.key, v ?? false)),
                      title: Text('${i.label}${i.required ? '' : ' (facultatif)'}'),
                      subtitle: i.hint == null ? null : Text(i.hint!),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text('Cocher une pièce indique seulement que vous l’avez. Aucun document n’est déposé dans UNLIMITED.', style: TextStyle(color: p.muted)),
              ),
            ],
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
