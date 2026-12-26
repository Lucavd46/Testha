import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'widgets.dart';

/// Règles, mesures de modération et recours : un langage simple, sans jugement, et toujours une suite possible.

class CommunityRulesScreen extends ConsumerWidget {
  const CommunityRulesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Règles')),
    body: AsyncView<CommunityRules>(
      value: ref.watch(communityRulesProvider), onRetry: () => ref.invalidate(communityRulesProvider), loadingLabel: 'Chargement des règles',
      builder: (rules) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        Semantics(header: true, child: Text(rules.title, style: Theme.of(context).textTheme.headlineSmall)),
        const SizedBox(height: Space.xs),
        Text(rules.intro),
        for (final s in rules.sections) ...[
          SectionHeader(s.title),
          for (final item in s.items) Padding(
            padding: const EdgeInsets.only(bottom: Space.s, left: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const ExcludeSemantics(child: Text('•  ')),
              Expanded(child: Text(item)),
            ]),
          ),
        ],
        const SizedBox(height: Space.m),
        Text('Version du ${rules.version.split('-').reversed.join('/')}', style: TextStyle(color: context.palette.muted)),
      ]),
    ),
  );
}

class TooYoungCard extends StatelessWidget {
  const TooYoungCard({super.key});
  @override
  Widget build(BuildContext context) => GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Semantics(header: true, child: Text('Together ouvre à 15 ans', style: Theme.of(context).textTheme.titleLarge)),
    const SizedBox(height: Space.xs),
    const Text('D’après l’âge indiqué, vous ne pouvez pas encore créer de profil. Toutes les autres fonctions d’UNLIMITED restent disponibles.'),
    const SizedBox(height: Space.s),
    const Text('Si vous vous êtes trompé de date, contactez l’équipe UNLIMITED.'),
  ]));
}

String _effect(TogetherSanction s) => switch (s.kind) {
  'WARNING' => 'Rien n’est bloqué. Relisez les règles pour éviter une mesure plus importante.',
  'RESTRICTION' => 'Vous pouvez lire et répondre aux sorties, mais pas écrire ni inviter.',
  'SUSPENSION' => 'Together est fermé pour vous. Le reste d’UNLIMITED fonctionne normalement.',
  _ => 'Votre profil Together a été supprimé et ne peut pas être recréé. Le reste d’UNLIMITED fonctionne normalement.',
};

/// Une mesure, dans l'ordre où l'on se pose les questions : quoi, jusqu'à quand, pourquoi, que faire.
class SanctionCard extends StatelessWidget {
  final TogetherSanction sanction;
  final ValueChanged<String>? onOpen;
  final VoidCallback? onAcknowledge;
  const SanctionCard(this.sanction, {super.key, this.onOpen, this.onAcknowledge});

