import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'chat_pane.dart' show newTogetherClientId;
import 'consult_screens.dart' show ConsultTile;
import 'meet_screen.dart' show MeetTile;
import 'outing_form.dart';
import 'poll_screens.dart';
import 'activity.dart';
import 'safety_actions.dart';
import 'sharing_screen.dart' show shareLabels;
import 'widgets.dart';

class TogetherGroupsScreen extends ConsumerStatefulWidget {
  const TogetherGroupsScreen({super.key});
  @override
  ConsumerState<TogetherGroupsScreen> createState() => _TogetherGroupsState();
}

class _TogetherGroupsState extends ConsumerState<TogetherGroupsScreen> {
  late final Live<List<TogetherGroup>> _groups = Live(() => ref.read(repositoryProvider).togetherGroups());

  @override
  void initState() {
    super.initState();
    _groups.reload();
  }

  @override
  void dispose() {
    _groups.dispose();
    super.dispose();
  }

  Future<void> _open(String path) async {
    await context.push(path);
    if (mounted) await _groups.reload(quiet: true);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(togetherActivityProvider.select(activitySignature), (before, now) {
      if (before != null && before != now) _groups.reload(quiet: true);
    });
    return _page();
  }

  Widget _page() => Scaffold(
    appBar: AppBar(title: const Text('Mes groupes'), actions: [
      IconButton(tooltip: 'Actualiser les groupes', onPressed: _groups.reload, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: LiveView<List<TogetherGroup>>(live: _groups, loadingLabel: 'Chargement des groupes', builder: (context, groups) {
      final invited = groups.where((g) => g.state == 'INVITED').toList();
      final active = groups.where((g) => g.state == 'ACTIVE').toList();
      return ListView(padding: const EdgeInsets.all(Space.m), children: [
        if (invited.isNotEmpty) ...[
          const SectionHeader('Invitations reçues'),
          for (final g in invited) _card(g),
        ],
        const SectionHeader('Mes groupes privés'),
        if (active.isEmpty) const EmptyState(icon: Icons.groups_outlined, title: 'Aucun groupe pour le moment', body: 'Créez un groupe, invitez vos amis et choisissez ensemble votre prochaine sortie.'),
        for (final g in active) _card(g),
        const SizedBox(height: Space.s),
        Text('Les groupes sont privés et uniquement sur invitation. Vos besoins, données médicales et planning restent privés.', style: TextStyle(color: context.palette.muted)),
      ]);
    }),
    bottomNavigationBar: BottomAction(icon: Icons.group_add_rounded, label: 'Créer un groupe', onPressed: () => _open('/together/groups/new')),
  );

  Widget _card(TogetherGroup g) {
    final p = context.palette;
    final next = g.nextOuting;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          AliasAvatar(g.name),
          const SizedBox(width: Space.m),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(g.name, style: Theme.of(context).textTheme.titleLarge),
            Text(g.isOwner ? 'Vous organisez ce groupe' : 'Organisé par ${g.owner.alias}', style: TextStyle(color: p.muted)),
          ])),
          UnreadBadge(g.unread),
        ]),
        const SizedBox(height: Space.s),
        if (next != null) Text('Prochaine sortie : ${next.title}, ${togetherDate(next.startAt)}'),
        if (g.openPolls > 0) Text('${g.openPolls} sondage${g.openPolls > 1 ? 's' : ''} en cours'),
        if (g.muted) Text('Notifications coupées pour ce groupe', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        FilledButton(key: ValueKey('open-group-${g.id}'), onPressed: () => _open('/together/groups/${g.id}'),
          child: Text(g.state == 'INVITED' ? 'Voir l’invitation' : 'Ouvrir le groupe')),
      ])),
    );
  }
}

class TogetherGroupFormScreen extends ConsumerStatefulWidget {
  const TogetherGroupFormScreen({super.key});
  @override
  ConsumerState<TogetherGroupFormScreen> createState() => _TogetherGroupFormState();
}

