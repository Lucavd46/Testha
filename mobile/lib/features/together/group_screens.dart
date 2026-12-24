import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'thread_screen.dart' show newTogetherClientId;

Future<bool> _confirm(BuildContext context, String title, String message) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title), content: Text(message), scrollable: true,
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmer')),
        ],
      ),
    ) ?? false;

class TogetherGroupsScreen extends ConsumerStatefulWidget {
  const TogetherGroupsScreen({super.key});
  @override
  ConsumerState<TogetherGroupsScreen> createState() => _TogetherGroupsState();
}

class _TogetherGroupsState extends ConsumerState<TogetherGroupsScreen> {
  late Future<List<TogetherGroup>> _future = ref.read(repositoryProvider).togetherGroups();
  void _reload() => setState(() { _future = ref.read(repositoryProvider).togetherGroups(); });

  Future<void> _open(String path) async {
    await context.push(path);
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Mes groupes'), actions: [
      IconButton(tooltip: 'Actualiser les groupes', onPressed: _reload, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: FutureBuilder<List<TogetherGroup>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator(semanticsLabel: 'Chargement des groupes'));
        if (snap.hasError) return ErrorPanel(message: ApiException.from(snap.error!).message, onRetry: _reload);
        final groups = snap.data!;
        return ListView(padding: const EdgeInsets.all(Space.m), children: [
          const Text('Organisez des sorties à plusieurs. Les groupes sont privés et uniquement sur invitation. Vos besoins, données médicales et planning restent privés.'),
          const SizedBox(height: Space.m),
          FilledButton(onPressed: () => _open('/together/groups/new'), child: const Text('Créer un groupe')),
          const SectionHeader('Invitations reçues'),
          if (!groups.any((g) => g.state == 'INVITED')) const Text('Aucune invitation reçue.'),
          for (final g in groups.where((g) => g.state == 'INVITED')) _card(g),
          const SectionHeader('Mes groupes privés'),
          if (!groups.any((g) => g.state == 'ACTIVE')) const Text('Aucun groupe pour le moment.'),
          for (final g in groups.where((g) => g.state == 'ACTIVE')) _card(g),
        ]);
      },
    ),
  );

  Widget _card(TogetherGroup g) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(g.name, style: Theme.of(context).textTheme.titleLarge),
      Text(g.isOwner ? 'Vous organisez ce groupe' : 'Organisé par ${g.owner.alias}'),
      const SizedBox(height: Space.s),
      OutlinedButton(key: ValueKey('open-group-${g.id}'), onPressed: () => _open('/together/groups/${g.id}'),
        child: Text(g.state == 'INVITED' ? 'Voir l’invitation' : 'Ouvrir le groupe')),
    ])),
  );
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
      TextField(controller: _name, maxLength: 60, enabled: !_busy,
        onChanged: (_) => setState(() { _key = null; _error = null; }),
        decoration: const InputDecoration(labelText: 'Nom du groupe', hintText: 'Ex. Amis des concerts')),
      if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger))),
      const SizedBox(height: Space.m),
      FilledButton(onPressed: _busy || _name.text.trim().length < 3 ? null : _create,
        child: Text(_busy ? 'Création…' : 'Créer mon groupe')),
    ]),
  );
}

class TogetherGroupScreen extends ConsumerStatefulWidget {
  final String id;
  const TogetherGroupScreen({super.key, required this.id});
  @override
  ConsumerState<TogetherGroupScreen> createState() => _TogetherGroupState();
}

class _TogetherGroupState extends ConsumerState<TogetherGroupScreen> {
  bool _busy = false;
  late Future<TogetherGroup> _future = ref.read(repositoryProvider).togetherGroup(widget.id);

  void _reload() => setState(() { _future = ref.read(repositoryProvider).togetherGroup(widget.id); });

