import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_screen.dart' show isoDate;
import '../life/life_widgets.dart' show minutesLabel;
import 'activity.dart';
import 'chat_pane.dart' show newTogetherClientId;
import 'outing_form.dart' show PlaceBrief, pickTogetherPlace;
import 'safety_actions.dart';
import 'widgets.dart';

String periodText(String from, String to) => from == to ? cap(dayLabel(DateTime.parse(from))) : 'Du ${dayLabel(DateTime.parse(from))} au ${dayLabel(DateTime.parse(to))}';
String commonSlotText(CommonSlot s) => '${dayLabel(s.startAt)} à ${hm(s.startAt)}, jusqu’à ${hm(s.endAt)}${s.endAt.day != s.startAt.day ? ' le lendemain' : ''}';

/// Accès depuis la page du groupe.
class ConsultTile extends StatelessWidget {
  final Consult consult;
  final VoidCallback? onTap;
  const ConsultTile(this.consult, {super.key, required this.onTap});
  @override
  Widget build(BuildContext context) => ActionTile(
        key: Key('consult-${consult.id}'), icon: Icons.groups_rounded, title: consult.title, onTap: onTap,
        subtitle: consult.waitsForMe ? 'Dites quand vous êtes libre' : switch (consult.state) {
          'ALL_ANSWERED' => 'Un créneau convient',
          'NO_COMMON' => 'Aucun créneau commun',
          _ => 'Réponses attendues',
        },
      );
}

/// Pour refaire une consultation avec les mêmes réglages. Les réponses ne sont pas reprises : elles datent.
class ConsultDraft {
  final String? title;
  final int? durationMin;
  final Set<String> optionalIds;
  const ConsultDraft({this.title, this.durationMin, this.optionalIds = const {}});
}

// ── Demander ──
class ConsultFormScreen extends ConsumerStatefulWidget {
  final String groupId;
  final ConsultDraft draft;
  const ConsultFormScreen({super.key, required this.groupId, this.draft = const ConsultDraft()});
  @override
  ConsumerState<ConsultFormScreen> createState() => _ConsultFormState();
}

class _ConsultFormState extends ConsumerState<ConsultFormScreen> with BusyAction {
  late final _title = TextEditingController(text: widget.draft.title ?? '');
  late final Live<TogetherGroup> _group = Live(() => ref.read(repositoryProvider).togetherGroup(widget.groupId));
  late final Set<String> _optional = {...widget.draft.optionalIds};
  late int _duration = widget.draft.durationMin ?? 120;
  DateTime _from = DateUtils.dateOnly(DateTime.now());
  late DateTime _to = DateTime(_from.year, _from.month, _from.day + 13);
  String? _clientId, _error;

  @override
  void initState() {
    super.initState();
    _group.reload();
  }

  @override
  void dispose() {
    _title.dispose();
    _group.dispose();
    super.dispose();
  }

  void _edit(VoidCallback change) => setState(() {
        change();
        _clientId = null;
        _error = null;
      });

  Future<void> _pick({required bool end}) async {
    final now = DateUtils.dateOnly(DateTime.now());
    final d = await showDatePicker(context: context, initialDate: end ? _to : _from, firstDate: end ? _from : now, lastDate: end ? DateTime(_from.year, _from.month, _from.day + 30) : DateTime(now.year + 1, now.month, now.day), helpText: end ? 'Dernier jour' : 'Premier jour');
    if (d == null || !mounted) return;
    _edit(() {
      if (end) { _to = d; return; }
      final length = DateUtils.dateOnly(_to).difference(_from).inDays;
      _from = d;
      _to = DateTime(d.year, d.month, d.day + length);
    });
  }

