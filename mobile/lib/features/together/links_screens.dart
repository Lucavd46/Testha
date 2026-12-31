import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'safety_actions.dart';
import 'widgets.dart';

const _roles = {'PARTICIPANT': 'Participer', 'READER': 'Lire seulement'};
const _durations = {1: '1 heure', 24: '1 jour', 72: '3 jours', 168: '7 jours'};

/// Codes d'invitation d'un groupe : limités dans le temps, à fermer quand on veut.
class GroupLinksScreen extends ConsumerStatefulWidget {
  final String groupId;
  const GroupLinksScreen({super.key, required this.groupId});
  @override
  ConsumerState<GroupLinksScreen> createState() => _GroupLinksState();
}

class _GroupLinksState extends ConsumerState<GroupLinksScreen> with BusyAction {
  late final Live<List<GroupLink>> _live = Live(() => ref.read(repositoryProvider).groupLinks(widget.groupId));
  String _role = 'PARTICIPANT';
  int _hours = 24;
  GroupLink? _created;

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

  Widget _chips<T>(Map<T, String> values, T selected, ValueChanged<T> onPick) => Wrap(spacing: Space.s, runSpacing: Space.s, children: [
        for (final e in values.entries) ChoiceChip(
          showCheckmark: false, selected: selected == e.key, label: Text(e.value),
          labelStyle: TextStyle(color: selected == e.key ? context.palette.onPrimary : context.palette.onSurface), onSelected: busy ? null : (_) => setState(() => onPick(e.key)),
        ),
      ]);

  Widget _code(GroupLink l) => GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Votre code', style: TextStyle(fontWeight: FontWeight.w700)),
        SelectableText(l.code!, key: const Key('link-code'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(letterSpacing: 1), semanticsLabel: 'Code : ${l.code!.replaceAll('-', '').split('').join(' ')}'),
        Text('Valable jusqu’au ${togetherDate(l.expiresAt)}. Il ne sera plus affiché ensuite.'),
        const SizedBox(height: Space.s),
        FilledButton.icon(onPressed: () async {
          await Clipboard.setData(ClipboardData(text: l.code!));
          if (mounted) showMessage(context, 'Code copié');
        }, icon: const Icon(Icons.copy_rounded), label: const Text('Copier le code')),
        const SizedBox(height: Space.xs),
        const Text('Envoyez-le vous-même aux personnes de votre choix. Elles l’écrivent dans Together, Invitations, « J’ai un code de groupe ».'),
      ]));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Inviter avec un code')),
        body: LiveView<List<GroupLink>>(live: _live, loadingLabel: 'Chargement des codes', builder: (context, links) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          const Text('La personne verra le nom du groupe et votre pseudo avant de décider. Les règles d’âge et les blocages s’appliquent. Avant 18 ans, il faut aussi être déjà en contact avec vous.'),
          const SectionHeader('Elle pourra'),
          _chips(_roles, _role, (v) => _role = v),
          const SectionHeader('Code valable'),
          _chips(_durations, _hours, (v) => _hours = v),
          const SizedBox(height: Space.m),
          if (_created != null) _code(_created!),
          const SectionHeader('Codes ouverts'),
          if (links.isEmpty) const Text('Aucun code ouvert.'),
          for (final l in links) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${_roles[l.role] ?? l.role}, jusqu’au ${togetherDate(l.expiresAt)}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(l.uses == 0 ? 'Pas encore utilisé' : 'Utilisé ${l.uses} fois'),
            OutlinedButton(key: Key('close-${l.id}'), onPressed: busy ? null : () async {
              if (await run((r) => r.closeGroupLink(widget.groupId, l.id), success: 'Code fermé') && mounted && _created?.id == l.id) setState(() => _created = null);
              if (mounted) await _live.reload(quiet: true);
            }, child: actionLabel('Fermer ce code', 'jusqu’au ${togetherDate(l.expiresAt)}')),
          ]))),
          const SizedBox(height: Space.s),
          Text('Fermer un code empêche de nouvelles arrivées. Les personnes déjà là restent : retirez-les depuis « Membres ». Ce qui a déjà été affiché, copié ou exporté sur un autre téléphone ne peut pas être effacé à distance.', style: TextStyle(color: context.palette.muted)),
        ])),
        bottomNavigationBar: BottomAction(icon: Icons.vpn_key_rounded, label: busy ? 'Un instant…' : 'Créer un code', onPressed: busy ? null : () async {
          GroupLink? made;
          if (await run((r) async => made = await r.createGroupLink(widget.groupId, _role, _hours)) && mounted) {
            setState(() => _created = made);
            await _live.reload(quiet: true);
          }
        }),
      );
}

