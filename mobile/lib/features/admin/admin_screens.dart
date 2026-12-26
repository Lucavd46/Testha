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
import '../together/widgets.dart' show showOptions, confirmTogether;
import '../profile/needs_consent.dart';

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

/// Barre d'action inférieure : action principale atteignable au pouce, 56 dp ou plus.
class BottomActionBar extends StatelessWidget {
  final List<Widget> children;
  const BottomActionBar({super.key, required this.children});
  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: Space.s), children[i]],
          ]),
        ),
      );
}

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
      appBar: AppBar(title: const Text('Mes démarches')),
      bottomNavigationBar: BottomActionBar(children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)),
          onPressed: () => _create(context, ref),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Suivre une démarche'),
        ),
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
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.lock_rounded, color: p.accent),
                  const SizedBox(width: Space.s),
                  const Expanded(
                    child: Text('Vos démarches restent privées : jamais partagées dans Together ni dans le Freedom Pass. '
                        'Aucun document n’est déposé dans UNLIMITED.'),
                  ),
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
                        title: Text(c.title),
                        subtitle: Text([
                          c.statusLabel,
                          if (c.nextDeadline != null) '${_overdue(c.nextDeadline!.dueOn) ? 'Échéance dépassée' : 'Prochaine échéance'} : ${frDate(c.nextDeadline!.dueOn)}',
                        ].join('\n')),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.push('/admin/cases/${c.id}'),
                      ),
                    ),
                  ),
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
      if (done != null && mounted) showMessage(context, done);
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

  Future<void> _addDeadline(AdminCase c) async {
    final label = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouvelle échéance'),
        scrollable: true,
        content: TextField(controller: label, autofocus: true, maxLength: 120, decoration: const InputDecoration(labelText: 'Quoi ?', hintText: 'Ex. envoyer la photo d’identité')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Choisir la date')),
        ],
      ),
    );
    if (ok != true || label.text.trim().isEmpty) return;
    final d = await _pickDate(null, 'Date de l’échéance');
    if (d != null) await _do((r) => r.addAdminDeadline(c.id, label.text.trim(), d), done: 'Échéance ajoutée');
  }

  Future<void> _note(AdminCase c) async {
    final t = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ajouter une note'),
        scrollable: true,
        content: TextField(controller: t, autofocus: true, maxLines: 4, maxLength: 1000, decoration: const InputDecoration(labelText: 'Note', hintText: 'Ex. appel à la MDPH, dossier complet')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok == true && t.text.trim().isNotEmpty) await _do((r) => r.addAdminNote(c.id, t.text.trim()), done: 'Note ajoutée');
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
    if (a == 'delete' && await confirmTogether(context, 'Supprimer la démarche ?', 'Ses échéances et son historique seront effacés définitivement.')) {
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
      appBar: AppBar(title: Text(value.value?.title ?? 'Démarche')),
      bottomNavigationBar: value.value == null
          ? null
          : BottomActionBar(children: [
              // Texte agrandi ou écran étroit : « Statut » passe sur sa propre ligne, aucun libellé n'est coupé.
              if (_stacked(context)) _statusButton(value.requireValue),
              Row(children: [
                if (!_stacked(context)) ...[Expanded(child: _statusButton(value.requireValue)), const SizedBox(width: Space.s)],
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)),
                    onPressed: _busy ? null : () => _letter(value.requireValue),
                    icon: const Icon(Icons.edit_note_rounded),
                    label: const Text('Courrier'),
                  ),
                ),
                const SizedBox(width: Space.s),
                IconButton.outlined(
                  style: IconButton.styleFrom(minimumSize: Size.square(context.u.primaryTap)),
                  tooltip: 'Plus d’actions',
                  onPressed: _busy ? null : () => _more(value.requireValue),
                  icon: const Icon(Icons.more_horiz_rounded),
                ),
              ]),
            ]),
      body: AsyncView(
        value: value,
        onRetry: () => ref.invalidate(adminCaseProvider(widget.id)),
        loadingLabel: 'Chargement de la démarche',
        builder: (c) => ListView(
          padding: const EdgeInsets.all(Space.m),
          children: [
            GlassCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.guideName, style: t.titleMedium),
                const SizedBox(height: 4),
                Text(c.guideShort, style: TextStyle(color: p.muted)),
                const SizedBox(height: Space.s),
                Semantics(label: 'Statut : ${c.statusLabel}', excludeSemantics: true, child: Chip(avatar: Icon(Icons.flag_rounded, color: p.primary), label: Text(c.statusLabel))),
              ]),
            ),
            const SectionHeader('Échéances'),
            if (c.deadlines.isEmpty)
              const GlassCard(child: Text('Renseignez la date de dépôt, de décision ou de fin des droits : les délais officiels seront calculés.'))
            else
              GlassCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (final d in c.deadlines)
                    CheckboxListTile(
                      value: d.done,
                      onChanged: _busy ? null : (v) => _do((r) => r.setAdminDeadlineDone(d.id, v ?? false)),
                      title: Text(d.label),
                      subtitle: Text('${!d.done && _overdue(d.dueOn) ? 'Dépassée — ' : ''}${frDate(d.dueOn)}${d.auto ? ' · calculée' : ''}',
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
            const SectionHeader('Dates du dossier'),
            GlassCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [
                _DateRow(label: 'Dépôt', value: c.submittedOn, onTap: () => _date(c, 'submittedOn', 'Date de dépôt')),
                _DateRow(label: 'Notification de la décision', value: c.decidedOn, onTap: () => _date(c, 'decidedOn', 'Date de la notification')),
                _DateRow(label: 'Fin des droits', value: c.rightsEndOn, onTap: () => _date(c, 'rightsEndOn', 'Date de fin des droits')),
              ]),
            ),
            if (c.checklist.isNotEmpty) ...[
              SectionHeader('Pièces à rassembler (${c.requiredDone}/${c.requiredCount} obligatoires)'),
              GlassCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (final i in c.checklist)
                    CheckboxListTile(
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
            if (c.facts.isNotEmpty) ...[
              const SectionHeader('Ce qu’il faut savoir'),
              GlassCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final f in c.facts) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $f')),
                  Text('Renouvellement : ${c.renewalText}', style: TextStyle(color: p.muted)),
                ]),
              ),
              const SectionHeader('Sources officielles'),
              for (final s in c.sources)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: GlassCard(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(Icons.verified_rounded, color: p.accent),
                      title: Text(s.label),
                      subtitle: Text([
                        if (s.publisherCheckedOn != null) 'Vérifiée par l’éditeur le ${frDate(s.publisherCheckedOn)}',
                        'Relue par UNLIMITED le ${frDate(s.readOn)}',
                      ].join('\n')),
                      trailing: const Icon(Icons.open_in_new_rounded),
                      onTap: () => launchUrl(Uri.parse(s.url), mode: LaunchMode.externalApplication),
                    ),
                  ),
                ),
            ],
            const SectionHeader('Historique'),
            GlassCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final h in c.history)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: Text('${h.createdAt.toLocal().day.toString().padLeft(2, '0')}/${h.createdAt.toLocal().month.toString().padLeft(2, '0')}/${h.createdAt.toLocal().year} — ${h.note}'),
                  ),
              ]),
            ),
            const SizedBox(height: Space.l),
          ],
        ),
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
      appBar: AppBar(title: const Text('Brouillon de courrier')),
      bottomNavigationBar: BottomActionBar(children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: letter.body));
            if (context.mounted) showMessage(context, 'Courrier copié : collez-le dans votre traitement de texte ou votre messagerie.');
          },
          icon: const Icon(Icons.copy_rounded),
          label: const Text('Copier le courrier'),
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