  Future<void> _send() async {
    String? id;
    final ok = await run((r) async => id = await r.createConsult(widget.groupId, {
      'clientId': _clientId ??= newTogetherClientId(), 'title': _title.text.trim(), 'fromDay': isoDate(_from), 'toDay': isoDate(_to), 'durationMin': _duration, 'optionalIds': _optional.toList(),
    }), success: 'Question envoyée au groupe', onError: (e) => setState(() => _error = e.message));
    if (ok && mounted) context.pushReplacement('/together/groups/${widget.groupId}/consults/$id');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Quand sortir ?')),
      body: LiveView<TogetherGroup>(live: _group, loadingLabel: 'Chargement du groupe', builder: (context, g) {
        final others = g.members.where((m) => !m.mine && !m.reader && m.state == 'ACTIVE').toList();
        return ListView(padding: const EdgeInsets.all(Space.m), children: [
          const Text('Chaque personne indique ses heures libres. Le groupe voit seulement les créneaux communs.'),
          const SizedBox(height: Space.m),
          TextField(controller: _title, enabled: !busy, maxLength: 80, onChanged: (_) => _edit(() {}), textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Activité')),
          const SectionHeader('Entre quels jours ?'),
          OutlinedButton.icon(key: const Key('consult-from'), onPressed: busy ? null : () => _pick(end: false), icon: const Icon(Icons.today_rounded), label: Text('Du ${dayLabel(_from)}')),
          const SizedBox(height: Space.s),
          OutlinedButton.icon(key: const Key('consult-to'), onPressed: busy ? null : () => _pick(end: true), icon: const Icon(Icons.event_rounded), label: Text('Au ${dayLabel(_to)}')),
          const SectionHeader('Combien de temps ?'),
          Wrap(spacing: Space.s, runSpacing: Space.s, children: [
            for (final m in const [60, 120, 180, 240]) ChoiceChip(
              showCheckmark: false, selected: _duration == m, label: Text(minutesLabel(m)), labelStyle: TextStyle(color: _duration == m ? p.onPrimary : p.onSurface),
              onSelected: busy ? null : (_) => _edit(() => _duration = m),
            ),
          ]),
          if (others.isNotEmpty) ...[
            const SectionHeader('Qui est indispensable ?'),
            Text('Sans une personne indispensable, aucun créneau n’est retenu.', style: TextStyle(color: p.muted)),
            for (final m in others) GlassCard(padding: EdgeInsets.zero, child: SettingSwitch(
              title: m.profile.alias, subtitle: _optional.contains(m.id) ? 'Facultatif' : 'Indispensable', value: !_optional.contains(m.id),
              onChanged: busy ? null : (v) => _edit(() => v ? _optional.remove(m.id) : _optional.add(m.id)),
            )),
          ],
          if (_error != null) InlineError(_error!),
        ]);
      }),
      bottomNavigationBar: BottomAction(icon: Icons.send_rounded, label: busy ? 'Un instant…' : 'Demander au groupe', onPressed: busy || _title.text.trim().length < 3 ? null : _send),
    );
  }
}

// ── Comparer ──
class ConsultScreen extends ConsumerStatefulWidget {
  final String groupId, consultId;
  const ConsultScreen({super.key, required this.groupId, required this.consultId});
  @override
  ConsumerState<ConsultScreen> createState() => _ConsultState();
}

class _ConsultState extends ConsumerState<ConsultScreen> with BusyAction, SafetyActions {
  late final Live<Consult> _live = Live(() => ref.read(repositoryProvider).consult(widget.groupId, widget.consultId));
  /// Le créneau a changé pendant la confirmation : on propose de redemander.
  String? _changed;
  String get _g => widget.groupId;
  String get _id => widget.consultId;

  @override
  void initState() {
    super.initState();
    _live.reload();
  }

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  Future<bool> _act(Future<void> Function(Repository) action, String? success) async {
    final ok = await run(action, success: success, onError: (e) {
      showMessage(context, e.message);
      if (e.code == 'slot_changed') setState(() => _changed = e.message);
    });
    if (!mounted) return ok;
    if (ok) refreshTogether(ref);
    await _live.reload(quiet: true);
    return ok;
  }

  Future<void> _answer() async {
    await context.push('/together/groups/$_g/consults/$_id/libre');
    if (!mounted) return;
    refreshTogether(ref);
    await _live.reload(quiet: true);
  }