class _TogetherGroupFormState extends ConsumerState<TogetherGroupFormScreen> {
  final _name = TextEditingController();
  String? _key;
  String? _error;
  bool _busy = false;

  @override
  void dispose() { _name.dispose(); super.dispose(); }

  Future<void> _create() async {
    if (_busy || _name.text.trim().length < 3) return;
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(repositoryProvider).createTogetherGroup(_key ??= newTogetherClientId(), _name.text.trim());
      if (!mounted) return;
      if (context.canPop()) {
        context.pop(true);
      } else {
        context.go('/together/groups');
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Nouveau groupe')),
    body: ListView(padding: const EdgeInsets.all(Space.m), children: [
      const Text('Choisissez un nom sans information personnelle. Vous pourrez ensuite inviter vos contacts acceptés. Chaque membre décide de rejoindre le groupe.'),
      const SizedBox(height: Space.m),
      TextField(controller: _name, maxLength: 60, enabled: !_busy, textCapitalization: TextCapitalization.sentences,
        onChanged: (_) => setState(() { _key = null; _error = null; }),
        decoration: const InputDecoration(labelText: 'Nom du groupe', hintText: 'Ex. Amis des concerts')),
      if (_error != null) InlineError(_error!),
      const SizedBox(height: Space.m),
      FilledButton(onPressed: _busy || _name.text.trim().length < 3 ? null : _create,
        child: Text(_busy ? 'Création…' : 'Créer mon groupe')),
    ]),
  );
}

/// Un groupe privé : sorties, sondages et membres, avec la discussion à portée de main.
class TogetherGroupScreen extends ConsumerStatefulWidget {
  final String id;
  final String section; // outings | polls | members
  const TogetherGroupScreen({super.key, required this.id, this.section = 'outings'});
  @override
  ConsumerState<TogetherGroupScreen> createState() => _TogetherGroupState();
}

class _TogetherGroupState extends ConsumerState<TogetherGroupScreen> with BusyAction, SafetyActions {
  late String _section = widget.section;
  late final Live<({TogetherGroup group, List<TogetherPoll> polls, List<GroupMeet> meets, List<Consult> consults})> _live = Live(() async {
    final repo = ref.read(repositoryProvider);
    final group = await repo.togetherGroup(widget.id);
    if (group.state != 'ACTIVE') return (group: group, polls: const <TogetherPoll>[], meets: const <GroupMeet>[], consults: const <Consult>[]);
    final (polls, meets, consults) = await (repo.togetherPolls(widget.id), repo.meets(widget.id), repo.consults(widget.id)).wait;
    return (group: group, polls: polls, meets: meets, consults: consults);
  });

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

  @override
  void didUpdateWidget(TogetherGroupScreen old) {
    super.didUpdateWidget(old);
    // Même groupe ouvert sur une autre section, par exemple depuis « À voir ».
    if (old.section != widget.section) _section = widget.section;
  }

  Future<void> _open(String path, {Object? extra}) async {
    await context.push(path, extra: extra);
    if (mounted) await _live.reload(quiet: true);
  }

  Future<void> _act(Future<void> Function(Repository) action, String? success, {bool leave = false}) async {
    final ok = await run(action, success: success);
    if (!mounted) return;
    if (ok) refreshTogether(ref);
    if (ok && leave) {
      if (context.canPop()) {
        context.pop(true);
      } else {
        context.go('/together/groups');
      }
      return;
    }
    // Même après un échec : l'accès a pu être retiré entre-temps.
    await _live.reload(quiet: true);
  }

