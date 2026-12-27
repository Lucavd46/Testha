import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'activity.dart';
import 'safety_actions.dart';
import 'safety_screens.dart';
import 'widgets.dart';

class TogetherScreen extends ConsumerStatefulWidget {
  const TogetherScreen({super.key});
  @override
  ConsumerState<TogetherScreen> createState() => _TogetherScreenState();
}

class _TogetherScreenState extends ConsumerState<TogetherScreen> with BusyAction {
  final _code = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _refreshActivity(); });
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _refreshActivity() => unawaited(ref.read(togetherActivityProvider.notifier).refresh(force: true));

  void _refresh() => refreshTogether(ref);

  Future<void> _act(Future<void> Function(Repository) action, String message) async {
    if (await run(action, success: message) && mounted) _refresh();
  }

  /// Ouvre un écran puis met à jour compteurs et contacts au retour.
  Future<void> _open(String path) async {
    await context.push(path);
    if (mounted) _refresh();
  }

  Future<void> _sendCode() async {
    final code = _code.text.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$').hasMatch(code)) {
      showMessage(context, 'Saisissez le code Together complet.');
      return;
    }
    await _act((r) => r.inviteTogether(code), 'Demande enregistrée. Consultez vos invitations.');
  }

  Future<void> _remove(TogetherConnection c) async {
    if (await confirmTogether(context, 'Retirer cette relation ?', 'Le contact, les messages et les propositions de sortie seront supprimés pour vous deux. Les appartenances et invitations à vos groupes respectifs seront également retirées. Une nouvelle invitation sera nécessaire.') && mounted) {
      await _act((r) => r.removeTogether(c.id), 'Relation retirée');
    }
  }

  Future<void> _options(TogetherConnection c, {bool closed = false}) async {
    final person = c.profile;
    final choice = await showOptions<String>(context, title: person.alias, options: [
      if (c.state != 'INCOMING' || closed) (icon: Icons.person_remove_rounded, label: c.state == 'OUTGOING' ? 'Annuler la demande' : c.state == 'INCOMING' ? 'Refuser l’invitation' : 'Retirer le contact', value: 'remove', danger: false),
      (icon: Icons.flag_rounded, label: 'Signaler', value: 'report', danger: false),
      (icon: Icons.block_rounded, label: 'Bloquer', value: 'block', danger: true),
    ]);
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'remove':
        await _remove(c);
      case 'report':
        final reason = await askReportReason(context);
        if (reason != null && mounted) await _act((r) => r.reportTogether(person.id, reason), 'Signalement envoyé à la modération');
      case 'block':
        if (await confirmTogether(context, 'Bloquer ${person.alias} ?', 'Le contact, les messages, les propositions de sortie et les invitations seront retirés. Vous ne pourrez plus vous inviter ni vous voir dans l’annuaire. Une invitation de groupe peut être retirée ; si vous êtes tous deux membres actifs, vous quitterez le groupe sauf si vous en êtes propriétaire.') && mounted) {
          await _act((r) => r.blockTogether(person.id), 'Compte bloqué');
        }
    }
  }

  Widget _connection(TogetherConnection c, {bool closed = false}) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        AliasAvatar(c.profile.alias),
        const SizedBox(width: Space.m),
        Expanded(child: _PersonHeader(c.profile)),
        UnreadBadge(c.unread),
        IconButton(tooltip: 'Options pour ${c.profile.alias}', onPressed: busy ? null : () => _options(c, closed: closed), icon: const Icon(Icons.more_vert_rounded)),
      ]),
      const SizedBox(height: Space.s),
      if (c.state == 'FRIEND' && !closed) FilledButton.icon(
        key: ValueKey('open-thread-${c.id}'),
        onPressed: busy ? null : () => _open('/together/thread/${c.id}'),
        icon: const Icon(Icons.forum_rounded),
        label: actionLabel('Messages et sorties', c.profile.alias),
      ),
      if (c.state == 'OUTGOING') Text('En attente de sa réponse', style: TextStyle(color: context.palette.muted)),
      if (c.state == 'INCOMING' && !closed) ...[
        FilledButton(onPressed: busy ? null : () => _act((r) => r.acceptTogether(c.id), 'Invitation acceptée'), child: actionLabel('Accepter', c.profile.alias)),
        const SizedBox(height: Space.s),
        OutlinedButton(onPressed: busy ? null : () => _remove(c), child: actionLabel('Refuser', c.profile.alias)),
      ],
    ])),
  );

  Widget _hero(List<TogetherGroup> groups) {
    final upcoming = [for (final g in groups) if (g.nextOuting != null) (group: g, next: g.nextOuting!)]
      ..sort((a, b) => a.next.startAt.compareTo(b.next.startAt));
    final first = upcoming.firstOrNull;
    final t = Theme.of(context).textTheme;
    return HorizonPanel(builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: first == null
      ? [
          Semantics(header: true, child: Text('Envie de sortir ?', style: t.headlineSmall?.copyWith(color: ink))),
          const SizedBox(height: Space.xs),
          const Text('Un concert, un café, un match : réunissez vos amis, votez et organisez-vous ensemble.'),
          const SizedBox(height: Space.m),
          HorizonButton(icon: Icons.celebration_rounded, label: 'Organiser une sortie', onPressed: busy ? null : () => _open('/together/groups')),
        ]
      : [
          const Text('Votre prochaine sortie', style: TextStyle(fontWeight: FontWeight.w700)),
          Semantics(header: true, child: Text(first.next.title, style: t.headlineSmall?.copyWith(color: ink))),
          Text('${togetherDate(first.next.startAt)} · ${first.group.name}'),
          const SizedBox(height: Space.m),
          HorizonButton(icon: Icons.arrow_forward_rounded, label: 'Voir la sortie', onPressed: busy ? null : () => _open('/together/groups/${first.group.id}/outings/${first.next.id}')),
        ]));
  }

  Widget _me(TogetherProfile me) => Row(children: [
    AliasAvatar(me.alias),
    const SizedBox(width: Space.m),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(me.alias, style: Theme.of(context).textTheme.titleLarge),
      Text(me.discoverable ? 'Visible dans l’annuaire' : 'Sur invitation par code uniquement', style: TextStyle(color: context.palette.muted)),
    ])),
    IconButton(tooltip: 'Modifier mon profil', onPressed: busy ? null : () => _open('/together/edit'), icon: const Icon(Icons.edit_rounded)),
  ]);

  Widget _codeCard(TogetherProfile me) => GlassCard(
    padding: EdgeInsets.zero,
    child: Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        minTileHeight: 68,
        leading: Icon(Icons.qr_code_2_rounded, color: context.palette.primary, size: 28),
        title: const Text('Inviter avec un code', style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text('Mon code, ou celui que j’ai reçu', style: TextStyle(color: context.palette.muted)),
        childrenPadding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Mon code Together : partagez-le uniquement avec les personnes de votre choix.'),
          const SizedBox(height: Space.xs),
          SelectableText(me.id, style: Theme.of(context).textTheme.bodySmall),
          OutlinedButton.icon(onPressed: busy ? null : () async {
            await Clipboard.setData(ClipboardData(text: me.id));
            if (mounted) showMessage(context, 'Code copié');
          }, icon: const Icon(Icons.copy_rounded), label: const Text('Copier mon code')),
          const SizedBox(height: Space.m),
          TextField(controller: _code, enabled: !busy, autocorrect: false, enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Code Together reçu', hintText: 'Collez le code partagé', hintMaxLines: 2)),
          const SizedBox(height: Space.s),
          FilledButton(onPressed: busy ? null : _sendCode, child: const Text('Envoyer une invitation')),
        ],
      ),
    ),
  );

  static const _icons = {
    'MESSAGE': Icons.forum_rounded, 'GROUP_MESSAGE': Icons.groups_rounded, 'GROUP_INVITE': Icons.group_add_rounded,
    'OUTING': Icons.celebration_rounded, 'RIDE_REQUEST': Icons.directions_car_rounded, 'POLL': Icons.how_to_vote_rounded, 'MEET': Icons.event_available_rounded, 'CONSULT': Icons.groups_rounded,
    'HELP_ASK': Icons.volunteer_activism_rounded, 'HELP_CHANGE': Icons.update_rounded, 'HELP_ANSWER': Icons.mark_email_read_rounded,
  };

  List<Widget> _member(TogetherDashboard data, TogetherProfile me) {
    final groups = ref.watch(togetherGroupsProvider).value ?? const <TogetherGroup>[];
    final activity = ref.watch(togetherActivityProvider);
    // Les demandes de contact ont leur propre section, avec « Accepter ».
    final todo = [for (final i in activity?.items ?? const <TogetherActivityItem>[]) if (i.kind != 'CONTACT_INVITE') i];
    List<TogetherConnection> of(String state) => [for (final c in data.connections) if (c.state == state) c];
    final incoming = of('INCOMING'), outgoing = of('OUTGOING'), friends = of('FRIEND');
    final groupUnread = groups.fold(0, (n, g) => n + g.unread);
    return [
      _me(me),
      const SizedBox(height: Space.m),
      _hero(groups),
      if (incoming.isNotEmpty) ...[
        const SectionHeader('Invitations reçues'),
        for (final c in incoming) _connection(c),
      ],
      if (todo.isNotEmpty) ...[
        const SectionHeader('À voir'),
        for (final i in todo.take(5)) ActionTile(
          icon: _icons[i.kind] ?? Icons.notifications_rounded, title: activityLabel(i),
          onTap: busy ? null : () => _open(i.route),
        ),
      ],
      const SectionHeader('Sortir à plusieurs'),
      ActionTile(icon: Icons.groups_rounded, title: 'Mes groupes privés', subtitle: 'Discuter, voter et organiser une sortie', count: groupUnread, onTap: busy ? null : () => _open('/together/groups')),
      ActionTile(
        icon: Icons.mail_rounded, title: 'Invitations en attente',
        subtitle: 'Reçues et envoyées, contacts et groupes', count: incoming.length + groups.where((g) => g.state == 'INVITED').length, messages: false,
        onTap: busy ? null : () => _open('/together/invitations'),
      ),
      if (!data.minor) ActionTile(icon: Icons.person_search_rounded, title: 'Découvrir des membres', subtitle: 'Par centre d’intérêt, si chacun l’a choisi', onTap: busy ? null : () => _open('/together/discover')),
      _codeCard(me),
      const SectionHeader('Mes amis'),
      if (friends.isEmpty) GlassCard(child: Text(data.minor ? 'Aucun contact pour le moment. Invitez une personne de votre âge avec un code.' : 'Aucun contact pour le moment. Invitez une personne avec un code ou depuis l’annuaire.')),
      for (final c in friends) _connection(c),
      if (outgoing.isNotEmpty) ...[
        const SectionHeader('Invitations envoyées'),
        for (final c in outgoing) _connection(c),
      ],
      const SectionHeader('Réglages et sécurité'),
      ActionTile(icon: Icons.visibility_rounded, title: 'Qui voit quoi', subtitle: 'Mon profil vu par les autres, et mes réglages', onTap: busy ? null : () => _open('/together/visibility')),
      ActionTile(icon: Icons.notifications_rounded, title: 'Notifications Together', subtitle: 'Choisir quoi recevoir et quand', onTap: busy ? null : () => _open('/together/notifications')),
    ];
  }

  /// Fonctions sociales fermées : on explique, et on laisse se protéger ou tout effacer.
  List<Widget> _closed(TogetherDashboard data) => [
    GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text('Together n’est pas encore ouvert', style: Theme.of(context).textTheme.titleLarge)),
      const SizedBox(height: Space.xs),
      const Text('Les échanges entre membres ouvriront quand une équipe de modération sera prête.'),
      const SizedBox(height: Space.xs),
      const Text('Le reste d’UNLIMITED fonctionne normalement.'),
      if (data.me != null) ...[
        const SizedBox(height: Space.xs),
        const Text('Vous pouvez toujours bloquer, signaler, exporter vos données ou supprimer votre profil Together.'),
      ],
    ])),
    if (data.connections.isNotEmpty) ...[
      const SectionHeader('Mes contacts'),
      for (final c in data.connections) _connection(c, closed: true),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    // Nouveau message, invitation retirée, lecture ailleurs : contacts et groupes suivent sans recharger.
    ref.listen(togetherActivityProvider.select(activitySignature), (before, now) {
      if (before == null || before == now) return;
      ref.invalidate(togetherProvider);
      ref.invalidate(togetherGroupsProvider);
    });
    final value = ref.watch(togetherProvider);
    final data = value.value;
    return Scaffold(
      appBar: AppBar(title: const Text('Together'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: busy ? null : _refresh, icon: const Icon(Icons.refresh_rounded)),
      ]),
      body: data == null
        ? AsyncView<TogetherDashboard>(value: value, onRetry: _refresh, loadingLabel: 'Chargement de Together', builder: (_) => const SizedBox.shrink())
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (value.hasError && !value.isLoading) StaleBanner(message: ApiException.from(value.error!).message, onRetry: _refresh),
            if (busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
            Expanded(child: _body(data)),
          ]),
    );
  }

  Widget _body(TogetherDashboard data) {
    final me = data.me;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      if (data.sanction != null) ...[
        SanctionCard(data.sanction!, onOpen: busy ? null : _open, onAcknowledge: busy || data.locked ? null : () => _act((r) => r.acknowledgeSanction(data.sanction!.id), 'C’est noté')),
        const SizedBox(height: Space.m),
      ],
      if (data.locked) ...const []
      else if (data.closed) ..._closed(data)
      else if (data.tooYoung) const TooYoungCard()
      else if (me != null && data.mustConfirm) GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text('Un point à confirmer', style: Theme.of(context).textTheme.titleLarge)),
        const SizedBox(height: Space.xs),
        const Text('Together a des règles de la communauté et un âge minimum. Votre profil est masqué jusqu’à votre confirmation. Rien n’est perdu.'),
        const SizedBox(height: Space.m),
        FilledButton.icon(onPressed: busy ? null : () => _open('/together/edit'), icon: const Icon(Icons.verified_user_rounded), label: const Text('Confirmer et continuer')),
      ]))
      else if (me != null) ..._member(data, me)
      else HorizonPanel(builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Icon(Icons.diversity_1_rounded, size: 44, color: ink),
        const SizedBox(height: Space.m),
        Semantics(header: true, child: Text('Rencontrer, sans tout partager', style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: ink))),
        const SizedBox(height: Space.s),
        const Text('Créez un pseudo et choisissez les centres d’intérêt que vous souhaitez partager. Votre profil fonctionnel, vos besoins, votre adresse e-mail et votre planning restent privés.'),
        const SizedBox(height: Space.m),
        HorizonButton(icon: Icons.person_add_alt_1_rounded, label: 'Créer mon profil Together', onPressed: busy ? null : () => _open('/together/edit')),
      ])),
      const SectionHeader('Règles et modération'),
      ActionTile(icon: Icons.handshake_rounded, title: 'Règles de la communauté', onTap: busy ? null : () => _open('/together/rules')),
      ActionTile(icon: Icons.gavel_rounded, title: 'Décisions me concernant', subtitle: 'Motif, durée et demande de réexamen', onTap: busy ? null : () => _open('/together/sanctions')),
      ActionTile(icon: Icons.flag_rounded, title: 'Mes signalements', subtitle: 'Reçu, en cours ou traité', onTap: busy ? null : () => _open('/together/reports')),
      const SectionHeader('Comptes bloqués'),
      if (data.blocks.isEmpty) const Text('Aucun compte bloqué.'),
      for (final block in data.blocks) Padding(
        padding: const EdgeInsets.only(bottom: Space.s),
        child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(block.alias ?? 'Compte sans profil Together'),
          TextButton(onPressed: busy ? null : () async {
            if (await confirmTogether(context, 'Débloquer ce compte ?', 'Les invitations seront de nouveau possibles. Aucun ancien contact ou groupe ne sera restauré.') && mounted) {
              await _act((r) => r.unblockTogether(block.id), 'Compte débloqué');
            }
          }, child: actionLabel('Débloquer', block.alias ?? 'compte sans profil')),
        ])),
      ),
      if (me != null) ...[
        const SizedBox(height: Space.l),
        OutlinedButton(onPressed: busy ? null : () async {
          if (await confirmTogether(context, 'Quitter Together ?', 'Votre pseudo, vos centres d’intérêt, vos relations, vos messages, votes, trajets, propositions de sortie et appartenances aux groupes seront supprimés. Les groupes que vous organisez seront supprimés pour tous. Vos blocages, signalements et votre compte UNLIMITED sont conservés.') && mounted) {
            await _act((r) => r.leaveTogether(), 'Profil Together retiré');
          }
        }, child: const Text('Supprimer mon profil Together')),
      ],
    ]);
  }
}