  Future<void> _act(Future<void> Function(Repository) action, String success, {bool leave = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(ref.read(repositoryProvider));
      if (!mounted) return;
      showMessage(context, success);
      if (leave) {
        if (context.canPop()) {
          context.pop(true);
        } else {
          context.go('/together/groups');
        }
      } else {
        _reload();
      }
    } catch (e) {
      if (!mounted) return;
      final failure = ApiException.from(e);
      showMessage(context, failure.message);
      if (failure.status == 404) _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _invite(TogetherGroup g) async {
    if (_busy) return;
    setState(() => _busy = true);
    TogetherProfile? selected;
    try {
      final dashboard = await ref.read(repositoryProvider).together();
      if (!mounted) return;
      final contacts = dashboard.connections.where((c) => c.state == 'FRIEND' && !g.members.any((m) => m.profile.id == c.profile.id)).toList();
      selected = await showDialog<TogetherProfile>(
        context: context,
        builder: (ctx) => SimpleDialog(title: const Text('Inviter un contact'), children: [
          if (contacts.isEmpty) const Padding(padding: EdgeInsets.all(Space.m), child: Text('Aucun contact à inviter. Ajoutez d’abord des amis dans Together.')),
          for (final c in contacts) SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, c.profile),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: Space.s), child: Text(c.profile.alias)),
          ),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
        ]),
      );
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    final person = selected;
    if (person != null && mounted) await _act((r) => r.inviteTogetherGroup(widget.id, person.id), 'Invitation envoyée');
  }

  Future<void> _block(TogetherProfile person) async {
    if (await _confirm(context, 'Bloquer ${person.alias} ?', 'Vos relations et échanges privés seront retirés. Une invitation de groupe peut être retirée ; si vous êtes tous deux membres actifs, vous quitterez le groupe sauf si vous en êtes propriétaire.') && mounted) {
      await _act((r) => r.blockTogether(person.id), 'Compte bloqué');
    }
  }

  Future<void> _report(TogetherProfile person) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: const Text('Motif du signalement'), children: [
        for (final item in const [('HARASSMENT', 'Harcèlement'), ('INAPPROPRIATE_ALIAS', 'Pseudo inapproprié'), ('SPAM', 'Spam'), ('OTHER', 'Autre')])
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, item.$1), child: Padding(padding: const EdgeInsets.symmetric(vertical: Space.s), child: Text(item.$2))),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
      ]),
    );
    if (reason != null && mounted) await _act((r) => r.reportTogether(person.id, reason), 'Signalement envoyé à la modération');
  }

  Widget _personActions(TogetherProfile p) => Wrap(spacing: Space.s, children: [
    TextButton(onPressed: _busy ? null : () => _block(p), child: Text('Bloquer ${p.alias}')),
    TextButton(onPressed: _busy ? null : () => _report(p), child: Text('Signaler ${p.alias}')),
  ]);

  Widget _membership(TogetherGroup g, TogetherGroupMember m) => GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text(m.profile.alias, style: Theme.of(context).textTheme.titleMedium),
    Text(m.isOwner ? 'Organisateur' : m.state == 'INVITED' ? 'Invitation en attente' : 'Membre accepté'),
    if (!m.mine) _personActions(m.profile),
    if (g.isOwner && !m.isOwner)
      OutlinedButton(onPressed: _busy ? null : () async {
        if (await _confirm(context, 'Retirer ${m.profile.alias} ?', 'Cette personne ne pourra plus consulter le groupe ni les sorties ; ses réponses seront retirées.') && mounted) {
          await _act((r) => r.removeTogetherGroupMember(widget.id, m.id), 'Membre ou invitation retiré');
        }
      }, child: const Text('Retirer du groupe')),
  ]));

  Widget _outing(TogetherGroup g, TogetherGroupOuting o) {
    final open = o.status == 'OPEN' && o.startAt.isAfter(DateTime.now());
    final status = o.status == 'CANCELLED' ? 'Annulée' : open ? 'À venir' : 'Passée';
    return GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(o.title, style: Theme.of(context).textTheme.titleLarge),
      Text(o.location),
      Text(DateFormat('dd/MM/yyyy à HH:mm').format(o.startAt.toLocal())),
      Text(status),
      Text('${o.going} participation(s) • ${o.notGoing} refus'),
      const SizedBox(height: Space.s),
      Text(switch (o.myDecision) { 'GOING' => 'Votre réponse : je participe', 'NOT_GOING' => 'Votre réponse : je ne participe pas', _ => 'Vous n’avez pas encore répondu' }),
      if (open) ...[
        FilledButton(onPressed: _busy || o.myDecision == 'GOING' ? null : () => _act((r) => r.rsvpTogetherGroup(widget.id, o.id, 'GOING'), 'Participation enregistrée'), child: const Text('Je participe')),
        OutlinedButton(onPressed: _busy || o.myDecision == 'NOT_GOING' ? null : () => _act((r) => r.rsvpTogetherGroup(widget.id, o.id, 'NOT_GOING'), 'Réponse enregistrée'), child: const Text('Je ne participe pas')),
        if (o.myDecision != null) TextButton(onPressed: _busy ? null : () => _act((r) => r.rsvpTogetherGroup(widget.id, o.id, 'CLEAR'), 'Réponse retirée'), child: const Text('Retirer ma réponse')),
      ],
      if (g.isOwner && open) TextButton(onPressed: _busy ? null : () async {
        if (await _confirm(context, 'Annuler cette sortie ?', 'Le groupe verra que la sortie est annulée. Aucune réservation ne sera modifiée.') && mounted) {
          await _act((r) => r.cancelTogetherGroupOuting(widget.id, o.id), 'Sortie annulée');
        }
      }, child: const Text('Annuler la sortie')),
      if (g.isOwner && !open) TextButton(onPressed: _busy ? null : () async {
        if (await _confirm(context, 'Supprimer cette sortie ?', 'Elle disparaîtra pour tous les membres du groupe.') && mounted) {
          await _act((r) => r.deleteTogetherGroupOuting(widget.id, o.id), 'Sortie supprimée');
        }
      }, child: const Text('Supprimer la sortie')),
    ]));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Groupe privé'), actions: [
      IconButton(tooltip: 'Actualiser le groupe', onPressed: _busy ? null : _reload, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: FutureBuilder<TogetherGroup>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator(semanticsLabel: 'Chargement du groupe'));
        if (snap.hasError) return ErrorPanel(message: ApiException.from(snap.error!).message, onRetry: _reload);
        final g = snap.data!;
        return ListView(padding: const EdgeInsets.all(Space.m), children: [
          if (_busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
          Text(g.name, style: Theme.of(context).textTheme.headlineSmall),
          Text('Organisé par ${g.owner.alias}'),
          const SizedBox(height: Space.s),
          if (g.state == 'INVITED') ...[
            const Text('En acceptant, votre pseudo Together sera visible des membres actuels et futurs. Vous verrez leurs pseudos et les sorties partagées. Aucune donnée fonctionnelle ni planning privé ne sera partagé.'),
            const SizedBox(height: Space.m),
            FilledButton(onPressed: _busy ? null : () => _act((r) => r.acceptTogetherGroup(widget.id), 'Invitation acceptée'), child: const Text('Rejoindre le groupe')),
            OutlinedButton(onPressed: _busy ? null : () => _act((r) => r.leaveTogetherGroup(widget.id), 'Invitation refusée', leave: true), child: const Text('Refuser l’invitation')),
            _personActions(g.owner),
          ] else ...[
            const Text('Vos réponses sont volontaires. Aucun ajout au planning ni aucune réservation automatique. Les membres voient uniquement les totaux de réponses et leur propre choix.'),
            const SectionHeader('Sorties collectives'),
            if (g.isOwner) FilledButton(onPressed: _busy ? null : () async {
              final result = await context.push<bool>('/together/groups/${widget.id}/outing');
              if (mounted && result == true) _reload();
            }, child: const Text('Proposer une sortie')),
            if (g.outings.isEmpty) const Text('Aucune sortie proposée.'),
            for (final o in g.outings) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: _outing(g, o)),
            const SectionHeader('Membres'),
            if (g.isOwner) FilledButton(onPressed: _busy ? null : () => _invite(g), child: const Text('Inviter un contact')),
            for (final m in g.members) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: _membership(g, m)),
            const SizedBox(height: Space.l),
            OutlinedButton(onPressed: _busy ? null : () async {
              final title = g.isOwner ? 'Supprimer ce groupe ?' : 'Quitter ce groupe ?';
              final body = g.isOwner ? 'Les invitations, sorties et réponses seront supprimées pour tous.' : 'Vous ne pourrez plus consulter les sorties. Vos réponses seront supprimées.';
              if (await _confirm(context, title, body) && mounted) {
                await _act((r) => g.isOwner ? r.deleteTogetherGroup(widget.id) : r.leaveTogetherGroup(widget.id), g.isOwner ? 'Groupe supprimé' : 'Vous avez quitté le groupe', leave: true);
              }
            }, child: Text(g.isOwner ? 'Supprimer le groupe' : 'Quitter le groupe')),
          ],
        ]);
      },
    ),
  );
}