  Future<void> _invite(TogetherGroup g) async {
    TogetherDashboard? dashboard;
    if (!await run((r) async => dashboard = await r.together()) || !mounted) return;
    final contacts = dashboard!.connections.where((c) => c.state == 'FRIEND' && !g.members.any((m) => m.profile.id == c.profile.id)).toList();
    final person = await showDialog<TogetherProfile>(
      context: context,
      builder: (ctx) => SimpleDialog(title: const Text('Inviter un contact'), children: [
        if (contacts.isEmpty) const Padding(padding: EdgeInsets.all(Space.m), child: Text('Aucun contact à inviter. Ajoutez d’abord des amis dans Together.')),
        for (final c in contacts) ListTile(
          minTileHeight: kPrimaryTap, contentPadding: const EdgeInsets.symmetric(horizontal: Space.l),
          leading: AliasAvatar(c.profile.alias, size: 36), title: Text(c.profile.alias), onTap: () => Navigator.pop(ctx, c.profile),
        ),
        ListTile(minTileHeight: kPrimaryTap, contentPadding: const EdgeInsets.symmetric(horizontal: Space.l), title: const Text('Annuler'), onTap: () => Navigator.pop(ctx)),
      ]),
    );
    if (person != null && mounted) await _act((r) => r.inviteTogetherGroup(widget.id, person.id), 'Invitation envoyée');
  }

  Future<void> _personOptions(TogetherProfile person, {TogetherGroupMember? removable}) async {
    final choice = await showOptions<String>(context, title: person.alias, options: [
      if (removable != null && removable.state == 'ACTIVE') (icon: removable.reader ? Icons.edit_rounded : Icons.visibility_rounded, label: removable.reader ? 'Laisser participer' : 'Passer en lecture seule', value: 'role', danger: false),
      if (removable != null) (icon: Icons.person_remove_rounded, label: 'Retirer du groupe', value: 'remove', danger: false),
      ...SafetyActions.optionsFor(person),
    ]);
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'role':
        final reader = removable!.reader;
        if (reader || await confirmTogether(context, 'Passer ${person.alias} en lecture seule ?', 'Cette personne lira le groupe sans répondre ni écrire. Ses réponses, trajets et tâches à venir seront retirés.') && mounted) {
          await _act((r) => r.setGroupRole(widget.id, removable.id, reader ? 'PARTICIPANT' : 'READER'), reader ? '${person.alias} peut participer' : '${person.alias} est en lecture seule');
        }
      case 'remove':
        if (await confirmTogether(context, 'Retirer ${person.alias} ?', 'Cette personne ne pourra plus consulter le groupe, la discussion ni les sorties. Ses messages, votes, trajets et réponses seront retirés.') && mounted) {
          await _act((r) => r.removeTogetherGroupMember(widget.id, removable!.id), 'Membre ou invitation retiré');
        }
      case 'report':
        await reportPerson(person);
      case 'block':
        if (await blockPerson(person) && mounted) await _live.reload(quiet: true);
    }
  }

  Future<void> _leaveGroup(TogetherGroup g) async {
    final title = g.isOwner ? 'Supprimer ce groupe ?' : 'Quitter ce groupe ?';
    final body = g.isOwner ? 'La discussion, les sondages, les invitations, les sorties et les réponses seront supprimés pour tous.' : 'Vous ne pourrez plus consulter le groupe. Vos messages, votes, trajets, réponses et informations partagées seront supprimés. Les montants des frais partagés restent, sans votre pseudo.';
    if (await confirmTogether(context, title, body) && mounted) {
      await _act((r) => g.isOwner ? r.deleteTogetherGroup(widget.id) : r.leaveTogetherGroup(widget.id), g.isOwner ? 'Groupe supprimé' : 'Vous avez quitté le groupe', leave: true);
    }
  }

