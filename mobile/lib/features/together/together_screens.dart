import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

const _interests = {
  'concerts': 'Concerts', 'restaurants': 'Restaurants', 'cinema': 'Cinéma',
  'culture': 'Culture', 'sport': 'Sport', 'shopping': 'Shopping', 'voyage': 'Voyage',
  'jeux': 'Jeux', 'musique': 'Musique',
};
const _reasons = {
  'HARASSMENT': 'Harcèlement',
  'INAPPROPRIATE_ALIAS': 'Pseudo inapproprié',
  'SPAM': 'Spam',
  'OTHER': 'Autre',
};

Future<bool> _confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title), content: Text(body), scrollable: true,
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmer')),
        ],
      ),
    ) ?? false;

Future<String?> _reason(BuildContext context) => showDialog<String>(
  context: context,
  builder: (ctx) => SimpleDialog(
    title: const Text('Motif du signalement'),
    children: [
      for (final reason in _reasons.entries)
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, reason.key), child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s), child: Text(reason.value),
        )),
      SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Padding(
        padding: EdgeInsets.symmetric(vertical: Space.s), child: Text('Annuler'),
      )),
    ],
  ),
);

class TogetherScreen extends ConsumerStatefulWidget {
  const TogetherScreen({super.key});
  @override
  ConsumerState<TogetherScreen> createState() => _TogetherScreenState();
}