class _PersonHeader extends StatelessWidget {
  final TogetherProfile profile;
  const _PersonHeader(this.profile);

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(profile.alias, style: Theme.of(context).textTheme.titleLarge),
    if (profile.interests.isNotEmpty)
      Text(profile.interests.map((i) => togetherInterests[i] ?? i).join(' · '), style: TextStyle(color: context.palette.muted)),
  ]);
}

class TogetherEditorScreen extends ConsumerWidget {
  const TogetherEditorScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Mon profil')),
    body: AsyncView<TogetherDashboard>(
      value: ref.watch(togetherProvider), onRetry: () => ref.invalidate(togetherProvider),
      builder: (data) => data.tooYoung ? ListView(padding: const EdgeInsets.all(Space.m), children: const [TooYoungCard()]) : _Editor(key: ValueKey(data.me?.id ?? 'new'), data: data),
    ),
  );
}

class _Editor extends ConsumerStatefulWidget {
  final TogetherDashboard data;
  const _Editor({super.key, required this.data});
  TogetherProfile? get me => data.me;
  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final _alias = TextEditingController(text: widget.me?.alias ?? '');
  late final _selected = {...?widget.me?.interests};
  late bool _discoverable = widget.me?.discoverable ?? false;
  final _year = TextEditingController();
  int? _month;
  bool _consent = false;
  bool _rules = false;
  bool _busy = false;
  String? _error;

