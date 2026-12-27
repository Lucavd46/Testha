import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/outing_check.dart' show OutingSubject;
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'activity.dart';
import 'meet_form.dart';
import 'outing_form.dart' show PlaceBrief, pickTogetherDateTime;
import 'safety_actions.dart';
import 'widgets.dart';

/// Accès depuis la page du groupe.
class MeetTile extends StatelessWidget {
  final GroupMeet meet;
  final VoidCallback? onTap;
  const MeetTile(this.meet, {super.key, required this.onTap});
  @override
  Widget build(BuildContext context) => ActionTile(
        key: Key('meet-${meet.id}'), icon: Icons.event_available_rounded, title: meet.title, onTap: onTap,
        subtitle: meet.waitsForMe ? 'Dites quand vous pouvez' : meet.options.any((o) => o.state == 'COMMON' && !o.past) ? 'Un créneau convient à tout le monde' : 'En attente des réponses',
      );
}

/// Chacun dit quand il peut. L'écran montre des totaux, jamais une raison, et la vérification reste pour soi.
class MeetScreen extends ConsumerStatefulWidget {
  final String groupId, meetId;
  const MeetScreen({super.key, required this.groupId, required this.meetId});
  @override
  ConsumerState<MeetScreen> createState() => _MeetScreenState();
}