/// Rejoindre avec un code : voir d'abord, décider ensuite.
class JoinGroupScreen extends ConsumerStatefulWidget {
  const JoinGroupScreen({super.key});
  @override
  ConsumerState<JoinGroupScreen> createState() => _JoinGroupState();
}

class _JoinGroupState extends ConsumerState<JoinGroupScreen> with BusyAction {
  final _code = TextEditingController();
  GroupLinkPreview? _found;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _failed(Object message) => setState(() {
        _found = null;
        _error = '$message';
      });

  Future<void> _look() async {
    setState(() => _error = null);
    GroupLinkPreview? found;
    if (await run((r) async => found = await r.previewGroupLink(_code.text), onError: (e) => _failed(e.message)) && mounted) setState(() => _found = found);
  }

  Future<void> _join() async {
    String? id;
    if (!await run((r) async => id = await r.joinGroupLink(_code.text), success: 'Vous avez rejoint le groupe', onError: (e) => _failed(e.message)) || !mounted) return;
    refreshTogether(ref);
    context.pushReplacement('/together/groups/$id');
  }

  @override
  Widget build(BuildContext context) {
    final g = _found;
    return Scaffold(
      appBar: AppBar(title: const Text('Rejoindre un groupe')),
      body: ListView(padding: const EdgeInsets.all(Space.m), children: [
        const Text('Écrivez le code reçu. Vous verrez le groupe avant de décider.'),
        const SizedBox(height: Space.m),
        TextField(
          key: const Key('join-field'), controller: _code, enabled: !busy, autocorrect: false, enableSuggestions: false, textCapitalization: TextCapitalization.characters, maxLength: 20,
          onChanged: (_) => setState(() { _found = null; _error = null; }), decoration: const InputDecoration(labelText: 'Code du groupe', helperText: '12 lettres et chiffres'),
        ),
        if (_error != null) InlineError(_error!),
        if (g == null) FilledButton(key: const Key('look-group'), onPressed: busy || _code.text.trim().length < 12 ? null : _look, child: Text(busy ? 'Un instant…' : 'Voir le groupe'))
        else GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text(g.groupName, style: Theme.of(context).textTheme.titleLarge)),
          Text('Organisé par ${g.owner.alias}'),
          const SizedBox(height: Space.s),
          if (g.groupId != null) ...[
            const Text('Vous êtes déjà membre de ce groupe.'),
            const SizedBox(height: Space.s),
            FilledButton(onPressed: () => context.pushReplacement('/together/groups/${g.groupId}'), child: const Text('Ouvrir le groupe')),
          ] else ...[
            Text(g.role == 'READER' ? 'Vous pourrez lire le groupe, sans répondre ni écrire.' : 'Vous pourrez répondre, écrire et proposer votre aide.'),
            const Text('Votre pseudo sera visible des membres, actuels et futurs. Vos besoins et votre planning restent privés. Vous pouvez partir à tout moment.'),
            const SizedBox(height: Space.m),
            FilledButton(key: const Key('join-group'), onPressed: busy ? null : _join, child: const Text('Rejoindre le groupe')),
            const SizedBox(height: Space.s),
            OutlinedButton(onPressed: busy ? null : () => context.canPop() ? context.pop() : context.go('/together'), child: const Text('Ne pas rejoindre')),
          ],
        ])),
      ]),
    );
  }
}