class _TogetherScreenState extends ConsumerState<TogetherScreen> {
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _act(Future<void> Function(Repository) action, String message) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(ref.read(repositoryProvider));
      if (!mounted) return;
      ref.invalidate(togetherProvider);
      await ref.read(togetherProvider.future);
      if (mounted) showMessage(context, message);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() async {
    final code = _code.text.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$').hasMatch(code)) {
      showMessage(context, 'Saisissez le code Together complet.');
      return;
    }
    await _act((r) => r.inviteTogether(code), 'Demande enregistrée. Consultez vos invitations.');
  }

  Future<void> _block(TogetherProfile person) async {
    if (await _confirm(context, 'Bloquer ${person.alias} ?', 'Le contact, les messages, les propositions de sortie et les invitations seront retirés. Vous ne pourrez plus vous inviter ni vous voir dans l’annuaire. Une invitation de groupe peut être retirée ; si vous êtes tous deux membres actifs, vous quitterez le groupe sauf si vous en êtes propriétaire.') && mounted) {
      await _act((r) => r.blockTogether(person.id), 'Compte bloqué');
    }
  }

  Future<void> _report(TogetherProfile person) async {
    final reason = await _reason(context);
    if (reason != null && mounted) await _act((r) => r.reportTogether(person.id, reason), 'Signalement envoyé à la modération');
  }

  Widget _connection(TogetherConnection c) {
    final l = switch (c.state) {
      'INCOMING' => 'Invitation reçue',
      'OUTGOING' => 'Invitation envoyée',
      _ => 'Ami·e',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _PersonHeader(c.profile),
        const SizedBox(height: Space.xs),
        Text(l, style: TextStyle(color: context.palette.muted)),
        const SizedBox(height: Space.s),
        if (c.state == 'FRIEND') FilledButton(
          key: ValueKey('open-thread-${c.id}'),
          onPressed: _busy ? null : () => context.push('/together/thread/${c.id}'),
          child: const Text('Messages et sorties'),
        ),
        if (c.state == 'INCOMING') FilledButton(
          onPressed: _busy ? null : () => _act((r) => r.acceptTogether(c.id), 'Invitation acceptée'),
          child: const Text('Accepter'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () async {
            if (await _confirm(context, 'Retirer cette relation ?', 'Le contact, les messages et les propositions de sortie seront supprimés pour vous deux. Les appartenances et invitations à vos groupes respectifs seront également retirées. Une nouvelle invitation sera nécessaire.') && mounted) {
              await _act((r) => r.removeTogether(c.id), 'Relation retirée');
            }
          },
          child: Text(switch (c.state) { 'INCOMING' => 'Refuser', 'OUTGOING' => 'Annuler la demande', _ => 'Retirer le contact' }),
        ),
        Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
          TextButton(onPressed: _busy ? null : () => _block(c.profile), child: const Text('Bloquer')),
          TextButton(onPressed: _busy ? null : () => _report(c.profile), child: const Text('Signaler')),
        ]),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(togetherProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Together'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : () => ref.invalidate(togetherProvider), icon: const Icon(Icons.refresh_rounded)),
      ]),
      body: AsyncView<TogetherDashboard>(
        value: value, onRetry: () => ref.invalidate(togetherProvider),
        builder: (data) {
          final me = data.me;
          return ListView(padding: const EdgeInsets.all(Space.m), children: [
            if (_busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
            if (me == null) ...[
              GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Icon(Icons.people_outline_rounded, size: 44, color: context.palette.primary),
                const SizedBox(height: Space.m),
                Text('Rencontrer, sans tout partager', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: Space.s),
                const Text('Créez un pseudo et choisissez les centres d’intérêt que vous souhaitez partager. Votre profil fonctionnel, vos besoins, votre adresse e-mail et votre planning restent privés.'),
                const SizedBox(height: Space.m),
                FilledButton(onPressed: _busy ? null : () => context.push('/together/edit'), child: const Text('Créer mon profil Together')),
              ])),
            ] else ...[
              GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _PersonHeader(me),
                const SizedBox(height: Space.s),
                Text(me.discoverable ? 'Visible dans l’annuaire' : 'Sur invitation par code uniquement'),
                OutlinedButton(onPressed: _busy ? null : () => context.push('/together/edit'), child: const Text('Modifier mon profil')),
                const SizedBox(height: Space.s),
                const Text('Mon code Together : partagez-le uniquement avec les personnes de votre choix.'),
                const SizedBox(height: Space.xs),
                SelectableText(me.id, style: Theme.of(context).textTheme.bodySmall),
                TextButton(onPressed: _busy ? null : () async {
                  await Clipboard.setData(ClipboardData(text: me.id));
                  if (context.mounted) showMessage(context, 'Code copié');
                }, child: const Text('Copier mon code')),
              ])),
              const SectionHeader('Sorties à plusieurs'),
              FilledButton(onPressed: _busy ? null : () => context.push('/together/groups'), child: const Text('Mes groupes privés')),
              const SectionHeader('Rencontres'),
              FilledButton(onPressed: _busy ? null : () => context.push('/together/discover'), child: const Text('Découvrir des membres')),
              const SizedBox(height: Space.s),
              GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(controller: _code, enabled: !_busy, autocorrect: false, enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Code Together reçu', hintText: 'Collez le code partagé', hintMaxLines: 2)),
                const SizedBox(height: Space.s),
                OutlinedButton(onPressed: _busy ? null : _sendCode, child: const Text('Envoyer une invitation')),
              ])),
              for (final (state, title, empty) in const [
                ('INCOMING', 'Invitations reçues', 'Aucune invitation reçue.'),
                ('OUTGOING', 'Invitations envoyées', 'Aucune demande en attente.'),
                ('FRIEND', 'Mes amis', 'Aucun contact pour le moment.'),
              ]) ...[
                SectionHeader(title),
                if (!data.connections.any((c) => c.state == state)) Text(empty),
                for (final c in data.connections.where((c) => c.state == state)) _connection(c),
              ],
            ],
            const SectionHeader('Comptes bloqués'),
            if (data.blocks.isEmpty) const Text('Aucun compte bloqué.'),
            for (final block in data.blocks) Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(block.alias ?? 'Compte sans profil Together'),
                TextButton(onPressed: _busy ? null : () async {
                  if (await _confirm(context, 'Débloquer ce compte ?', 'Les invitations seront de nouveau possibles. Aucun ancien contact ou groupe ne sera restauré.') && mounted) {
                    await _act((r) => r.unblockTogether(block.id), 'Compte débloqué');
                  }
                }, child: const Text('Débloquer')),
              ])),
            ),
            if (me != null) ...[
              const SizedBox(height: Space.l),
              OutlinedButton(onPressed: _busy ? null : () async {
                if (await _confirm(context, 'Quitter Together ?', 'Votre pseudo, vos centres d’intérêt, vos relations, vos messages, vos propositions de sortie et vos appartenances aux groupes seront supprimés. Les groupes que vous organisez seront supprimés pour tous. Vos blocages, signalements et votre compte UNLIMITED sont conservés.') && mounted) {
                  await _act((r) => r.leaveTogether(), 'Profil Together retiré');
                }
              }, child: const Text('Supprimer mon profil Together')),
            ],
          ]);
        },
      ),
    );
  }
}

