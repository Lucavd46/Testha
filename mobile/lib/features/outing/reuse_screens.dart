import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/field_reports.dart';
import '../../core/api/outing_check.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart' show transportLabels;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show clockText, minutesText;

final reuseProvider = FutureProvider.autoDispose.family<OutingTemplate, String>((ref, planId) => ref.watch(repositoryProvider).reuseOuting(planId));
final templatesProvider = FutureProvider.autoDispose<List<OutingTemplate>>((ref) => ref.watch(repositoryProvider).outingTemplates());

const _durations = {
  'homeToStopMinutes': 'De chez vous à l’arrêt', 'stopToHomeMinutes': 'De l’arrêt à chez vous', 'tripMinutes': 'Trajet', 'settleMinutes': 'Entrer et s’installer',
  'connectionMinutes': 'Correspondance', 'comfortMinutes': 'Marge avant l’heure limite',
};
List<String> keptTexts(OutingTemplate t) => [
      if (t.startTime != null) 'Début à ${clockText(t.startTime!)}',
      if (t.door['leaveAt'] != null) 'Sortie à ${clockText(t.door['leaveAt'] as String)}',
      if (t.transport != null) 'Transport : ${(transportLabels[t.transport] ?? t.transport!).toLowerCase()}',
      for (final e in _durations.entries) if (t.door[e.key] != null) '${e.value} : ${minutesText(t.door[e.key] as int)}',
    ];

/// Ouvre « Vérifier ma sortie » avec les préférences : le jour reste à choisir, tout le reste est recalculé.
void startFrom(BuildContext context, OutingTemplate t) => context.push(OutingSubject.route(placeId: t.placeId), extra: t);

class ReuseScreen extends ConsumerStatefulWidget {
  final String planId;
  const ReuseScreen({super.key, required this.planId});
  @override
  ConsumerState<ReuseScreen> createState() => _ReuseScreenState();
}

class _ReuseScreenState extends ConsumerState<ReuseScreen> {
  bool _busy = false;
  Future<void> _template(OutingTemplate t) async {
    if (_busy) return;
    final name = await askTemplateName(context, t.name);
    if (name == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).createOutingTemplate(widget.planId, name);
      ref.invalidate(templatesProvider);
      if (mounted) showDone(context, 'Modèle gardé, pour vous seul·e. Il est dans Freedom Planner.');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = ref.watch(reuseProvider(widget.planId));
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Refaire la sortie')),
      bottomNavigationBar: t.value?.available == true
          ? BottomActionBar(children: [
              PrimaryAction(key: const Key('choose-day'), icon: Icons.event_rounded, label: 'Choisir une date', onPressed: () => startFrom(context, t.value!)),
              OutlinedButton.icon(key: const Key('keep-template'), onPressed: _busy ? null : () => _template(t.value!), icon: const Icon(Icons.bookmark_add_rounded), label: const Text('Garder comme modèle')),
            ])
          : null,
      body: AsyncView<OutingTemplate>(
        value: t,
        onRetry: () => ref.invalidate(reuseProvider(widget.planId)),
        loadingLabel: 'Chargement de la sortie',
        builder: (t) {
          final kept = keptTexts(t);
          return ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
            Semantics(header: true, child: Text(t.placeName, style: Theme.of(context).textTheme.headlineSmall)),
            for (final n in t.notes) Padding(padding: const EdgeInsets.only(top: Space.s), child: Text(n, style: const TextStyle(fontWeight: FontWeight.w600))),
            const SectionHeader('Repris de cette sortie'),
            GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Le lieu'),
              for (final k in kept) Text(k),
              Text('Vous pourrez tout changer avant de garder.', style: TextStyle(color: p.muted)),
            ])),
            const SectionHeader('Jamais repris'),
            GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final n in t.notCopied) Padding(padding: const EdgeInsets.only(bottom: 4), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(Icons.remove_rounded, size: 20, color: p.muted), const SizedBox(width: Space.s), Expanded(child: Text(n))])),
            ])),
            if (!t.available) ...[
              const SizedBox(height: Space.m),
              FilledButton.icon(onPressed: () => context.push('/ideas?window=weekend'), icon: const Icon(Icons.lightbulb_rounded), label: const Text('Trouver une autre idée')),
            ],
          ]);
        },
      ),
    );
  }
}

Future<String?> askTemplateName(BuildContext context, String initial) => showDialog<String>(context: context, builder: (_) => _NameDialog(initial));

class _NameDialog extends StatefulWidget {
  final String initial;
  const _NameDialog(this.initial);
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _c = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('Nom du modèle'),
        content: TextField(key: const Key('template-name'), controller: _c, maxLength: 80, decoration: const InputDecoration(labelText: 'Nom'), onChanged: (_) => setState(() {})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
          FilledButton(onPressed: _c.text.trim().isEmpty ? null : () => Navigator.pop(context, _c.text.trim()), child: const Text('Garder')),
        ],
      );
}

class TemplatesScreen extends ConsumerWidget {
  const TemplatesScreen({super.key});

  Future<void> _more(BuildContext context, WidgetRef ref, OutingTemplate t) async {
    final a = await showActionSheet<String>(context, title: t.name, actions: [(Icons.edit_rounded, 'Renommer', null, 'rename'), (Icons.delete_outline_rounded, 'Effacer', null, 'delete')]);
    if (a == null || !context.mounted) return;
    final repo = ref.read(repositoryProvider);
    try {
      if (a == 'rename') {
        final name = await askTemplateName(context, t.name);
        if (name == null) return;
        await repo.renameOutingTemplate(t.id!, name);
      } else {
        if (!await confirmAction(context, title: 'Effacer ce modèle ?', body: 'Vos sorties passées et à venir ne changent pas.', action: 'Effacer')) return;
        await repo.deleteOutingTemplate(t.id!);
      }
      ref.invalidate(templatesProvider);
      if (context.mounted) showDone(context, a == 'rename' ? 'Modèle renommé.' : 'Modèle effacé.');
    } catch (e) {
      if (context.mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes modèles')),
      body: AsyncView<List<OutingTemplate>>(
        value: ref.watch(templatesProvider),
        onRetry: () => ref.invalidate(templatesProvider),
        loadingLabel: 'Chargement de vos modèles',
        builder: (items) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
          Text('Pour vous seul·e. Horaires, prix et accessibilité sont vérifiés à chaque fois.', style: TextStyle(color: p.muted)),
          const SizedBox(height: Space.m),
          if (items.isEmpty) const EmptyState(icon: Icons.bookmark_add_rounded, title: 'Aucun modèle', body: 'Ouvrez une sortie passée ou prévue, puis « Refaire cette sortie ».'),
          for (final t in items)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Semantics(header: true, child: Text(t.name, style: Theme.of(context).textTheme.titleMedium)),
                if (t.placeName != t.name) Text(t.placeName),
                if (keptTexts(t).isNotEmpty) Text(keptTexts(t).take(3).join(', '), style: TextStyle(color: p.muted)),
                for (final n in t.notes) Text(n, style: TextStyle(color: p.declared, fontWeight: FontWeight.w600)),
                const SizedBox(height: Space.s),
                if (t.available) FilledButton.tonalIcon(onPressed: () => startFrom(context, t), icon: const Icon(Icons.event_rounded), label: Text('Choisir une date', semanticsLabel: 'Choisir une date : ${t.name}')),
                TextButton.icon(onPressed: () => _more(context, ref, t), icon: const Icon(Icons.more_horiz_rounded), label: Text('Renommer, effacer', semanticsLabel: 'Renommer, effacer : ${t.name}')),
              ])),
            ),
        ]),
      ),
    );
  }
}
