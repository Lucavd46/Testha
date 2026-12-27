import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'chat_pane.dart' show newTogetherClientId;
import 'group_screens.dart' show RsvpPanel;
import 'outing_change.dart';
import 'outing_form.dart';
import 'safety_actions.dart';
import 'widgets.dart';

/// Tout pour préparer une sortie de groupe : réponse, accessibilité du lieu, tâches et trajets volontaires.
class TogetherGroupOutingScreen extends ConsumerStatefulWidget {
  final String groupId;
  final String outingId;
  const TogetherGroupOutingScreen({super.key, required this.groupId, required this.outingId});
  @override
  ConsumerState<TogetherGroupOutingScreen> createState() => _TogetherGroupOutingState();
}

class _TogetherGroupOutingState extends ConsumerState<TogetherGroupOutingScreen> with BusyAction, SafetyActions {
  static const _taskIdeas = ['Vérifier l’accès avec le lieu', 'Réserver les places', 'Choisir un point de rendez-vous', 'Prévoir le retour'];
  final _task = TextEditingController();
  String? _taskKey;
  late final Live<TogetherOutingDetail> _live = Live(() => ref.read(repositoryProvider).togetherGroupOuting(widget.groupId, widget.outingId));

  String get _g => widget.groupId;
  String get _o => widget.outingId;

  @override
  void initState() {
    super.initState();
    _live.reload();
  }

  @override
  void dispose() {
    _task.dispose();
    _live.dispose();
    super.dispose();
  }

  Future<bool> _act(Future<void> Function(Repository) action, String? success) async {
    final ok = await run(action, success: success);
    if (mounted) await _live.reload(quiet: true);
    return ok;
  }

  /// Signaler ou bloquer depuis la sortie ou un trajet. Après un blocage, l'accès au groupe a pu changer.
  Future<void> _person(TogetherProfile person) async {
    if (!await personSafety(person) || !mounted) return;
    context.canPop() ? context.pop(true) : context.go('/together/groups');
  }

  Widget _personButton(String? profileId, String alias, String where) => profileId == null ? const SizedBox.shrink() : IconButton(
    tooltip: 'Options pour $alias, $where', icon: const Icon(Icons.more_vert_rounded),
    onPressed: busy ? null : () => _person(TogetherProfile(id: profileId, alias: alias, interests: const [])),
  );

  Future<void> _addTask(String label) async {
    if (label.trim().length < 2) return;
    final key = _taskKey ??= newTogetherClientId();
    if (await _act((r) => r.addTogetherTask(_g, _o, key, label.trim()), 'Tâche ajoutée') && mounted) {
      setState(() {
        _taskKey = null;
        _task.clear();
      });
    }
  }

