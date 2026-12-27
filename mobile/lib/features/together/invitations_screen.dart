import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'activity.dart';
import 'safety_actions.dart';
import 'widgets.dart';

/// Toutes les invitations en attente, reçues et envoyées, pour les contacts et les groupes.
class TogetherInvitationsScreen extends ConsumerStatefulWidget {
  const TogetherInvitationsScreen({super.key});
  @override
  ConsumerState<TogetherInvitationsScreen> createState() => _TogetherInvitationsState();
}

class _TogetherInvitationsState extends ConsumerState<TogetherInvitationsScreen> with BusyAction, SafetyActions {
  late final _live = Live<TogetherInvitations>(() => ref.read(repositoryProvider).togetherInvitations());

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

  Future<void> _act(Future<void> Function(Repository) action, String success) async {
    final ok = await run(action, success: success);
    if (!mounted) return;
    if (ok) refreshTogether(ref);
    // Même après un échec : l'invitation a pu être retirée entre-temps.
    await _live.reload(quiet: true);
  }

  Future<void> _options(TogetherProfile person) async {
    if (await personSafety(person) && mounted) await _live.reload(quiet: true);
  }

  Widget _card(TogetherInvite i, {required bool group, required bool received}) {
    final t = Theme.of(context).textTheme;
    final muted = TextStyle(color: context.palette.muted);
    final subject = group ? (received ? 'groupe ${i.title}' : '${i.person.alias}, groupe ${i.title}') : i.title;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          AliasAvatar(i.title),
          const SizedBox(width: Space.m),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(i.title, style: t.titleLarge),
            Text(group ? (received ? 'Groupe privé. ${i.person.alias} vous invite.' : 'Groupe privé. Vous avez invité ${i.person.alias}.')
                : (received ? 'Souhaite devenir votre contact' : 'En attente de sa réponse'), style: muted),
            Text('Depuis le ${dayLabel(i.createdAt)}', style: muted),
          ])),
          IconButton(tooltip: 'Signaler ou bloquer ${i.person.alias}, $subject', onPressed: busy ? null : () => _options(i.person), icon: const Icon(Icons.more_vert_rounded)),
        ]),
        const SizedBox(height: Space.s),
        if (received) ...[
          FilledButton(onPressed: busy ? null : () => _act((r) => group ? r.acceptTogetherGroup(i.id) : r.acceptTogether(i.id), 'Invitation acceptée'), child: actionLabel('Accepter', subject)),
          const SizedBox(height: Space.s),
          OutlinedButton(onPressed: busy ? null : () => _act((r) => group ? r.leaveTogetherGroup(i.id) : r.removeTogether(i.id), 'Invitation refusée'), child: actionLabel('Refuser', subject)),
          if (group) TextButton(onPressed: busy ? null : () async {
            await context.push('/together/groups/${i.id}');
            if (mounted) await _live.reload(quiet: true);
          }, child: actionLabel('Voir ce qui sera partagé', subject)),
        ] else
          OutlinedButton(onPressed: busy ? null : () => _act((r) => group ? r.removeTogetherGroupMember(i.id, i.memberId!) : r.removeTogether(i.id), 'Invitation annulée'), child: actionLabel('Annuler mon invitation', subject)),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Une invitation arrive ou disparaît pendant que l'écran est ouvert : il se met à jour seul.
    ref.listen(togetherActivityProvider.select((a) => a?.items.where((i) => i.kind == 'CONTACT_INVITE' || i.kind == 'GROUP_INVITE').map((i) => i.key).join()), (before, now) {
      if (before != null && before != now && !busy) _live.reload(quiet: true);
    });
    return Scaffold(
      appBar: AppBar(title: const Text('Invitations'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: busy ? null : _live.reload, icon: const Icon(Icons.refresh_rounded)),
      ]),
      body: LiveView<TogetherInvitations>(live: _live, loadingLabel: 'Chargement des invitations', builder: (context, d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          ActionTile(key: const Key('join-code'), icon: Icons.vpn_key_rounded, title: 'J’ai un code de groupe', subtitle: 'Voir le groupe avant de le rejoindre', onTap: busy ? null : () => context.push('/together/join')),
          SectionHeader('Reçues (${d.received})'),
          if (d.received == 0) const Text('Aucune invitation reçue en attente.'),
          for (final i in d.receivedContacts) _card(i, group: false, received: true),
          for (final i in d.receivedGroups) _card(i, group: true, received: true),
          SectionHeader('Envoyées (${d.sent})'),
          if (d.sent == 0) const Text('Aucune invitation envoyée en attente.'),
          for (final i in d.sentContacts) _card(i, group: false, received: false),
          for (final i in d.sentGroups) _card(i, group: true, received: false),
          const SizedBox(height: Space.m),
          Text('Refuser ou annuler ne prévient pas l’autre personne. L’invitation disparaît simplement.', style: TextStyle(color: context.palette.muted)),
        ])),
      ])),
    );
  }
}
