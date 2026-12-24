import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'widgets.dart';

const shareLabels = {
  'ABOUT': (label: 'À propos de moi', hint: 'Ex. J’adore le rock et les brocantes'),
  'AVAILABILITY': (label: 'Mes disponibilités', hint: 'Ex. Plutôt le week-end'),
  'TRANSPORT': (label: 'Mes déplacements', hint: 'Ex. Je viens en tramway'),
  'HELPFUL': (label: 'Ce qui m’aide', hint: 'Ex. Un endroit calme pour discuter'),
  'CONTACT': (label: 'Me joindre autrement', hint: 'Seulement si vous le souhaitez'),
};

/// Partage choisi, pour un seul groupe. Rien n'est prérempli depuis le profil, les besoins ou le planning.
class TogetherSharingScreen extends ConsumerStatefulWidget {
  final String groupId;
  final TogetherGroup? group;
  const TogetherSharingScreen({super.key, required this.groupId, this.group});
  @override
  ConsumerState<TogetherSharingScreen> createState() => _TogetherSharingState();
}

class _TogetherSharingState extends ConsumerState<TogetherSharingScreen> with BusyAction {
  final _fields = {for (final k in shareLabels.keys) k: TextEditingController()};
  late final Live<TogetherGroup> _live = Live(() async {
    final g = widget.group ?? await ref.read(repositoryProvider).togetherGroup(widget.groupId);
    for (final s in g.me?.shared ?? const <TogetherShare>[]) {
      _fields[s.key]?.text = s.content;
    }
    return g;
  });
  bool _consent = false;

  @override
  void initState() {
    super.initState();
    _live.reload();
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _live.dispose();
    super.dispose();
  }

  List<TogetherShare> get _items => [for (final e in _fields.entries) if (e.value.text.trim().isNotEmpty) TogetherShare(e.key, e.value.text.trim())];

  void _close() => context.canPop() ? context.pop(true) : context.go('/together/groups/${widget.groupId}?section=members');

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ce que je partage')),
    body: LiveView<TogetherGroup>(live: _live, loadingLabel: 'Chargement de vos partages', builder: (context, g) {
      final items = _items;
      final already = g.me?.shared.isNotEmpty ?? false;
      return ListView(padding: const EdgeInsets.all(Space.m), children: [
        Text('Tout est facultatif. Seuls les membres du groupe « ${g.name} », actuels et futurs, verront ce que vous écrivez ici. Rien n’est repris de votre profil, de vos besoins, de vos routines ou de votre planning.'),
        const SizedBox(height: Space.m),
        for (final e in shareLabels.entries) Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: TextField(controller: _fields[e.key], enabled: !busy, maxLength: 300, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() => _consent = false),
            decoration: InputDecoration(labelText: e.value.label, helperText: e.value.hint, helperMaxLines: 3)),
        ),
        const SectionHeader('Aperçu pour le groupe'),
        GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (items.isEmpty) const Text('Le groupe voit uniquement votre pseudo.'),
          for (final i in items) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Text.rich(TextSpan(children: [
            TextSpan(text: '${shareLabels[i.key]!.label} : ', style: const TextStyle(fontWeight: FontWeight.w700)),
            TextSpan(text: i.content),
          ]))),
        ])),
        if (items.isNotEmpty) CheckboxListTile(
          contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
          title: const Text('J’accepte que les membres de ce groupe voient exactement cet aperçu. Je peux tout retirer à tout moment.'),
          value: _consent, onChanged: busy ? null : (v) => setState(() => _consent = v ?? false),
        ),
        const SizedBox(height: Space.s),
        FilledButton(onPressed: busy || items.isEmpty || !_consent ? null : () async {
          if (await run((r) => r.saveTogetherSharing(widget.groupId, items), success: 'Partage enregistré') && mounted) _close();
        }, child: Text(busy ? 'Enregistrement…' : 'Partager avec ce groupe')),
        if (already) Padding(padding: const EdgeInsets.only(top: Space.s), child: OutlinedButton(onPressed: busy ? null : () async {
          if (await run((r) => r.deleteTogetherSharing(widget.groupId), success: 'Plus rien n’est partagé') && mounted) _close();
        }, child: const Text('Tout retirer'))),
      ]);
    }),
  );
}