  // ── Lieu ──
  List<Widget> _place(TogetherOutingDetail d) {
    final o = d.outing;
    final p = context.palette;
    final place = o.place, access = d.access;
    Future<void> link() async {
      final selected = await pickTogetherPlace(context);
      if (selected != null && mounted) await _act((r) => r.linkTogetherPlace(_g, _o, selected.id), 'Lieu mis à jour');
    }
    return [
      const SectionHeader('Accessibilité du lieu'),
      GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(place == null ? o.location : '${place.name}, ${place.city}', style: Theme.of(context).textTheme.titleMedium),
        if (access != null && access.address.isNotEmpty) Text(access.address),
        const SizedBox(height: Space.s),
        PlaceBrief(place),
        const SizedBox(height: Space.s),
        if (place == null)
          const Text('Aucune fiche n’est liée à ce lieu : son accessibilité est inconnue. Contactez l’établissement avant de partir.')
        else ...[
          if (access?.provenance != null) Text('Source : ${access!.provenance!.label}', style: TextStyle(color: p.muted)),
          if ((access?.openReports ?? 0) > 0) Text('${plural(access!.openReports, 'signalement')} en cours sur ce lieu', style: TextStyle(color: p.declared, fontWeight: FontWeight.w700)),
          if (access != null && access.needs.isNotEmpty) ...[
            const SizedBox(height: Space.s),
            const Text('Pour vous, visible par vous seul·e', style: TextStyle(fontWeight: FontWeight.w700)),
            for (final n in access.needs) Padding(padding: const EdgeInsets.only(top: Space.s), child: Row(children: [
              Icon(switch (n.result) { 'met' => Icons.check_circle_rounded, 'unmet' => Icons.cancel_rounded, _ => Icons.help_rounded },
                color: switch (n.result) { 'met' => p.verified, 'unmet' => p.danger, _ => p.unknown }),
              const SizedBox(width: Space.s),
              Expanded(child: Text('${n.label} : ${switch (n.result) { 'met' => 'satisfait', 'unmet' => 'non satisfait', _ => 'inconnu, à confirmer' }}')),
            ])),
          ],
          const SizedBox(height: Space.s),
          OutlinedButton.icon(onPressed: () => context.push('/places/${place.id}'), icon: const Icon(Icons.info_outline_rounded), label: const Text('Voir la fiche du lieu')),
        ],
        if (o.canManage && o.open) Padding(padding: const EdgeInsets.only(top: Space.s), child: OutlinedButton.icon(
          onPressed: busy ? null : link, icon: const Icon(Icons.link_rounded), label: Text(place == null ? 'Relier une fiche de lieu' : 'Changer de lieu'))),
      ])),
    ];
  }

  // ── Tâches ──
  Widget _taskCard(TogetherTask t, bool open) {
    final p = context.palette;
    final free = t.assignee == null;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(t.done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: t.done ? p.verified : p.muted),
          const SizedBox(width: Space.s),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(t.done ? 'Fait${free ? '' : t.mine ? ' par vous' : ' par ${t.assignee}'}' : free ? (t.toReassign ? 'À réattribuer : la personne s’est retirée' : 'Personne pour l’instant') : t.mine ? 'Vous vous en occupez' : '${t.assignee} s’en occupe', style: TextStyle(color: p.muted)),
          ])),
          if (t.canDelete) IconButton(tooltip: 'Supprimer la tâche ${t.label}', icon: const Icon(Icons.delete_outline_rounded), onPressed: busy ? null : () async {
            if (await confirmTogether(context, 'Supprimer cette tâche ?', 'Elle disparaîtra pour tout le groupe.') && mounted) await _act((r) => r.deleteTogetherTask(_g, _o, t.id), 'Tâche supprimée');
          }),
        ]),
        if (open && free && !t.done) ...[
          const SizedBox(height: Space.s),
          FilledButton(onPressed: busy ? null : () => _act((r) => r.updateTogetherTask(_g, _o, t.id, 'claim'), 'Merci, vous vous en occupez'), child: actionLabel('Je m’en occupe', t.label)),
        ],
        if (open && t.mine) ...[
          const SizedBox(height: Space.s),
          if (!t.done) FilledButton(onPressed: busy ? null : () => _act((r) => r.updateTogetherTask(_g, _o, t.id, 'done'), 'Tâche terminée'), child: actionLabel('C’est fait', t.label)),
          if (t.done) OutlinedButton(onPressed: busy ? null : () => _act((r) => r.updateTogetherTask(_g, _o, t.id, 'undone'), 'Tâche rouverte'), child: actionLabel('Finalement, pas encore fait', t.label)),
          if (!t.done) TextButton(onPressed: busy ? null : () => _act((r) => r.updateTogetherTask(_g, _o, t.id, 'release'), 'Tâche libérée'), child: actionLabel('Laisser quelqu’un d’autre s’en occuper', t.label)),
        ],
      ])),
    );
  }

  List<Widget> _tasks(TogetherOutingDetail d) {
    final open = d.outing.open;
    final done = d.tasks.where((t) => t.done).length;
    return [
      SectionHeader(d.tasks.isEmpty ? 'À préparer' : 'À préparer · $done sur ${d.tasks.length}'),
      Text('Chacun choisit ce qu’il prend en charge. Personne ne peut être désigné par un autre membre.', style: TextStyle(color: context.palette.muted)),
      const SizedBox(height: Space.s),
      for (final t in d.tasks) _taskCard(t, open),
      if (open) GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: _task, enabled: !busy, maxLength: 100, onChanged: (_) => setState(() => _taskKey = null), textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nouvelle tâche')),
        OutlinedButton.icon(onPressed: busy || _task.text.trim().length < 2 ? null : () => _addTask(_task.text), icon: const Icon(Icons.add_rounded), label: const Text('Ajouter la tâche')),
        if (d.tasks.isEmpty) Padding(padding: const EdgeInsets.only(top: Space.m), child: Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          for (final idea in _taskIdeas) SuggestionChip(label: idea, icon: Icons.add_rounded, onTap: () { if (!busy) { _taskKey = null; _addTask(idea); } }),
        ])),
      ])),
    ];
  }

  // ── Trajets ──
  Widget _rideCard(TogetherRide r, bool open) {
    final p = context.palette;
    final who = r.mine ? 'Vous' : r.alias;
    final title = switch (r.kind) {
      'OFFER' => '$who ${r.mine ? 'proposez' : 'propose'} ${r.seats} place${r.seats > 1 ? 's' : ''}',
      'NEED' => '$who ${r.mine ? 'cherchez' : 'cherche'} un trajet',
      _ => '$who ${r.mine ? 'proposez' : 'propose'} de voyager ensemble',
    };
    final ask = switch (r.kind) { 'OFFER' => 'Demander une place', 'NEED' => 'Proposer mon aide', _ => 'Faire le trajet ensemble' };
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(switch (r.kind) { 'OFFER' => Icons.directions_car_rounded, 'NEED' => Icons.hail_rounded, _ => Icons.directions_bus_rounded }, color: p.primary),
          const SizedBox(width: Space.m),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            Text('Rendez-vous : ${r.location}'),
            if (r.kind == 'OFFER') Text('${r.seatsLeft} place${r.seatsLeft > 1 ? 's' : ''} encore libre${r.seatsLeft > 1 ? 's' : ''}', style: TextStyle(color: p.muted)),
            if (r.note != null) Text(r.note!),
          ])),
          if (!r.mine) _personButton(r.profileId, r.alias, 'trajet'),
        ]),
        if (!r.mine) switch (r.myRequest) {
          'PENDING' => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: Space.s),
            const Text('Votre demande attend une réponse.', style: TextStyle(fontWeight: FontWeight.w700)),
            if (open) TextButton(onPressed: busy ? null : () => _act((x) => x.cancelTogetherRideRequest(_g, _o, r.id), 'Demande retirée'), child: actionLabel('Retirer ma demande', r.alias)),
          ]),
          'ACCEPTED' => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: Space.s),
            Text('Accord donné par ${r.alias}.', style: TextStyle(color: p.verified, fontWeight: FontWeight.w700)),
            if (open) TextButton(onPressed: busy ? null : () => _act((x) => x.cancelTogetherRideRequest(_g, _o, r.id), 'Vous n’êtes plus sur ce trajet'), child: actionLabel('Me retirer du trajet', r.alias)),
          ]),
          'DECLINED' => const Padding(padding: EdgeInsets.only(top: Space.s), child: Text('Votre demande n’a pas été retenue.')),
          _ => !open || r.seatsLeft == 0 ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: Space.s),
              child: FilledButton(onPressed: busy ? null : () => _act((x) => x.requestTogetherRide(_g, _o, r.id), 'Demande envoyée'), child: actionLabel(ask, r.alias))),
        },
        for (final q in r.requests) Padding(padding: const EdgeInsets.only(top: Space.m), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${q.alias} : ${switch (q.state) { 'ACCEPTED' => 'accepté', 'DECLINED' => 'refusé', _ => 'en attente de votre réponse' }}', style: const TextStyle(fontWeight: FontWeight.w700))),
            _personButton(q.profileId, q.alias, 'demande de trajet'),
          ]),
          if (open && q.state == 'PENDING') ...[
            const SizedBox(height: Space.xs),
            FilledButton(onPressed: busy ? null : () => _act((x) => x.answerTogetherRide(_g, _o, r.id, q.id, true), 'Demande acceptée'), child: Text('Accepter ${q.alias}')),
            const SizedBox(height: Space.xs),
          ],
          if (open && q.state != 'DECLINED') OutlinedButton(onPressed: busy ? null : () => _act((x) => x.answerTogetherRide(_g, _o, r.id, q.id, false), 'Réponse enregistrée'), child: Text('Refuser ${q.alias}')),
        ])),
        if (r.mine) Padding(padding: const EdgeInsets.only(top: Space.s), child: TextButton(onPressed: busy ? null : () async {
          if (await confirmTogether(context, 'Retirer votre trajet ?', 'Les demandes et accords liés à ce trajet seront supprimés. Prévenez les personnes concernées dans la discussion.') && mounted) await _act((x) => x.deleteTogetherRide(_g, _o), 'Trajet retiré');
        }, child: const Text('Retirer mon trajet'))),
      ])),
    );
  }

  List<Widget> _rides(TogetherOutingDetail d) => [
    const SectionHeader('Trajets'),
    Text('Entraide volontaire entre membres, sans paiement. Chaque trajet demande l’accord des deux personnes. UNLIMITED ne vérifie ni le véhicule, ni l’assurance, ni son accessibilité.', style: TextStyle(color: context.palette.muted)),
    const SizedBox(height: Space.s),
    for (final r in d.rides) _rideCard(r, d.outing.open),
    if (d.outing.open && !d.rides.any((r) => r.mine)) RideForm(busy: busy, onSave: (kind, seats, location, note) =>
      _act((r) => r.saveTogetherRide(_g, _o, kind: kind, seats: seats, location: location, note: note), 'Trajet publié pour le groupe')),
  ];

  List<Widget> _manage(TogetherGroupOuting o) => [
    const SizedBox(height: Space.l),
    if (o.open) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: OutlinedButton.icon(
      key: const Key('change-outing'), icon: const Icon(Icons.edit_calendar_rounded), label: const Text('Changer la date ou le rendez-vous'),
      onPressed: busy ? null : () async {
        final change = await askOutingChange(context, o);
        if (change == null || !mounted) return;
        var asked = 0;
        if (await _act((r) async => asked = await r.changeGroupOuting(_g, _o, change), null) && mounted) {
          showMessage(context, asked == 0 ? 'Sortie modifiée' : 'Sortie modifiée. ${plural(asked, 'personne')} à qui la question est reposée.');
        }
      },
    )),
    if (o.open) OutlinedButton(onPressed: busy ? null : () async {
      if (await confirmTogether(context, 'Annuler cette sortie ?', 'Le groupe verra que la sortie est annulée. Aucune réservation ne sera modifiée.') && mounted) {
        await _act((r) => r.cancelTogetherGroupOuting(_g, _o), 'Sortie annulée');
      }
    }, child: const Text('Annuler la sortie'))
    else OutlinedButton(onPressed: busy ? null : () async {
      if (await confirmTogether(context, 'Supprimer cette sortie ?', 'Elle disparaîtra pour tous les membres du groupe.') && mounted) {
        if (await run((r) => r.deleteTogetherGroupOuting(_g, _o), success: 'Sortie supprimée') && mounted) {
          context.canPop() ? context.pop(true) : context.go('/together/groups/$_g');
        }
      }
    }, child: const Text('Supprimer la sortie')),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Organiser la sortie'), actions: [
      IconButton(tooltip: 'Actualiser la sortie', onPressed: busy ? null : _live.reload, icon: const Icon(Icons.refresh_rounded)),
      ListenableBuilder(listenable: _live, builder: (context, _) {
        final author = _live.data?.outing.author;
        return author == null ? const SizedBox.shrink() : _personButton(author.id, author.alias, 'sortie');
      }),
    ]),
    body: LiveView<TogetherOutingDetail>(live: _live, loadingLabel: 'Chargement de la sortie', builder: (context, d) {
      final o = d.outing;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          HorizonPanel(builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(d.groupName, style: const TextStyle(fontWeight: FontWeight.w700)),
            Semantics(header: true, child: Text(o.title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: ink))),
            Text(togetherDate(o.startAt)),
            Text(o.location),
            if (o.author != null) Text('Proposée par ${o.author!.alias}'),
            if (!o.open) Text(o.status == 'CANCELLED' ? 'Sortie annulée' : 'Sortie passée', style: const TextStyle(fontWeight: FontWeight.w800)),
          ])),
          const SizedBox(height: Space.m),
          GlassCard(child: RsvpPanel(outing: o, busy: busy, onDecision: (decision, message) => _act((r) => r.rsvpTogetherGroup(_g, _o, decision), message))),
          ..._place(d),
          ..._tasks(d),
          ..._rides(d),
          const SectionHeader('Frais'),
          GlassCard(
            key: const Key('open-costs'), onTap: busy ? null : () => context.push('/together/groups/$_g/outings/$_o/costs'),
            child: const Row(children: [
              Icon(Icons.receipt_long_rounded),
              SizedBox(width: Space.m),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Partager les frais', style: TextStyle(fontWeight: FontWeight.w700)),
                Text('Qui a payé, la part de chacun, et mon budget que personne d’autre ne voit.'),
              ])),
              Icon(Icons.chevron_right_rounded),
            ]),
          ),
          if (o.canManage) ..._manage(o),
        ])),
      ]);
    }),
  );
}