  /// Quitter, signaler ou bloquer en deux appuis depuis n'importe quelle section.
  Future<void> _groupOptions(TogetherGroup g) async {
    final choice = await showOptions<String>(context, title: g.name, options: [
      if (!g.isOwner) ...SafetyActions.optionsFor(g.owner),
      (icon: Icons.logout_rounded, label: g.isOwner ? 'Supprimer le groupe' : g.state == 'ACTIVE' ? 'Quitter le groupe' : 'Refuser l’invitation', value: 'leave', danger: true),
    ]);
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'report':
        await reportPerson(g.owner);
      case 'block':
        if (await blockPerson(g.owner) && mounted) await _live.reload(quiet: true);
      case 'leave' when g.state != 'ACTIVE':
        await _act((r) => r.leaveTogetherGroup(widget.id), 'Invitation refusée', leave: true);
      case 'leave':
        await _leaveGroup(g);
    }
  }

  // ── Sorties ──
  Widget _outing(TogetherGroup g, TogetherGroupOuting o) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DateBlock(o.startAt),
          const SizedBox(width: Space.m),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(o.title, style: Theme.of(context).textTheme.titleLarge),
            Text(togetherDate(o.startAt)),
            Text(o.location),
            if (!o.open) Text(o.status == 'CANCELLED' ? 'Annulée' : 'Passée', style: TextStyle(color: p.danger, fontWeight: FontWeight.w700)),
            const SizedBox(height: Space.xs),
            PlaceBrief(o.place),
          ])),
        ]),
        const SizedBox(height: Space.s),
        RsvpPanel(outing: o, busy: busy, reader: g.reader, onDecision: (d, message) => _act((r) => r.rsvpTogetherGroup(widget.id, o.id, d), message)),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(
          key: ValueKey('open-outing-${o.id}'),
          onPressed: busy ? null : () => _open('/together/groups/${widget.id}/outings/${o.id}'),
          icon: const Icon(Icons.checklist_rounded), label: actionLabel('Organiser et trajets', o.title),
        ),
      ])),
    );
  }

  List<Widget> _outings(TogetherGroup g, List<GroupMeet> meets, List<Consult> consults) {
    final open = g.outings.where((o) => o.open).toList();
    final past = g.outings.where((o) => !o.open).toList().reversed;
    final asking = meets.where((m) => m.open).toList();
    final free = consults.where((c) => c.open).toList();
    return [
      if (asking.isNotEmpty || free.isNotEmpty) const SectionHeader('Trouver un créneau'),
      for (final c in free) ConsultTile(c, onTap: busy ? null : () => _open('/together/groups/${widget.id}/consults/${c.id}')),
      for (final m in asking) MeetTile(m, onTap: busy ? null : () => _open('/together/groups/${widget.id}/meets/${m.id}')),
      const SectionHeader('Sorties collectives'),
      if (open.isEmpty) EmptyState(icon: Icons.celebration_outlined, title: 'Aucune sortie prévue',
        body: g.canPropose ? 'Proposez la première idée, ou lancez un sondage pour choisir ensemble.' : 'Lancez un sondage pour choisir ensemble une activité, un lieu ou une date.'),
      for (final o in open) _outing(g, o),
      Text('Vos réponses sont volontaires. Aucun ajout au planning ni aucune réservation automatique. Les membres voient les totaux de réponses. Votre pseudo n’apparaît que si vous l’acceptez dans les réglages du groupe.', style: TextStyle(color: context.palette.muted)),
      const SizedBox(height: Space.m),
      if (g.canPropose) ActionTile(key: const Key('new-consult'), icon: Icons.groups_rounded, title: 'Quand est-ce qu’on peut tous sortir ?', subtitle: 'Chacun donne ses heures libres', onTap: busy ? null : () => _open('/together/groups/${widget.id}/consult')),
      if (g.canPropose) ActionTile(key: const Key('new-meet'), icon: Icons.event_available_rounded, title: 'Trouver un créneau ensemble', subtitle: 'Proposez deux dates ou deux lieux', onTap: busy ? null : () => _open('/together/groups/${widget.id}/meet')),
      ActionTile(icon: Icons.fact_check_rounded, title: 'Récapitulatif du groupe', subtitle: 'Ce qui vous attend, ce qui est décidé', onTap: busy ? null : () => _open('/together/groups/${widget.id}/summary')),
      _ideas(),
      if (past.isNotEmpty) ...[
        const SectionHeader('Passées ou annulées'),
        for (final o in past) _outing(g, o),
      ],
    ];
  }

  Widget _ideas() => ActionTile(icon: Icons.lightbulb_outline_rounded, title: 'Idées de sorties', subtitle: 'D’après vos centres d’intérêt. Rien n’est envoyé.', onTap: busy ? null : () => _open('/together/groups/${widget.id}/ideas'));

  // ── Membres et réglages ──
  Widget _memberCard(TogetherGroup g, TogetherGroupMember m) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          AliasAvatar(m.profile.alias),
          const SizedBox(width: Space.m),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.mine ? '${m.profile.alias} (vous)' : m.profile.alias, style: Theme.of(context).textTheme.titleMedium),
            Text(m.isOwner ? 'Organise le groupe' : m.state == 'INVITED' ? 'Invitation en attente' : m.reader ? 'Lecture seule' : 'Participe', style: TextStyle(color: p.muted)),
          ])),
          if (!m.mine) IconButton(
            tooltip: 'Options pour ${m.profile.alias}', icon: const Icon(Icons.more_vert_rounded),
            onPressed: busy ? null : () => _personOptions(m.profile, removable: g.isOwner && !m.isOwner ? m : null),
          ),
        ]),
        for (final s in m.shared) Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '${shareLabels[s.key]?.label ?? s.key} : ', style: const TextStyle(fontWeight: FontWeight.w700)),
            TextSpan(text: s.content),
          ])),
        ),
      ])),
    );
  }

  List<Widget> _members(TogetherGroup g) {
    final shared = g.me?.shared.length ?? 0;
    return [
      const SectionHeader('Membres du groupe'),
      for (final m in g.members) _memberCard(g, m),
      if (g.isOwner) ActionTile(key: const Key('group-links'), icon: Icons.link_rounded, title: 'Inviter avec un code', subtitle: 'Limité dans le temps, vous pouvez le fermer', onTap: busy ? null : () => _open('/together/groups/${widget.id}/links')),
      const SectionHeader('Ce que je partage'),
      ActionTile(
        icon: Icons.visibility_rounded, title: 'Choisir ce que ce groupe voit',
        subtitle: shared == 0 ? 'Rien n’est partagé à part votre pseudo' : '$shared information${shared > 1 ? 's' : ''} partagée${shared > 1 ? 's' : ''} avec ce groupe',
        onTap: busy ? null : () => _open('/together/groups/${widget.id}/sharing', extra: g),
      ),
      const SectionHeader('Réglages du groupe'),
      GlassCard(padding: EdgeInsets.zero, child: Column(children: [
        SettingSwitch(title: 'Notifications de ce groupe', subtitle: 'Personnel : les autres membres ne le voient pas', value: !g.muted,
          onChanged: busy ? null : (v) => _act((r) => r.setTogetherGroupMuted(widget.id, !v), v ? 'Notifications activées' : 'Notifications coupées')),
        SettingSwitch(title: 'Montrer mon pseudo quand je participe', subtitle: 'Désactivé : le groupe voit seulement le total', value: g.showRsvp,
          onChanged: busy ? null : (v) => _act((r) => r.setTogetherGroupShowRsvp(widget.id, v), v ? 'Le groupe verra quand vous participez' : 'Seul le total est affiché')),
        if (g.isOwner) SettingSwitch(title: 'Les membres peuvent proposer des sorties', value: g.membersCanPropose,
          onChanged: busy ? null : (v) => _act((r) => r.setTogetherGroupSettings(widget.id, membersCanPropose: v), 'Réglage enregistré')),
      ])),
      const SizedBox(height: Space.l),
      OutlinedButton(onPressed: busy ? null : () => _leaveGroup(g), child: Text(g.isOwner ? 'Supprimer le groupe' : 'Quitter le groupe')),
    ];
  }

  List<Widget> _invitation(TogetherGroup g) => [
    const Text('En acceptant, votre pseudo Together sera visible des membres actuels et futurs. Vous verrez leurs pseudos, les sorties, les sondages et les messages envoyés après votre arrivée. Aucune donnée fonctionnelle ni planning privé ne sera partagé.'),
    const SizedBox(height: Space.m),
    FilledButton(onPressed: busy ? null : () => _act((r) => r.acceptTogetherGroup(widget.id), 'Invitation acceptée'), child: const Text('Rejoindre le groupe')),
    const SizedBox(height: Space.s),
    OutlinedButton(onPressed: busy ? null : () => _act((r) => r.leaveTogetherGroup(widget.id), 'Invitation refusée', leave: true), child: const Text('Refuser l’invitation')),
    const SizedBox(height: Space.s),
    TextButton(onPressed: busy ? null : () => _personOptions(g.owner), child: Text('Signaler ou bloquer ${g.owner.alias}')),
  ];

  Widget _header(TogetherGroup g) => HorizonPanel(builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Semantics(header: true, child: Text(g.name, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: ink))),
    Text(g.memberCount > 0 ? 'Organisé par ${g.owner.alias} · ${g.memberCount} membre${g.memberCount > 1 ? 's' : ''}' : 'Organisé par ${g.owner.alias}'),
    if (g.state == 'ACTIVE') ...[
      const SizedBox(height: Space.m),
      HorizonButton(
        icon: Icons.forum_rounded, label: g.unread > 0 ? 'Discussion · ${g.unread} non lu${g.unread > 1 ? 's' : ''}' : 'Discussion',
        onPressed: busy ? null : () => _open('/together/groups/${widget.id}/chat'),
      ),
    ],
  ]));

  Widget _sections(int openPolls) {
    final p = context.palette;
    return Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
      for (final (key, label, icon) in [
        ('outings', 'Sorties', Icons.celebration_rounded),
        ('polls', openPolls > 0 ? 'Sondages ($openPolls)' : 'Sondages', Icons.how_to_vote_rounded),
        ('members', 'Membres', Icons.people_rounded),
      ]) ChoiceChip(
        avatar: Icon(icon, size: 18, color: _section == key ? p.onPrimary : p.primary), showCheckmark: false,
        label: Text(label), selected: _section == key, labelStyle: TextStyle(color: _section == key ? p.onPrimary : p.onSurface),
        onSelected: (_) => setState(() => _section = key),
      ),
    ]);
  }

  Widget? _action(TogetherGroup g) => switch (_section) {
    _ when g.state != 'ACTIVE' || g.reader => null,
    'outings' when g.canPropose => BottomAction(icon: Icons.add_rounded, label: 'Proposer une sortie', onPressed: busy ? null : () => _open('/together/groups/${widget.id}/outing')),
    'outings' || 'polls' => BottomAction(icon: Icons.how_to_vote_rounded, label: 'Créer un sondage', onPressed: busy ? null : () => _open('/together/groups/${widget.id}/poll')),
    'members' when g.isOwner => BottomAction(icon: Icons.person_add_alt_1_rounded, label: 'Inviter un contact', onPressed: busy ? null : () => _invite(g)),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    // Message, sondage ou sortie reçus pendant que l'écran est ouvert : compteurs à jour sans recharger.
    ref.listen(togetherActivityProvider.select((a) => activitySignature(a, groupId: widget.id)), (before, now) {
      if (before != null && before != now && !busy) _live.reload(quiet: true);
    });
    return _page();
  }

  Widget _page() => Scaffold(
    appBar: AppBar(title: const Text('Groupe privé'), actions: [
      IconButton(tooltip: 'Actualiser le groupe', onPressed: busy ? null : _live.reload, icon: const Icon(Icons.refresh_rounded)),
      ListenableBuilder(listenable: _live, builder: (context, _) {
        final g = _live.data?.group;
        return g == null ? const SizedBox.shrink() : IconButton(tooltip: 'Options du groupe', onPressed: busy ? null : () => _groupOptions(g), icon: const Icon(Icons.more_vert_rounded));
      }),
    ]),
    body: LiveView(live: _live, loadingLabel: 'Chargement du groupe', builder: (context, data) {
      final g = data.group;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
        // La clé remet la liste en haut quand on change de section.
        Expanded(child: ListView(key: ValueKey(_section), padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.l), children: [
          _header(g),
          const SizedBox(height: Space.m),
          if (g.state != 'ACTIVE') ..._invitation(g) else ...[
            if (g.reader) const Padding(padding: EdgeInsets.only(bottom: Space.s), child: Text('Vous suivez ce groupe en lecture. L’organisateur peut changer votre rôle.')),
            _sections(data.polls.where((x) => !x.closed).length),
            ...switch (_section) {
              'polls' => [
                const SectionHeader('Décider ensemble'),
                PollList(
                  polls: data.polls, busy: busy || g.reader, canPropose: g.canPropose,
                  onVote: (poll, ids) => _act((r) => r.voteTogetherPoll(widget.id, poll.id, ids), null),
                  onClose: (poll) => _act((r) => r.closeTogetherPoll(widget.id, poll.id), 'Sondage terminé'),
                  onDelete: (poll) async {
                    if (await confirmTogether(context, 'Supprimer ce sondage ?', 'Le sondage et ses votes disparaîtront pour tout le groupe.') && mounted) {
                      await _act((r) => r.deleteTogetherPoll(widget.id, poll.id), 'Sondage supprimé');
                    }
                  },
                  onPlan: (draft) => _open('/together/groups/${widget.id}/outing', extra: draft),
                ),
                _ideas(),
              ],
              'members' => _members(g),
              _ => _outings(g, data.meets, data.consults),
            },
          ],
        ])),
        ?_action(g),
      ]);
    }),
  );
}