  bool get _askAge => !widget.data.ageDeclared;
  bool get _askRules => widget.me == null || widget.data.mustConfirm;

  ({int year, int month})? get _birth {
    final y = int.tryParse(_year.text.trim());
    return _month == null || y == null || y < 1900 || y > DateTime.now().year ? null : (year: y, month: _month!);
  }

  /// Même calcul que le serveur : 18 ans au premier jour du mois suivant. Le serveur reste seul juge.
  bool get _minor {
    if (!_askAge) return widget.data.minor;
    final b = _birth;
    return b != null && DateTime(b.year + 18, b.month + 1).isAfter(DateTime.now());
  }

  bool get _complete => _consent && _alias.text.trim().length >= 3 && (!_askAge || _birth != null) && (!_askRules || _rules);

  @override
  void dispose() {
    _alias.dispose();
    _year.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_complete) return;
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(repositoryProvider).saveTogether(_alias.text.trim(), _selected.toList(), _discoverable && !_minor,
          birth: _askAge ? _birth : null, rulesVersion: _askRules ? ref.read(communityRulesProvider).value?.version : null);
      if (!mounted) return;
      ref.invalidate(togetherProvider);
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/together');
      }
    } catch (e) {
      if (!mounted) return;
      final error = ApiException.from(e);
      setState(() => _error = error.message);
      // Âge refusé : l'écran passe à l'explication au lieu de reproposer le formulaire.
      if (error.code == 'together_too_young') ref.invalidate(togetherProvider);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Widget> _age() => [
    const SectionHeader('Votre âge'),
    const Text('Together est ouvert à partir de 15 ans. Les 15-17 ans et les adultes ne peuvent pas entrer en contact. Votre âge n’est jamais affiché. Si vous avez moins de 18 ans, nous gardons seulement la date à partir de laquelle les règles changent pour vous. Vérifiez bien : cette réponse ne peut pas être modifiée ici.'),
    const SizedBox(height: Space.m),
    DropdownButtonFormField<int>(
      initialValue: _month, isExpanded: true,
      decoration: const InputDecoration(labelText: 'Mois de naissance'),
      items: [for (var m = 1; m <= 12; m++) DropdownMenuItem(value: m, child: Text(_months[m - 1]))],
      onChanged: _busy ? null : (v) => setState(() => _month = v),
    ),
    const SizedBox(height: Space.m),
    TextField(controller: _year, enabled: !_busy, maxLength: 4, keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Année de naissance', helperText: '4 chiffres, par exemple 1990', helperMaxLines: 3)),
  ];

  static const _months = ['Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin', 'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre'];

  List<Widget> _rulesConsent() {
    final rules = ref.watch(communityRulesProvider);
    return [
      const SectionHeader('Règles de la communauté'),
      ActionTile(icon: Icons.handshake_rounded, title: 'Lire les règles', onTap: () => context.push('/together/rules')),
      if (rules.hasError) ErrorPanel(message: ApiException.from(rules.error!).message, onRetry: () => ref.invalidate(communityRulesProvider)),
      CheckboxListTile(
        key: const Key('accept-rules'),
        contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
        title: const Text('J’ai lu et j’accepte les règles de la communauté.'),
        value: _rules, onChanged: _busy || !rules.hasValue ? null : (v) => setState(() => _rules = v ?? false),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(Space.m),
    children: [
      const Text('Choisissez un pseudo distinct de votre nom, sans coordonnées ni information médicale. Seules les données saisies ici pourront être partagées.'),
      const SizedBox(height: Space.m),
      TextField(controller: _alias, enabled: !_busy, maxLength: 32, textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(labelText: 'Pseudo', helperText: '3 à 32 caractères', helperMaxLines: 3)),
      const SectionHeader('Centres d’intérêt (facultatifs)'),
      Wrap(spacing: Space.s, runSpacing: Space.s, children: [
        for (final entry in togetherInterests.entries) FilterChip(
          label: Text(entry.value), selected: _selected.contains(entry.key),
          labelStyle: TextStyle(color: _selected.contains(entry.key) ? context.palette.onPrimary : context.palette.onSurface),
          onSelected: _busy ? null : (v) => setState(() => v ? _selected.add(entry.key) : _selected.remove(entry.key)),
        ),
      ]),
      if (_askAge) ..._age(),
      const SizedBox(height: Space.m),
      if (_minor) const Text('Avant 18 ans, votre profil n’apparaît pas dans l’annuaire. Vos amis de votre âge vous invitent avec votre code.')
      else SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Apparaître dans l’annuaire'),
        subtitle: const Text('Désactivé : seules les personnes ayant votre code peuvent vous inviter.'),
        value: _discoverable,
        onChanged: _busy ? null : (v) => setState(() => _discoverable = v),
      ),
      if (_askRules) ..._rulesConsent(),
      CheckboxListTile(
        key: const Key('accept-profile'),
        contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
        title: const Text('J’accepte de partager mon pseudo et ces centres d’intérêt avec les membres selon la visibilité choisie.'),
        value: _consent, onChanged: _busy ? null : (v) => setState(() => _consent = v ?? false),
      ),
      if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger))),
      const SizedBox(height: Space.m),
      FilledButton(
        onPressed: _busy || !_complete ? null : _save,
        child: Text(_busy ? 'Enregistrement…' : 'Enregistrer mon profil'),
      ),
    ],
  );
}