  Future<void> _confirm(CommonSlot s) async {
    final where = await showAppSheet<({String label, TogetherPlace? place, String point})>(context, title: 'Où sortir ?', form: true, builder: (_) => _PlaceForm(s));
    if (where == null || !mounted) return;
    setState(() => _changed = null);
    String? outing;
    if (await _act((r) async => outing = await r.confirmConsult(_g, _id, s, label: where.label, placeId: where.place?.id, meetingPoint: where.point), 'Sortie créée. Chacun doit encore confirmer.') && mounted) {
      context.pushReplacement('/together/groups/$_g/outings/$outing');
    }
  }

  void _again(Consult c) => context.push('/together/groups/$_g/consult', extra: ConsultDraft(title: c.title, durationMin: c.durationMin, optionalIds: {for (final g in c.guests ?? const <ConsultGuest>[]) if (!g.required) g.memberId}));

  Widget _state(Consult c) {
    final p = context.palette;
    final (icon, color, title) = switch (c.state) {
      'ALL_ANSWERED' => (Icons.check_circle_rounded, p.verified, c.waiting == 0 ? 'Tout le monde a répondu' : 'Un créneau convient'),
      'NO_COMMON' => (Icons.event_busy_rounded, p.danger, 'Aucun créneau commun'),
      _ => (Icons.hourglass_empty_rounded, p.declared, c.waiting > 0 ? '${plural(c.waiting, 'réponse')} ${c.waiting > 1 ? 'attendues' : 'attendue'}' : 'Réponse attendue pour certains jours'),
    };
    return GlassCard(tint: color.withValues(alpha: 0.10), child: Row(children: [
      Icon(icon, color: color),
      const SizedBox(width: Space.m),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, key: const Key('consult-state'), style: const TextStyle(fontWeight: FontWeight.w700)),
        if (c.state == 'NO_COMMON') Text(c.waiting > 0 ? 'Les réponses reçues suffisent pour le savoir.' : 'Élargissez la période, ou rendez une présence facultative.'),
        if (c.state == 'WAITING') const Text('Une absence de réponse n’est pas un accord.'),
      ])),
    ]));
  }

  Widget _proposal(Consult c, CommonSlot s, int i) {
    final p = context.palette;
    final (icon, color) = switch (s.kind) {
      'ALL' => (Icons.check_circle_rounded, p.verified),
      'REQUIRED' => (Icons.check_circle_outline_rounded, p.verified),
      'WAITING' => (Icons.hourglass_empty_rounded, p.declared),
      _ => (Icons.event_busy_rounded, p.danger),
    };
    return Padding(padding: const EdgeInsets.only(bottom: Space.s), child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        DateBlock(s.startAt),
        const SizedBox(width: Space.m),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(cap(commonSlotText(s)), style: Theme.of(context).textTheme.titleMedium),
          if (s.until.isAfter(s.endAt)) Text('Possible jusqu’à ${hm(s.until)}', style: TextStyle(color: p.muted)),
        ])),
      ]),
      const SizedBox(height: Space.s),
      MergeSemantics(child: Row(children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: Space.s),
        Expanded(child: Text('${s.tradeOff} · ${s.yes} sur ${s.total}', style: const TextStyle(fontWeight: FontWeight.w600))),
      ])),
      if (c.canManage && s.canConfirm) Padding(padding: const EdgeInsets.only(top: Space.s), child: i == 0
          ? FilledButton(key: const Key('confirm-0'), onPressed: busy ? null : () => _confirm(s), child: actionLabel('Choisir ce créneau', commonSlotText(s)))
          : OutlinedButton(key: Key('confirm-$i'), onPressed: busy ? null : () => _confirm(s), child: actionLabel('Choisir ce créneau', commonSlotText(s)))),
    ])));
  }

  List<Widget> _mine(Consult c) {
    final m = c.mine;
    return [
      const SectionHeader('Ma réponse'),
      if (m == null) ...[
        Text(c.required ? 'Votre présence est indispensable.' : 'Votre présence est facultative.'),
        const SizedBox(height: Space.s),
        FilledButton.icon(key: const Key('consult-answer'), onPressed: busy ? null : _answer, icon: const Icon(Icons.edit_calendar_rounded), label: const Text('Dire quand je suis libre')),
        TextButton(key: const Key('consult-decline'), onPressed: busy ? null : () => _act((r) => r.answerConsult(_g, _id, const {'declined': true}), 'Noté. Aucune raison n’est demandée.'), child: const Text('Je ne viens pas')),
      ] else ...[
        Text(m.declined ? 'Vous ne venez pas.' : '${plural(m.ranges.length, 'plage')} donnée${m.ranges.length > 1 ? 's' : ''}. Vous seul·e pouvez les relire.', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(key: const Key('consult-answer'), onPressed: busy ? null : _answer, icon: const Icon(Icons.edit_calendar_rounded), label: Text(m.declined ? 'Finalement, je suis libre' : 'Modifier ma réponse')),
        TextButton(key: const Key('consult-withdraw'), onPressed: busy ? null : () => _act((r) => r.withdrawConsultAnswer(_g, _id), 'Réponse effacée'), child: const Text('Effacer ma réponse')),
      ],
    ];
  }

  List<Widget> _manage(Consult c) => [
        if (c.open) ...[
          const SectionHeader('Les invités'),
          Text('Vous voyez qui a répondu, jamais les horaires donnés.', style: TextStyle(color: context.palette.muted)),
          for (final g in c.guests ?? const <ConsultGuest>[]) if (!g.me) Padding(padding: const EdgeInsets.only(top: Space.s), child: GlassCard(padding: EdgeInsets.zero, child: SettingSwitch(
            title: g.alias, value: g.required,
            subtitle: '${g.required ? 'Indispensable' : 'Facultatif'} · ${switch (g.state) { 'ANSWERED' => 'a répondu', 'DECLINED' => 'ne vient pas', _ => 'réponse attendue' }}',
            onChanged: busy ? null : (v) => _act((r) => r.setConsultGuests(_g, _id, [for (final x in c.guests!) if (x.memberId == g.memberId ? !v : !x.required) x.memberId]), v ? '${g.alias} : indispensable' : '${g.alias} : facultatif'),
          ))),
        ],
        const SizedBox(height: Space.l),
        if (!c.open || c.state == 'NO_COMMON') OutlinedButton.icon(key: const Key('consult-again'), onPressed: busy ? null : () => _again(c), icon: const Icon(Icons.refresh_rounded), label: const Text('Nouvelle consultation')),
        if (c.open) TextButton(onPressed: busy ? null : () async {
          if (await confirmTogether(context, 'Arrêter la consultation ?', 'Les horaires donnés seront effacés. Aucune sortie ne sera créée.') && mounted) await _act((r) => r.cancelConsult(_g, _id), 'Consultation arrêtée');
        }, child: const Text('Arrêter la consultation'))
        else TextButton(onPressed: busy ? null : () async {
          if (!await confirmTogether(context, 'Supprimer la consultation ?', 'La sortie créée reste en place.') || !mounted) return;
          if (await run((r) => r.deleteConsult(_g, _id), success: 'Consultation supprimée') && mounted) context.canPop() ? context.pop(true) : context.go('/together/groups/$_g');
        }, child: const Text('Supprimer')),
      ];

  @override
  Widget build(BuildContext context) {
    ref.listen(togetherActivityProvider.select((a) => activitySignature(a, groupId: _g)), (before, now) {
      if (before != null && before != now && !busy) _live.reload(quiet: true);
    });
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Quand sortir ?'), actions: [
        IconButton(tooltip: 'Actualiser les réponses', onPressed: busy ? null : _live.reload, icon: const Icon(Icons.refresh_rounded)),
        ListenableBuilder(listenable: _live, builder: (context, _) {
          final author = _live.data?.author;
          return author == null ? const SizedBox.shrink() : IconButton(tooltip: 'Signaler ou bloquer ${author.alias}', icon: const Icon(Icons.more_vert_rounded), onPressed: busy ? null : () async {
            if (await personSafety(author) && context.mounted) context.canPop() ? context.pop(true) : context.go('/together/groups');
          });
        }),
      ]),
      body: LiveView<Consult>(live: _live, loadingLabel: 'Chargement de la consultation', builder: (context, c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          HorizonPanel(builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(c.groupName, style: const TextStyle(fontWeight: FontWeight.w700)),
            Semantics(header: true, child: Text(c.title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: ink))),
            Text('${periodText(c.fromDay, c.toDay)}, pendant ${minutesLabel(c.durationMin)}'),
            Text(c.author == null ? 'Demandé par vous' : 'Demandé par ${c.author!.alias}'),
            if (!c.open) Text(switch (c.status) { 'CHOSEN' => 'Créneau choisi', 'OVER' => 'Période terminée', _ => 'Consultation arrêtée' }, style: const TextStyle(fontWeight: FontWeight.w800)),
          ])),
          const SizedBox(height: Space.m),
          if (_changed != null) ...[
            InlineError(_changed!),
            if (c.canManage && c.state != 'NO_COMMON') OutlinedButton.icon(key: const Key('consult-again-changed'), onPressed: busy ? null : () => _again(c), icon: const Icon(Icons.refresh_rounded), label: const Text('Redemander au groupe')),
            const SizedBox(height: Space.m),
          ],
          if (c.outingId != null) FilledButton.icon(onPressed: () => context.push('/together/groups/$_g/outings/${c.outingId}'), icon: const Icon(Icons.celebration_rounded), label: const Text('Ouvrir la sortie')),
          if (c.state != null) _state(c),
          if (c.proposals.isNotEmpty) ...[
            SectionHeader(c.state == 'NO_COMMON' ? 'Les moins éloignés' : c.proposals.length == 1 ? 'Créneau possible' : 'Créneaux à comparer'),
            for (final (i, s) in c.proposals.indexed) _proposal(c, s, i),
          ],
          if (c.canAnswer) ..._mine(c),
          if (c.canManage) ..._manage(c),
          const SizedBox(height: Space.m),
          Text('Dans un petit groupe, un créneau commun peut laisser deviner quand quelqu’un est libre.', style: TextStyle(color: context.palette.muted)),
        ])),
      ])),
    );
  }
}

