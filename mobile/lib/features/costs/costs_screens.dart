import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/costs.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/trips.dart' show dayText;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../rooms/room_sheets.dart' show TextSheet;
import '../together/chat_pane.dart' show newTogetherClientId;
import 'cost_sheets.dart';
import '../together/widgets.dart' show HorizonPanel;
import 'costs_store.dart';

/// Un changement à la fois, avec son message.
mixin CostActions<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  CostKey get at;
  bool busy = false;
  Future<bool> act(Json change, String done) => _go(() => changeCosts(ref, at, change), done);
  Future<bool> actMine(Json body, String done) => _go(() => saveMyCosts(ref, at, body), done);
  Future<bool> _go(Future<String?> Function() f, String done) async {
    if (busy) return false;
    setState(() => busy = true);
    final e = await f();
    if (!mounted) return e == null;
    setState(() => busy = false);
    e == null ? showDone(context, done) : showMessage(context, e);
    return e == null;
  }
}

String _names(List<String> l) => l.length < 2 ? l.join() : '${l.take(l.length - 1).join(', ')} et ${l.last}';
/// Qui lit ces montants : dit avant d'écrire, jamais après.
String audienceText(List<String> names) => names.length == 1 ? 'Visible par ${names.single} seulement.' : 'Visible par ${_names(names)}.';

/// Frais d'une sortie : comptes partagés, puis mon budget que personne d'autre ne voit.
class OutingCostsScreen extends ConsumerStatefulWidget {
  final CostKey at;
  const OutingCostsScreen({super.key, required this.at});
  @override
  ConsumerState<OutingCostsScreen> createState() => _OutingCostsState();
}

class _OutingCostsState extends ConsumerState<OutingCostsScreen> with CostActions {
  @override
  CostKey get at => widget.at;
  /// Personnes choisies pour ouvrir les comptes. null : la proposition, celles qui ont dit venir.
  Set<String>? _chosen;