class _PersonHeader extends StatelessWidget {
  final TogetherProfile profile;
  const _PersonHeader(this.profile);

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(profile.alias, style: Theme.of(context).textTheme.titleLarge),
    if (profile.interests.isNotEmpty)
      Text(profile.interests.map((i) => _interests[i] ?? i).join(' · ')),
  ]);
}

class TogetherEditorScreen extends ConsumerWidget {
  const TogetherEditorScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Mon profil')),
    body: AsyncView<TogetherDashboard>(
      value: ref.watch(togetherProvider), onRetry: () => ref.invalidate(togetherProvider),
      builder: (data) => _Editor(key: ValueKey(data.me?.id ?? 'new'), me: data.me),
    ),
  );
}

class _Editor extends ConsumerStatefulWidget {
  final TogetherProfile? me;
  const _Editor({super.key, this.me});
  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final _alias = TextEditingController(text: widget.me?.alias ?? '');
  late final _selected = {...?widget.me?.interests};
  late bool _discoverable = widget.me?.discoverable ?? false;
  bool _consent = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _alias.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_consent) return;
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(repositoryProvider).saveTogether(_alias.text.trim(), _selected.toList(), _discoverable);
      if (!mounted) return;
      ref.invalidate(togetherProvider);
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/together');
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
        for (final entry in _interests.entries) FilterChip(
          label: Text(entry.value), selected: _selected.contains(entry.key),
          labelStyle: TextStyle(color: _selected.contains(entry.key) ? context.palette.onPrimary : context.palette.onSurface),
          onSelected: _busy ? null : (v) => setState(() => v ? _selected.add(entry.key) : _selected.remove(entry.key)),
        ),
      ]),
      const SizedBox(height: Space.m),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Apparaître dans l’annuaire'),
        subtitle: const Text('Désactivé : seules les personnes ayant votre code peuvent vous inviter.'),
        value: _discoverable,
        onChanged: _busy ? null : (v) => setState(() => _discoverable = v),
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
        title: const Text('J’accepte de partager mon pseudo et ces centres d’intérêt avec les membres selon la visibilité choisie.'),
        value: _consent, onChanged: _busy ? null : (v) => setState(() => _consent = v ?? false),
      ),
      if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger))),
      const SizedBox(height: Space.m),
      FilledButton(
        onPressed: _busy || !_consent || _alias.text.trim().length < 3 ? null : _save,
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
      ref.invalidate(togetherProvider);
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
        for (final entry in _interests.entries) ChoiceChip(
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
              _PersonHeader(person),
              const SizedBox(height: Space.s),
              FilledButton(onPressed: _busy ? null : () => _act((r) => r.inviteTogether(person.id), 'Invitation enregistrée'), child: const Text('Inviter')),
              Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
                TextButton(onPressed: _busy ? null : () async {
                  if (await _confirm(context, 'Bloquer ${person.alias} ?', 'Cette personne ne pourra plus vous inviter ni vous voir dans l’annuaire. Une invitation de groupe peut être retirée ; si vous êtes tous deux membres actifs, vous quitterez le groupe sauf si vous en êtes propriétaire.') && mounted) {
                    await _act((r) => r.blockTogether(person.id), 'Compte bloqué');
                  }
                }, child: const Text('Bloquer')),
                TextButton(onPressed: _busy ? null : () async {
                  final reason = await _reason(context);
                  if (reason != null && mounted) await _act((r) => r.reportTogether(person.id, reason), 'Signalement envoyé');
                }, child: const Text('Signaler')),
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