/// Proposer, chercher ou partager un trajet. Rien n'est prérempli depuis le profil.
class RideForm extends StatefulWidget {
  final bool busy;
  final void Function(String kind, int seats, String location, String? note) onSave;
  const RideForm({super.key, required this.busy, required this.onSave});
  @override
  State<RideForm> createState() => _RideFormState();
}

class _RideFormState extends State<RideForm> {
  String? _kind;
  int _seats = 1;
  final _location = TextEditingController();
  final _note = TextEditingController();

  @override
  void dispose() {
    _location.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    return GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (kind == null) ...[
        for (final (value, label, icon) in const [
          ('OFFER', 'Je propose des places', Icons.directions_car_rounded),
          ('NEED', 'Je cherche un trajet', Icons.hail_rounded),
          ('TOGETHER', 'Voyager ensemble', Icons.directions_bus_rounded),
        ]) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: OutlinedButton.icon(onPressed: widget.busy ? null : () => setState(() => _kind = value), icon: Icon(icon), label: Text(label))),
      ] else ...[
        Text(switch (kind) { 'OFFER' => 'Je propose des places', 'NEED' => 'Je cherche un trajet', _ => 'Voyager ensemble' }, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: Space.s),
        const Text('Indiquez un lieu public de rendez-vous, jamais votre adresse. Tout le groupe le verra.'),
        const SizedBox(height: Space.s),
        TextField(controller: _location, enabled: !widget.busy, maxLength: 120, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Lieu public de rendez-vous')),
        if (kind == 'OFFER') Row(children: [
          Expanded(child: Text('$_seats place${_seats > 1 ? 's' : ''} proposée${_seats > 1 ? 's' : ''}')),
          IconButton(tooltip: 'Une place de moins', onPressed: _seats > 1 ? () => setState(() => _seats--) : null, icon: const Icon(Icons.remove_circle_outline_rounded)),
          IconButton(tooltip: 'Une place de plus', onPressed: _seats < 8 ? () => setState(() => _seats++) : null, icon: const Icon(Icons.add_circle_outline_rounded)),
        ]),
        const SizedBox(height: Space.s),
        TextField(controller: _note, enabled: !widget.busy, maxLength: 300, maxLines: 3, minLines: 1,
          decoration: const InputDecoration(labelText: 'Précisions (facultatif)', helperText: 'Visibles seulement par les personnes que vous acceptez', helperMaxLines: 4)),
        const SizedBox(height: Space.s),
        FilledButton(onPressed: widget.busy || _location.text.trim().length < 2 ? null : () => widget.onSave(kind, kind == 'OFFER' ? _seats : 1, _location.text.trim(), _note.text.trim().isEmpty ? null : _note.text.trim()),
          child: const Text('Publier pour le groupe')),
        TextButton(onPressed: widget.busy ? null : () => setState(() => _kind = null), child: const Text('Annuler')),
      ],
    ]));
  }
}