class _PlaceForm extends StatefulWidget {
  final CommonSlot slot;
  const _PlaceForm(this.slot);
  @override
  State<_PlaceForm> createState() => _PlaceFormState();
}

class _PlaceFormState extends State<_PlaceForm> {
  final _label = TextEditingController(), _point = TextEditingController();
  TogetherPlace? _place;
  @override
  void dispose() {
    _label.dispose();
    _point.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(cap(commonSlotText(widget.slot)), style: const TextStyle(fontWeight: FontWeight.w700)),
        const Text('Les réponses sont relues juste avant de créer la sortie.'),
        const SizedBox(height: Space.m),
        TextField(key: const Key('consult-place'), controller: _label, maxLength: 120, onChanged: (_) => setState(() => _place = null), textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Lieu public')),
        if (_place != null) PlaceBrief(_place),
        OutlinedButton.icon(onPressed: () async {
          final p = await pickTogetherPlace(context);
          if (p != null && mounted) setState(() { _place = p; _label.text = p.name; });
        }, icon: const Icon(Icons.accessible_forward_rounded), label: const Text('Chercher une fiche de lieu')),
        const SizedBox(height: Space.m),
        TextField(controller: _point, maxLength: 120, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Rendez-vous', helperText: 'Facultatif. Un lieu public, jamais votre adresse.', helperMaxLines: 6)),
        const SizedBox(height: Space.s),
        PrimaryAction(key: const Key('consult-create'), label: 'Créer la sortie', onPressed: _label.text.trim().isEmpty ? null : () => Navigator.pop(context, (label: _label.text.trim(), place: _place, point: _point.text.trim()))),
      ]);
}