class TogetherDiscoverScreen extends ConsumerStatefulWidget {
  const TogetherDiscoverScreen({super.key});
  @override
  ConsumerState<TogetherDiscoverScreen> createState() => _TogetherDiscoverScreenState();
}

class _TogetherDiscoverScreenState extends ConsumerState<TogetherDiscoverScreen> {
  final _query = TextEditingController();
  String _appliedQuery = '';
  String? _interest;
  int _offset = 0;
  bool _busy = false;
  late Future<TogetherDirectory> _result = _fetch();

  Future<TogetherDirectory> _fetch() =>
      ref.read(repositoryProvider).discoverTogether(q: _appliedQuery, interest: _interest, offset: _offset);

  void _reload() => setState(() { _result = _fetch(); });

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _search() {
    setState(() {
      _appliedQuery = _query.text.trim();
      _offset = 0;
      _result = _fetch();
    });
  }

  Future<void> _act(Future<void> Function(Repository) action, String message) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(ref.read(repositoryProvider));
      if (!mounted) return;
      refreshTogether(ref);
      _reload();
      showMessage(context, message);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Découvrir')),
    body: ListView(padding: const EdgeInsets.all(Space.m), children: [
      const Text('Seuls les membres qui ont choisi d’apparaître ici sont affichés. Vous pouvez aussi inviter une personne par son code Together.'),
      const SizedBox(height: Space.m),
      TextField(controller: _query, enabled: !_busy, maxLength: 32,
        textInputAction: TextInputAction.search, onSubmitted: (_) => _search(),
        decoration: const InputDecoration(labelText: 'Rechercher un pseudo')),
      FilledButton(onPressed: _busy ? null : _search, child: const Text('Rechercher')),
      const SectionHeader('Par centre d’intérêt'),
      Wrap(spacing: Space.s, runSpacing: Space.s, children: [
        for (final entry in togetherInterests.entries) ChoiceChip(
          label: Text(entry.value), selected: _interest == entry.key,
          labelStyle: TextStyle(color: _interest == entry.key ? context.palette.onPrimary : context.palette.onSurface),
          onSelected: _busy ? null : (v) {
            _interest = v ? entry.key : null;
            _search();
          },
        ),
      ]),
      const SizedBox(height: Space.m),
      FutureBuilder<TogetherDirectory>(future: _result, builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator(semanticsLabel: 'Recherche en cours'));
        if (snap.hasError) return ErrorPanel(message: ApiException.from(snap.error!).message, onRetry: _reload);
        final data = snap.data!;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
          if (data.items.isEmpty) const EmptyState(icon: Icons.people_outline_rounded, title: 'Aucun membre trouvé', body: 'Essayez un autre pseudo ou modifiez le filtre.'),
          for (final person in data.items) Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [AliasAvatar(person.alias), const SizedBox(width: Space.m), Expanded(child: _PersonHeader(person))]),
              const SizedBox(height: Space.s),
              FilledButton(onPressed: _busy ? null : () => _act((r) => r.inviteTogether(person.id), 'Invitation enregistrée'), child: actionLabel('Inviter', person.alias)),
              Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
                TextButton(onPressed: _busy ? null : () async {
                  if (await confirmTogether(context, 'Bloquer ${person.alias} ?', 'Cette personne ne pourra plus vous inviter ni vous voir dans l’annuaire. Une invitation de groupe peut être retirée ; si vous êtes tous deux membres actifs, vous quitterez le groupe sauf si vous en êtes propriétaire.') && mounted) {
                    await _act((r) => r.blockTogether(person.id), 'Compte bloqué');
                  }
                }, child: actionLabel('Bloquer', person.alias)),
                TextButton(onPressed: _busy ? null : () async {
                  final reason = await askReportReason(context);
                  if (reason != null && mounted) await _act((r) => r.reportTogether(person.id, reason), 'Signalement envoyé');
                }, child: actionLabel('Signaler', person.alias)),
              ]),
            ])),
          ),
          if (_offset > 0) OutlinedButton(onPressed: _busy ? null : () { _offset = (_offset - 30).clamp(0, 1000).toInt(); _reload(); }, child: const Text('Page précédente')),
          if (data.nextOffset != null) OutlinedButton(onPressed: _busy ? null : () { _offset = data.nextOffset!; _reload(); }, child: const Text('Page suivante')),
        ]);
      }),
    ]),
  );
}