  Future<void> _sheet(String title, Widget child) => showAppSheet<void>(context, title: title, form: true, builder: (_) => child);

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(costsProvider(at));
    final c = v.value;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Frais de la sortie'), actions: [
        IconButton(tooltip: 'Actualiser les frais', icon: const Icon(Icons.refresh_rounded), onPressed: busy ? null : () => ref.invalidate(costsProvider(at))),
      ]),
      body: AsyncView<OutingCosts>(value: v, onRetry: () => ref.invalidate(costsProvider(at)), builder: _body),
      bottomNavigationBar: c == null || !c.canWrite || (c.started && !c.sees)
          ? null
          : BottomActionBar(children: [
              if (c.started)
                PrimaryAction(key: const Key('cost-add'), icon: Icons.add_rounded, label: 'Ajouter une dépense', busy: busy, onPressed: () => context.push(costsPath(at, '/new')))
              else
                PrimaryAction(key: const Key('costs-start'), label: 'Ouvrir les comptes', busy: busy, onPressed: () => act({'op': 'start', 'memberIds': _picked(c).toList()}, 'Comptes ouverts')),
            ]),
    );
  }

  Set<String> _picked(OutingCosts c) => _chosen ?? {for (final m in c.members) if (m.going || m.me) m.id};

  Widget _body(OutingCosts c) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        Text(c.title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: Space.s),
        if (!c.started) ..._start(c) else if (!c.sees) _outside(c) else ..._shared(c),
        ..._mine(c),
      ]);

  // ── Avant l'ouverture ──
  List<Widget> _start(OutingCosts c) {
    final picked = _picked(c);
    return [
      const Text('UNLIMITED fait les comptes et ne déplace aucun argent. Chacun rembourse par le moyen de son choix, puis le note ici.'),
      const SectionHeader('Qui partage ces frais ?'),
      if (!c.canWrite)
        const Text('Vous suivez ce groupe en lecture : vous ne pouvez pas ouvrir les comptes.')
      else ...[
        for (final m in c.members)
          CheckboxListTile(
            key: Key('member-${m.name}'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
            title: Text(m.me ? 'Vous' : m.name), subtitle: Text(m.me ? 'Toujours dans les comptes que vous ouvrez' : m.going ? 'A dit venir' : 'N’a pas dit venir'),
            value: m.me || picked.contains(m.id), onChanged: m.me || busy ? null : (on) => setState(() => _chosen = {...picked}..removeWhere((x) => x == m.id && on != true)..addAll([if (on == true) m.id])),
          ),
        const SizedBox(height: Space.s),
        _Note(icon: Icons.visibility_rounded, text: 'Seules les personnes choisies et l’organisateur, ${c.audience.first}, verront les montants. Vous pourrez ajouter quelqu’un plus tard.'),
      ],
    ];
  }

  Widget _outside(OutingCosts c) => GlassCard(
        key: const Key('costs-outside'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Vous n’êtes pas dans ces comptes', style: TextStyle(fontWeight: FontWeight.w700)),
          Text('${plural(c.count, 'personne')} y ${c.count > 1 ? 'partagent' : 'note'} des frais. Leurs montants ne vous sont pas montrés. Si vous participez, demandez à l’une d’elles de vous ajouter.'),
        ]),
      );

  // ── Comptes partagés ──
  List<Widget> _shared(OutingCosts c) {
    final p = context.palette;
    final real = [for (final e in c.expenses) if (!e.current.planned) e], planned = [for (final e in c.expenses) if (e.current.planned) e];
    final waiting = [for (final x in c.payments) if (x.canConfirm) x];
    return [
      HorizonPanel(builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (c.approval case final a?) Semantics(header: true, child: Text(toBeginningOfSentenceCase(a.nowText), key: const Key('my-balance'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: ink)))
            else const Text('Vous organisez cette sortie sans participer aux frais.', style: TextStyle(fontWeight: FontWeight.w700)),
            Text(c.actualTotals.isEmpty ? 'Aucune dépense payée pour l’instant.' : 'Déjà payé par le groupe : ${_names(c.actualTotals)}.'),
            if (c.plannedTotals.isNotEmpty) Text('Encore prévu : ${_names(c.plannedTotals)}. Ce n’est compté dans aucun solde.'),
          ])),
      if (c.currencies > 1) ...[const SizedBox(height: Space.s), const _Note(icon: Icons.currency_exchange_rounded, text: 'Plusieurs devises : chaque devise a son solde, elles ne sont jamais additionnées.')],
      if (c.approval case final a?) ..._approval(c, a),
      for (final x in waiting) _toConfirm(x),

      const SectionHeader('Pour être quitte'),
      if (c.settle.isEmpty) const Text('Personne ne doit rien.'),
      for (final t in c.settle) _transfer(c, t),
      if (c.payments.any((x) => !x.canConfirm)) MoreContent(always: true, about: 'remboursements notés', children: [for (final x in c.payments) if (!x.canConfirm) _payment(x)]),

      SectionHeader(real.isEmpty ? 'Dépenses payées' : 'Dépenses payées (${real.length})'),
      if (real.isEmpty) const Text('Aucune pour l’instant.'),
      for (final e in real) _expense(e),
      if (planned.isNotEmpty) ...[const SectionHeader('Dépenses prévues'), for (final e in planned) _expense(e)],

      const SectionHeader('Personnes'),
      for (final x in c.people) _person(c, x),
      Text(audienceText(c.audience), key: const Key('audience'), style: TextStyle(color: p.muted)),
      if (c.canWrite) ...[
        const SizedBox(height: Space.s),
        if (c.members.isNotEmpty) OutlinedButton.icon(key: const Key('person-add'), icon: const Icon(Icons.person_add_alt_1_rounded), label: const Text('Ajouter un membre du groupe'), onPressed: busy ? null : () => _addMember(c)),
        if (c.me != null) Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: OutlinedButton.icon(key: const Key('guest-add'), icon: const Icon(Icons.group_add_rounded), label: const Text('Ajouter une personne qui m’accompagne'), onPressed: busy ? null : _addGuest),
        ),
      ],
    ];
  }

  List<Widget> _approval(OutingCosts c, ({String? state, String? beforeText, String nowText}) a) {
    if (c.actualTotals.isEmpty && c.payments.isEmpty) return const [];
    final p = context.palette;
    return [
      const SizedBox(height: Space.s),
      GlassCard(
        key: Key('approval-${a.state ?? 'none'}'), tint: a.state == 'before' ? p.declared.withValues(alpha: 0.12) : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (a.state == 'now')
            Row(children: [Icon(Icons.check_circle_rounded, color: p.verified), const SizedBox(width: Space.s), const Expanded(child: Text('Vous avez approuvé ces comptes.', style: TextStyle(fontWeight: FontWeight.w700)))])
          else ...[
            Text(a.state == 'before' ? 'Les comptes ont changé depuis votre accord' : 'Ces comptes vous paraissent justes ?', style: const TextStyle(fontWeight: FontWeight.w700)),
            if (a.beforeText != null) Text('Au moment de votre accord : ${a.beforeText}. Maintenant : ${a.nowText}.'),
            const SizedBox(height: Space.s),
            OutlinedButton(key: const Key('approve'), onPressed: busy || !c.canWrite ? null : () => act({'op': 'approve', 'rev': c.rev}, 'Accord noté'), child: Text(a.state == 'before' ? 'J’ai relu, j’approuve à nouveau' : 'J’ai relu, j’approuve')),
          ],
        ]),
      ),
    ];
  }

  Widget _toConfirm(CostPayment x) => Padding(
        padding: const EdgeInsets.only(top: Space.s),
        child: GlassCard(
          key: Key('confirm-${x.id}'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${x.from} dit avoir remboursé ${x.text} à ${x.to}, ${dayText(x.on)}.', style: const TextStyle(fontWeight: FontWeight.w700)),
            const Text('Ce remboursement ne compte pas tant qu’il n’est pas confirmé.'),
            const SizedBox(height: Space.s),
            FilledButton(onPressed: busy ? null : () => act({'op': 'confirmPayment', 'id': x.id}, 'Remboursement confirmé'), child: actionLabel('Oui, bien reçu', '${x.text} de ${x.from}')),
            if (x.canCancel) TextButton(onPressed: busy ? null : () => _cancelPayment(x), child: actionLabel('Non, pas reçu', '${x.text} de ${x.from}')),
          ]),
        ),
      );

  Future<void> _cancelPayment(CostPayment x) async {
    if (await confirmAction(context, title: 'Annuler ce remboursement ?', body: '${x.text}, de ${x.from} à ${x.to}. Il restera lisible, marqué comme annulé, et ne comptera plus.', action: 'Annuler le remboursement', cancel: 'Garder') && mounted) {
      await act({'op': 'cancelPayment', 'id': x.id}, 'Remboursement annulé');
    }
  }

  Widget _payment(CostPayment x) => Padding(
        padding: const EdgeInsets.only(bottom: Space.s),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${x.from} à ${x.to} : ${x.text}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('${x.cancelled ? 'Annulé' : x.confirmed ? 'Reçu' : 'Pas encore confirmé par ${x.to}'}, ${dayText(x.on)}', style: TextStyle(color: context.palette.muted)),
          ])),
          if (x.canCancel) TextButton(onPressed: busy ? null : () => _cancelPayment(x), child: actionLabel('Annuler ce remboursement', '${x.text}, de ${x.from} à ${x.to}')),
        ]),
      );

  Widget _transfer(OutingCosts c, CostTransfer t) {
    final me = c.meId;
    final text = t.fromId == me ? 'Vous devez ${t.text} à ${t.to}' : t.toId == me ? '${t.from} vous doit ${t.text}' : '${t.from} doit ${t.text} à ${t.to}';
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(text, style: TextStyle(fontWeight: t.mine ? FontWeight.w700 : FontWeight.w400)),
        if (t.mine && c.canWrite) Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: OutlinedButton(key: Key('pay-${t.from}-${t.to}'), onPressed: busy ? null : () => _sheet(t.fromId == me ? 'J’ai remboursé ${t.to}' : '${t.from} m’a remboursé·e', PaymentSheet(at: at, transfer: t, sent: t.fromId == me)), child: actionLabel('Noter ce remboursement', text)),
        ),
      ]),
    );
  }

  Widget _expense(CostExpense e) {
    final r = e.current, p = context.palette, off = e.cancelled != null;
    return ListRow(
      key: Key('expense-${r.label}'),
      onTap: () => context.push(costsPath(at, '/${e.id}')),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.label, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text([if (off) 'Annulée', '${r.text}${r.payer == null ? '' : ', payé par ${r.payer}'}', if (e.history.isNotEmpty) 'corrigée'].join(' · '), style: TextStyle(color: p.muted)),
          ]),
        ),
        const Icon(Icons.chevron_right_rounded),
      ]),
    );
  }

  Widget _person(OutingCosts c, CostPerson x) {
    final line = [
      x.balanceText,
      if (x.out) 'retirée des prochaines dépenses',
      if (x.gone) 'a quitté le groupe',
      if (x.approved == 'now') 'a approuvé' else if (x.approved == 'before') 'avait approuvé une version d’avant',
    ].join(' · ');
    return AnswerRow(
      key: Key('person-${x.name}'), icon: x.guest ? Icons.group_rounded : Icons.person_rounded, label: x.me ? 'Vous' : x.name, value: toBeginningOfSentenceCase(line),
      onTap: !x.canLeave || busy || !c.canWrite || x.gone ? null : () async {
        final go = await showActionSheet<String>(context, title: x.me ? 'Vous' : x.name, actions: [
          if (x.out) (Icons.person_add_alt_1_rounded, 'Participer à nouveau', 'Pour les prochaines dépenses seulement.', 'return')
          else (Icons.person_remove_rounded, x.me ? 'Me retirer des prochaines dépenses' : 'Retirer des prochaines dépenses', 'Les dépenses déjà notées et leur solde ne changent pas.', 'leave'),
        ]);
        if (go != null && mounted) await act({'op': go, 'personId': x.id}, go == 'leave' ? 'Retrait noté. Les comptes passés ne changent pas.' : 'Participation reprise');
      },
    );
  }

  Future<void> _addMember(OutingCosts c) async {
    final m = await showActionSheet<CostMember>(context, title: 'Ajouter aux comptes', actions: [
      for (final m in c.members) (Icons.person_add_alt_1_rounded, m.name, null, m),
    ]);
    if (m == null || !mounted) return;
    if (await confirmAction(context, title: 'Ajouter ${m.name} ?', body: '${m.name} verra tous les montants déjà notés dans ces comptes. Ses parts commenceront à la prochaine dépense.', action: 'Ajouter', danger: false) && mounted) {
      await act({'op': 'addMember', 'memberId': m.id}, 'Personne ajoutée');
    }
  }

  Future<void> _addGuest() async {
    // Un seul identifiant par saisie : un double envoi n'ajoute pas deux personnes.
    final id = newTogetherClientId();
    final label = await showAppSheet<String>(context, title: 'Qui vous accompagne ?', form: true, builder: (_) => const TextSheet(
        label: 'Nom affiché', action: 'Ajouter', max: 40, help: 'Un mot suffit, par exemple « Mon aidante ». Les personnes des comptes le verront. Ses parts s’ajoutent aux vôtres ; vous pourrez l’exonérer pour une dépense.'));
    if (label != null && mounted) await act({'op': 'addGuest', 'id': id, 'label': label}, 'Personne ajoutée');
  }

  // ── Mon budget, à moi seul ──
  List<Widget> _mine(OutingCosts c) {
    final p = context.palette, own = c.own;
    return [
      const SectionHeader('Mon budget, visible par moi seul·e'),
      GlassCard(
        key: const Key('my-costs'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (c.cap case final cap?)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(cap.over ? Icons.error_rounded : Icons.check_circle_rounded, color: cap.over ? p.danger : p.verified),
              const SizedBox(width: Space.s),
              Expanded(child: Text(cap.over ? 'Plafond de ${own.capText} dépassé de ${cap.gapText}. Total pour vous : ${cap.spentText}.' : 'Il vous reste ${cap.gapText} sur ${own.capText}.', key: const Key('cap-text'), style: const TextStyle(fontWeight: FontWeight.w700))),
            ])
          else
            Text(own.capText == null ? 'Aucun plafond.' : 'Plafond : ${own.capText}.'),
          if (c.cap != null && c.currencies > 1) Text('Seuls les montants en euros sont comptés.', style: TextStyle(color: p.muted)),
          TextButton(key: const Key('cap-edit'), onPressed: busy ? null : () => _sheet('Mon plafond', CapSheet(at: at, own: own)), child: Text(own.capCents == null ? 'Fixer mon plafond' : 'Changer mon plafond')),
          for (final i in own.items)
            Row(children: [
              Expanded(child: Text('${i.label} : ${i.text}')),
              IconButton(tooltip: 'Supprimer ${i.label}', icon: const Icon(Icons.delete_outline_rounded), onPressed: busy ? null : () => _dropItem(own, i)),
            ]),
          TextButton(key: const Key('item-add'), onPressed: busy ? null : () => _sheet('Frais pour moi seul·e', ItemSheet(at: at, own: own)), child: const Text('Ajouter un frais personnel')),
          Text('Taxi, aide humaine, repas pris à part… Rien de ce cadre n’est montré au groupe ni ajouté aux comptes partagés.', style: TextStyle(color: p.muted)),
        ]),
      ),
    ];
  }

  Future<void> _dropItem(CostPrivate own, CostItem i) async {
    if (await confirmAction(context, title: 'Supprimer « ${i.label} » ?', action: 'Supprimer') && mounted) {
      await actMine(own.body(items: [for (final x in own.items) if (x.id != i.id) CostPrivate.itemJson(x.id, x.label, x.cents, x.currency)]), 'Frais supprimé');
    }
  }
}