/// Réponse personnelle à une sortie, modifiable à tout moment.
class RsvpPanel extends StatelessWidget {
  final TogetherGroupOuting outing;
  final bool busy;
  final void Function(String decision, String message) onDecision;
  /// Lecture seule : les totaux, sans réponse possible.
  final bool reader;
  const RsvpPanel({super.key, required this.outing, required this.busy, required this.onDecision, this.reader = false});

  @override
  Widget build(BuildContext context) {
    final o = outing;
    final going = o.myDecision == 'GOING';
    final p = context.palette;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${o.going} participation${o.going > 1 ? 's' : ''} · ${o.notGoing} refus${o.toReconfirm > 0 ? ' · ${o.toReconfirm} à reconfirmer' : ''}', style: TextStyle(color: p.muted)),
      if (o.meetingPoint != null) Text('Rendez-vous : ${o.meetingPoint}'),
      if (!reader) Semantics(liveRegion: true, child: Text(
        switch (o.myDecision) { 'GOING' => 'Votre réponse : je participe', 'NOT_GOING' => 'Votre réponse : je ne participe pas', _ => o.reconfirm ? 'La sortie a changé. Venez-vous toujours ?' : 'Vous n’avez pas encore répondu' },
        style: TextStyle(fontWeight: FontWeight.w700, color: going ? p.verified : p.onSurface),
      )),
      if (o.open && !reader) ...[
        const SizedBox(height: Space.s),
        if (!going) FilledButton.icon(onPressed: busy ? null : () => onDecision('GOING', 'Participation enregistrée'), icon: const Icon(Icons.check_rounded), label: actionLabel('Je participe', o.title)),
        if (o.myDecision == null) ...[
          const SizedBox(height: Space.s),
          OutlinedButton(onPressed: busy ? null : () => onDecision('NOT_GOING', 'Réponse enregistrée'), child: actionLabel('Je ne participe pas', o.title)),
        ] else
          TextButton(onPressed: busy ? null : () => onDecision('CLEAR', 'Réponse retirée'), child: actionLabel('Retirer ma réponse', o.title)),
      ],
    ]);
  }
}