class _MeetScreenState extends ConsumerState<MeetScreen> with BusyAction, SafetyActions {
  late final Live<GroupMeet> _live = Live(() => ref.read(repositoryProvider).meet(widget.groupId, widget.meetId));
  /// Résultat privé, en mémoire seulement : il disparaît avec l'écran.
  MeetFeasibilities? _private;
  String get _g => widget.groupId;
  String get _id => widget.meetId;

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
    final ok = await run(action, success: success);
    if (!mounted) return ok;
    if (ok) refreshTogether(ref);
    // Même après un échec : le choix a pu se terminer entre-temps.
    await _live.reload(quiet: true);
    return ok;
  }

  Map<String, bool> _choices(GroupMeet m) => {for (final o in m.options) if (o.mine != null) o.id: o.mine!};
  Future<void> _answer(GroupMeet m, MeetOption o, bool ok) => _act((r) => r.answerMeet(_g, _id, choices: {..._choices(m), o.id: ok}, share: m.share), ok ? 'Noté : vous pouvez' : 'Noté : vous ne pouvez pas');

  Future<void> _choose(GroupMeet m, MeetOption o) async {
    if (o.state != 'COMMON' && !await confirmTogether(context, 'Choisir sans attendre ?', 'Il manque ${plural(o.waiting, 'réponse')}. Ces personnes ne seront pas comptées comme présentes.')) return;
    if (!mounted) return;
    final point = await showAppSheet<String>(context, title: 'Point de rendez-vous', form: true, builder: (_) => _PointForm(text: '', others: [for (final p in m.meetingPoints) p.text], action: 'Créer la sortie', optional: true));
    if (point == null || !mounted) return;
    String? outing;
    if (await _act((r) async => outing = await r.chooseMeet(_g, _id, o.id, withoutAnswers: o.state != 'COMMON', meetingPoint: point.isEmpty ? null : point), 'Sortie créée. Chacun doit encore confirmer.') && mounted) {
      context.pushReplacement('/together/groups/$_g/outings/$outing');
    }
  }

  Future<void> _otherSlot(GroupMeet m, MeetOption o) async {
    MeetAlternatives? found;
    if (!await run((r) async => found = await r.meetOtherSlots(_g, _id, o)) || !mounted) return;
    final slot = await showAppSheet<MeetSlot>(context, title: 'Un autre créneau', builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(found!.items.isNotEmpty ? 'Possibles pour vous. Les autres devront répondre.' : found!.checked ? 'Aucun créneau proche ne convient à votre planning ou à vos besoins.' : 'Ce lieu n’a pas de fiche : aucun créneau ne peut être vérifié pour vous.'),
      for (final a in found!.items) ListTile(
        contentPadding: EdgeInsets.zero, minTileHeight: kPrimaryTap, leading: Icon(Icons.event_available_rounded, color: ctx.palette.primary),
        title: Text('Proposer ${slotText(a.slot)}'), subtitle: Text(a.result.verdict == 'ok' ? 'Possible pour vous' : 'Des points restent à vérifier pour vous'), onTap: () => Navigator.pop(ctx, a.slot),
      ),
      const SizedBox(height: Space.s),
      OutlinedButton.icon(onPressed: () async {
        final d = await pickTogetherDateTime(ctx, initial: o.startAt);
        if (d != null && ctx.mounted) Navigator.pop(ctx, MeetSlot(startAt: d, endAt: o.endAt == null ? null : d.add(o.endAt!.difference(o.startAt)), label: o.label, place: o.place));
      }, icon: const Icon(Icons.edit_calendar_rounded), label: const Text('Choisir moi-même')),
    ]));
    if (slot != null && mounted) await _act((r) => r.suggestSlot(_g, _id, slot), 'Créneau proposé au groupe');
  }

  Widget _privateResult(MeetFeasibility f, MeetOption o) {
    final p = context.palette;
    final (icon, color, text) = switch (f.verdict) {
      'ok' => (Icons.check_circle_rounded, p.verified, 'Possible pour vous'),
      'refused' => (Icons.cancel_rounded, p.danger, 'Pas possible pour vous'),
      'to_confirm' => (Icons.help_rounded, p.declared, 'Des points restent à vérifier'),
      _ => (Icons.help_rounded, p.unknown, 'On ne peut pas savoir'),
    };
    return Padding(padding: const EdgeInsets.only(top: Space.s), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [Icon(icon, color: color), const SizedBox(width: Space.s), Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)))]),
      Text('Visible par vous seul·e', style: TextStyle(color: p.muted)),
      if (f.returnText != null) Text(f.returnText!),
      if (f.reasons.isNotEmpty) MoreContent(always: true, about: 'pourquoi, le ${slotText(o)}', children: [for (final r in f.reasons) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Text(r))]),
      if (f.questions.isNotEmpty && o.place != null) TextButton(onPressed: () => context.push(OutingSubject.route(placeId: o.place!.id)), child: actionLabel('Préciser mon trajet', slotText(o))),
    ]));
  }

  Widget _option(GroupMeet m, MeetOption o) {
    final p = context.palette;
    final open = m.open && !o.past;
    final (icon, color, state) = switch (o.state) {
      'COMMON' => (Icons.check_circle_rounded, p.verified, 'Tout le monde peut'),
      'CONFLICT' => (Icons.event_busy_rounded, p.danger, 'Au moins une personne ne peut pas'),
      _ => (Icons.hourglass_empty_rounded, p.muted, 'Il manque ${plural(o.waiting, 'réponse')}'),
    };
    Widget choice(bool ok, String label) => ChoiceChip(
          key: Key('${ok ? 'can' : 'cannot'}-${o.id}'), showCheckmark: false, selected: o.mine == ok,
          avatar: Icon(ok ? Icons.check_rounded : Icons.close_rounded, size: 18, color: o.mine == ok ? p.onPrimary : p.primary),
          label: Text(label, semanticsLabel: '$label, ${slotText(o)}'), labelStyle: TextStyle(color: o.mine == ok ? p.onPrimary : p.onSurface),
          onSelected: busy ? null : (_) => _answer(m, o, ok),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DateBlock(o.startAt),
          const SizedBox(width: Space.m),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(slotText(o), style: Theme.of(context).textTheme.titleMedium),
            Text(o.label),
            PlaceBrief(o.place),
            if (o.suggested) Text('Proposé en cours de route', style: TextStyle(color: p.muted)),
            if (m.chosenOptionId == o.id) Text('Créneau choisi', style: TextStyle(color: p.verified, fontWeight: FontWeight.w700)),
            if (o.past) Text('Passé', style: TextStyle(color: p.danger)),
          ])),
        ]),
        const SizedBox(height: Space.s),
        MergeSemantics(child: Row(children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: Space.s),
          Expanded(child: Text('$state · ${o.yes} oui', style: const TextStyle(fontWeight: FontWeight.w600))),
        ])),
        if (o.names.isNotEmpty) Text('Disponibles : ${o.names.join(', ')}', style: TextStyle(color: p.muted)),
        if (open && m.canAnswer && m.myAnswer != 'DECLINED') ...[
          const SizedBox(height: Space.s),
          Wrap(spacing: Space.s, runSpacing: Space.s, children: [choice(true, 'Je peux'), choice(false, 'Je ne peux pas')]),
        ],
        if (_private?.byOption[o.id] case final f?) _privateResult(f, o),
        if (open && m.canAnswer && m.myAnswer != 'DECLINED' && (o.state == 'CONFLICT' || o.mine == false || _private?.byOption[o.id]?.verdict == 'refused'))
          TextButton.icon(key: Key('other-${o.id}'), onPressed: busy ? null : () => _otherSlot(m, o), icon: const Icon(Icons.more_time_rounded), label: actionLabel('Chercher un autre créneau', slotText(o))),
        if (open && m.canManage && o.state != 'CONFLICT') Padding(padding: const EdgeInsets.only(top: Space.s), child: o.state == 'COMMON'
            ? FilledButton(key: Key('choose-${o.id}'), onPressed: busy ? null : () => _choose(m, o), child: actionLabel('Choisir ce créneau', slotText(o)))
            : OutlinedButton(key: Key('choose-${o.id}'), onPressed: busy ? null : () => _choose(m, o), child: actionLabel('Choisir sans attendre', slotText(o)))),
      ])),
    );
  }

  List<Widget> _mine(GroupMeet m) {
    final p = context.palette;
    if (m.myAnswer == 'DECLINED') {
      return [
        const SizedBox(height: Space.s),
        GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Vous ne venez pas. Le groupe peut choisir sans vous attendre.', style: TextStyle(fontWeight: FontWeight.w700)),
          TextButton(onPressed: busy ? null : () => _act((r) => r.answerMeet(_g, _id), 'Vous pouvez de nouveau répondre'), child: const Text('Finalement, je peux peut-être')),
        ])),
      ];
    }
    final point = m.meetingPoints.where((x) => x.mine).firstOrNull?.text;
    return [
      const SizedBox(height: Space.s),
      GlassCard(padding: EdgeInsets.zero, child: SettingSwitch(
        title: 'Montrer mon pseudo quand je peux', subtitle: 'Seulement sur vos oui. Un non reste anonyme.', value: m.share,
        onChanged: busy ? null : (v) => _act((r) => r.answerMeet(_g, _id, choices: _choices(m), share: v), v ? 'Votre pseudo apparaît sur vos oui' : 'Votre pseudo est retiré'),
      )),
      const SizedBox(height: Space.s),
      OutlinedButton.icon(key: const Key('meet-point'), onPressed: busy ? null : () async {
        final text = await showAppSheet<String>(context, title: 'Point de rendez-vous', form: true, builder: (_) => _PointForm(text: point ?? '', others: const [], action: 'Enregistrer', optional: point != null));
        if (text != null && mounted) await _act((r) => r.setMeetPoint(_g, _id, text.isEmpty ? null : text), 'Point de rendez-vous enregistré');
      }, icon: const Icon(Icons.place_rounded), label: Text(point == null ? 'Indiquer un rendez-vous qui me va' : 'Changer mon point de rendez-vous')),
      const SizedBox(height: Space.s),
      TextButton(key: const Key('without-me'), onPressed: busy ? null : () => _act((r) => r.answerMeet(_g, _id, declined: true), 'Noté. Aucune raison n’est demandée.'), child: const Text('Je ne viens pas, choisissez sans moi')),
      Text('Dans un petit groupe, on peut parfois deviner qui a dit non. La raison, elle, n’est jamais demandée ni montrée.', style: TextStyle(color: p.muted)),
    ];
  }

  List<Widget> _manage(GroupMeet m) => [
        const SizedBox(height: Space.l),
        if (m.open) OutlinedButton(onPressed: busy ? null : () async {
          if (await confirmTogether(context, 'Arrêter la recherche ?', 'Le groupe ne pourra plus répondre. Aucune sortie ne sera créée.') && mounted) await _act((r) => r.cancelMeet(_g, _id), 'Recherche arrêtée');
        }, child: const Text('Arrêter la recherche'))
        else OutlinedButton(onPressed: busy ? null : () async {
          if (!await confirmTogether(context, 'Supprimer ce choix ?', 'Les créneaux et les réponses disparaîtront pour tous. La sortie créée reste en place.') || !mounted) return;
          if (await run((r) => r.deleteMeet(_g, _id), success: 'Choix supprimé') && mounted) context.canPop() ? context.pop(true) : context.go('/together/groups/$_g');
        }, child: const Text('Supprimer ce choix')),
      ];

  @override
  Widget build(BuildContext context) {
    ref.listen(togetherActivityProvider.select((a) => activitySignature(a, groupId: _g)), (before, now) {
      if (before != null && before != now && !busy) _live.reload(quiet: true);
    });
    return Scaffold(
      appBar: AppBar(title: const Text('Créneaux'), actions: [
        IconButton(tooltip: 'Actualiser les réponses', onPressed: busy ? null : _live.reload, icon: const Icon(Icons.refresh_rounded)),
        ListenableBuilder(listenable: _live, builder: (context, _) {
          final author = _live.data?.author;
          return author == null ? const SizedBox.shrink() : IconButton(tooltip: 'Signaler ou bloquer ${author.alias}', icon: const Icon(Icons.more_vert_rounded), onPressed: busy ? null : () async {
            if (await personSafety(author) && context.mounted) context.canPop() ? context.pop(true) : context.go('/together/groups');
          });
        }),
      ]),
      body: LiveView<GroupMeet>(live: _live, loadingLabel: 'Chargement des créneaux', builder: (context, m) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          HorizonPanel(builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(m.groupName, style: const TextStyle(fontWeight: FontWeight.w700)),
            Semantics(header: true, child: Text(m.title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: ink))),
            Text(m.author == null ? 'Proposé par vous' : 'Proposé par ${m.author!.alias}'),
            Text('${plural(m.people, 'personne')} à écouter${m.declined > 0 ? ', ${m.declined} ne ${m.declined > 1 ? 'viennent' : 'vient'} pas' : ''}'),
            if (m.status == 'CANCELLED') const Text('Recherche arrêtée', style: TextStyle(fontWeight: FontWeight.w800)),
          ])),
          const SizedBox(height: Space.m),
          if (m.outingId != null) ...[
            FilledButton.icon(key: const Key('open-chosen'), onPressed: () => context.push('/together/groups/$_g/outings/${m.outingId}'), icon: const Icon(Icons.celebration_rounded), label: const Text('Ouvrir la sortie')),
            const SizedBox(height: Space.m),
          ],
          if (m.open && !m.canAnswer) const Padding(padding: EdgeInsets.only(bottom: Space.s), child: Text('Vous suivez ce groupe en lecture : vous n’avez pas à répondre.')),
          if (m.open && m.canAnswer && m.myAnswer != 'DECLINED') ...[
            FilledButton.tonalIcon(key: const Key('feasibility'), onPressed: busy ? null : () async {
              MeetFeasibilities? f;
              if (await run((r) async => f = await r.meetFeasibility(_g, _id)) && mounted) setState(() => _private = f);
            }, icon: const Icon(Icons.lock_rounded), label: const Text('Vérifier pour moi seul·e')),
            const SizedBox(height: Space.xs),
            Text(_private?.note ?? 'Compare chaque créneau à votre planning et à vos besoins. Le groupe ne le voit pas.', style: TextStyle(color: context.palette.muted)),
            const SizedBox(height: Space.m),
          ],
          for (final o in m.options) _option(m, o),
          if (m.meetingPoints.isNotEmpty) ...[
            const SectionHeader('Rendez-vous possibles'),
            for (final x in m.meetingPoints) Text('${x.text} (${x.mine ? 'vous' : x.alias})'),
          ],
          if (m.open && m.canAnswer) ..._mine(m),
          if (m.canManage) ..._manage(m),
        ])),
      ])),
    );
  }
}

/// Rend le texte choisi, vide pour « aucun ». Nul : fermé sans rien changer.
class _PointForm extends StatefulWidget {
  final String text, action;
  final List<String> others;
  final bool optional;
  const _PointForm({required this.text, required this.others, required this.action, required this.optional});
  @override
  State<_PointForm> createState() => _PointFormState();
}

class _PointFormState extends State<_PointForm> {
  late final _text = TextEditingController(text: widget.text);
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Tout le groupe le verra. Indiquez un lieu public, jamais votre adresse.'),
        const SizedBox(height: Space.s),
        for (final o in widget.others) SuggestionChip(label: o, icon: Icons.place_rounded, onTap: () => setState(() => _text.text = o)),
        TextField(key: const Key('point-text'), controller: _text, maxLength: 120, onChanged: (_) => setState(() {}), textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Rendez-vous public')),
        const SizedBox(height: Space.s),
        PrimaryAction(key: const Key('save-point'), label: widget.action, onPressed: _text.text.trim().isEmpty && !widget.optional ? null : () => Navigator.pop(context, _text.text.trim())),
      ]);
}