class _Note extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Note({required this.icon, required this.text});
  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: context.palette.muted),
        const SizedBox(width: Space.s),
        Expanded(child: Text(text)),
      ]);
}

/// Parts d'une dépense : une ligne par personne, lue d'un seul tenant.
class SharesList extends StatelessWidget {
  final List<CostShare> shares;
  const SharesList(this.shares, {super.key});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final s in shares)
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: Space.m, children: [Text(s.name), Text(s.text, style: const TextStyle(fontWeight: FontWeight.w700))]),
            ),
          ),
      ]);
}

/// Une dépense : ses parts, et toutes ses versions. Une correction n'efface rien.
class ExpenseScreen extends ConsumerStatefulWidget {
  final CostKey at;
  final String id;
  const ExpenseScreen({super.key, required this.at, required this.id});
  @override
  ConsumerState<ExpenseScreen> createState() => _ExpenseState();
}

class _ExpenseState extends ConsumerState<ExpenseScreen> with CostActions {
  @override
  CostKey get at => widget.at;
  static String _when(DateTime d) => DateFormat("d MMMM 'à' HH 'h' mm", 'fr_FR').format(d);

  Future<void> _cancel(CostExpense e) async {
    final why = await showAppSheet<String>(context, title: 'Annuler cette dépense', form: true, builder: (_) => const TextSheet(
        label: 'Raison', action: 'Annuler la dépense', max: 200, help: 'Les personnes des comptes la liront. La dépense restera visible, marquée comme annulée, et ne comptera plus.'));
    if (why != null && mounted) await act({'op': 'cancel', 'id': e.id, 'n': e.current.n, 'reason': why}, 'Dépense annulée');
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(costsProvider(at));
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Dépense')),
      body: AsyncView<OutingCosts>(value: v, onRetry: () => ref.invalidate(costsProvider(at)), builder: (c) {
        final e = c.expense(widget.id);
        return e == null ? ErrorPanel.from(ApiException(404, 'not_found', 'Cette dépense n’est pas dans vos comptes.'), onRetry: () => ref.invalidate(costsProvider(at))) : _body(c, e);
      }),
    );
  }

  Widget _body(OutingCosts c, CostExpense e) {
    final r = e.current, p = context.palette;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Semantics(header: true, child: Text(r.label, style: Theme.of(context).textTheme.headlineSmall)),
      Text(r.text, style: Theme.of(context).textTheme.titleLarge),
      if (r.originalText != null) Text('Payé ${r.originalText}, converti par ${r.by}.'),
      Text(r.planned ? 'Dépense prévue : elle ne compte dans aucun solde.' : 'Payée par ${r.payer}.'),
      Text('Notée par ${(e.history.firstOrNull ?? r).by}, le ${_when((e.history.firstOrNull ?? r).at)}.', style: TextStyle(color: p.muted)),
      if (e.cancelled case final x?) Padding(
        padding: const EdgeInsets.only(top: Space.s),
        child: GlassCard(key: const Key('cancelled'), tint: p.danger.withValues(alpha: 0.10), child: Text('Annulée par ${x.by}, le ${_when(x.at)}.${x.reason == null ? '' : ' Raison : ${x.reason}'}', style: const TextStyle(fontWeight: FontWeight.w700))),
      ),
      const SectionHeader('Parts'),
      SharesList(r.shares),
      if (e.history.isNotEmpty) ...[
        const SectionHeader('Corrections'),
        for (final (i, h) in e.history.indexed) ...[
          Text('Version ${h.n} : ${h.label}, ${h.text}${h.payer == null ? '' : ', payée par ${h.payer}'}', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text([for (final s in h.shares) '${s.name} ${s.text}'].join(', ')),
          Builder(builder: (_) {
            final next = i + 1 < e.history.length ? e.history[i + 1] : r;
            return Text('Corrigée par ${next.by}, le ${_when(next.at)}.${next.reason == null ? '' : ' Raison : ${next.reason}'}', style: TextStyle(color: p.muted));
          }),
          const SizedBox(height: Space.m),
        ],
      ],
      if (e.canEdit && e.cancelled == null && c.canWrite) ...[
        const SizedBox(height: Space.l),
        OutlinedButton.icon(key: const Key('expense-edit'), icon: const Icon(Icons.edit_rounded), label: const Text('Corriger'), onPressed: busy ? null : () => context.push(costsPath(at, '/${e.id}/edit'))),
        TextButton(key: const Key('expense-cancel'), onPressed: busy ? null : () => _cancel(e), child: const Text('Annuler cette dépense')),
      ] else if (!e.canEdit && e.cancelled == null)
        Padding(padding: const EdgeInsets.only(top: Space.l), child: Text('Une erreur ? Seuls ${(e.history.firstOrNull ?? r).by} et l’organisateur peuvent la corriger.', style: TextStyle(color: p.muted))),
    ]);
  }
}