  @override
  Widget build(BuildContext context) {
    final s = sanction;
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final kind = sanctionLabels[s.kind] ?? s.kind;
    final title = switch (s.state) { 'LIFTED' when s.liftReason != null => '$kind : mesure levée', 'LIFTED' => '$kind : annulé', 'ENDED' => '$kind : terminé', _ => kind };
    return GlassCard(
      tint: s.active ? p.declared.withValues(alpha: 0.10) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(s.active ? Icons.gavel_rounded : Icons.check_circle_rounded, color: s.active ? p.declared : p.verified),
          const SizedBox(width: Space.s),
          Expanded(child: Semantics(header: true, child: Text(title, style: t.titleLarge))),
        ]),
        const SizedBox(height: Space.xs),
        if (s.active) Text(_effect(s)),
        if (s.active && s.endsAt != null) Text('Jusqu’au ${togetherDate(s.endsAt!)}.', style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: Space.s),
        Text('Motif : ${reportReasonLabels[s.reason] ?? s.reason}. Décision du ${togetherDate(s.createdAt)}.'),
        if (s.explanation != null) Text(s.explanation!),
        if (s.liftReason != null) ...[
          const SizedBox(height: Space.s),
          Text('La modération a levé cette mesure avant la fin.${s.kind == 'EXCLUSION' ? ' Vous pouvez recréer un profil. L’ancien contenu n’est pas récupérable.' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('Message : ${s.liftReason}'),
        ],
        if (s.appeal case final a?) ...[
          const SizedBox(height: Space.s),
          Text(switch (a.status) {
            'OPEN' => 'Réexamen demandé. Une personne de la modération va vous répondre ici.',
            'OVERTURNED' => 'Réexamen accepté : la mesure est annulée.${s.kind == 'EXCLUSION' ? ' Vous pouvez recréer un profil ; l’ancien contenu n’est pas récupérable.' : ''}',
            _ => 'Réexamen terminé : la mesure est maintenue.',
          }, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (a.reply != null) Text('Réponse : ${a.reply}'),
        ],
        const SizedBox(height: Space.m),
        if (s.canAppeal) FilledButton.icon(
          onPressed: onOpen == null ? null : () => onOpen!('/together/sanctions/${s.id}/appeal'),
          icon: const Icon(Icons.rate_review_rounded), label: actionLabel('Demander un réexamen', '$kind du ${togetherDate(s.createdAt)}'),
        ),
        if (!s.acknowledged && onAcknowledge != null) ...[
          const SizedBox(height: Space.s),
          OutlinedButton(onPressed: onAcknowledge, child: const Text('J’ai compris')),
        ],
      ]),
    );
  }
}

class TogetherSanctionsScreen extends ConsumerWidget {
  const TogetherSanctionsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Décisions')),
    body: AsyncView<List<TogetherSanction>>(
      value: ref.watch(togetherSanctionsProvider), onRetry: () => ref.invalidate(togetherSanctionsProvider), loadingLabel: 'Chargement des décisions',
      builder: (items) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        const Text('Chaque décision est prise par une personne. Vous pouvez demander un réexamen une fois par décision, pendant six mois.'),
        const SizedBox(height: Space.m),
        if (items.isEmpty) const EmptyState(icon: Icons.check_circle_outline_rounded, title: 'Aucune décision', body: 'La modération n’a pris aucune mesure à votre sujet.'),
        for (final s in items) Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: SanctionCard(s, onOpen: (path) async {
            await context.push(path);
            ref.invalidate(togetherSanctionsProvider);
          }),
        ),
      ]),
    ),
  );
}

class TogetherAppealScreen extends ConsumerStatefulWidget {
  final String sanctionId;
  const TogetherAppealScreen({super.key, required this.sanctionId});
  @override
  ConsumerState<TogetherAppealScreen> createState() => _TogetherAppealScreenState();
}

class _TogetherAppealScreenState extends ConsumerState<TogetherAppealScreen> with BusyAction {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _error = null);
    final ok = await run((r) => r.appealSanction(widget.sanctionId, _text.text.trim()),
        success: 'Demande envoyée', onError: (e) => setState(() => _error = e.message));
    if (!ok || !mounted) return;
    ref.invalidate(togetherProvider);
    context.canPop() ? context.pop() : context.go('/together');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Réexamen')),
    body: ListView(padding: const EdgeInsets.all(Space.m), children: [
      Semantics(header: true, child: Text('Expliquez votre point de vue', style: Theme.of(context).textTheme.titleLarge)),
      const SizedBox(height: Space.xs),
      const Text('Une personne de la modération relira la décision, et ce sera une autre personne si l’équipe le permet. Une seule demande est possible. La mesure continue pendant le réexamen.'),
      const SizedBox(height: Space.m),
      TextField(controller: _text, enabled: !busy, minLines: 4, maxLines: 10, maxLength: 1000, onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(labelText: 'Votre message', helperText: 'Quelques mots suffisent. N’indiquez pas d’information médicale.', helperMaxLines: 4)),
      if (_error != null) InlineError(_error!),
    ]),
    bottomNavigationBar: BottomAction(icon: Icons.send_rounded, label: busy ? 'Envoi…' : 'Envoyer la demande', onPressed: busy || _text.text.trim().length < 10 ? null : _send),
  );
}
