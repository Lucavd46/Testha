import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'feedback_card.dart';
import 'feedback_labels.dart';

/// Retours reçus, pour l'équipe. L'auteur n'est jamais transmis par le serveur.
class BetaInboxScreen extends ConsumerStatefulWidget {
  const BetaInboxScreen({super.key});
  @override
  ConsumerState<BetaInboxScreen> createState() => _BetaInboxScreenState();
}

class _BetaInboxScreenState extends ConsumerState<BetaInboxScreen> {
  String _status = 'RECEIVED';
  bool _busy = false;

  Future<void> _set(BetaFeedback f, String status) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).setFeedbackStatus(f.id, status);
      ref.invalidate(betaInboxProvider);
      if (mounted) showMessage(context, 'Retour marqué « ${feedbackStatusLabels[status]} »');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final inbox = ref.watch(betaInboxProvider(_status));
    String count(String s) => inbox.value == null ? '' : ' (${inbox.value!.counts[s] ?? 0})';
    return Scaffold(
      appBar: AppBar(title: const Text('Retours de la bêta')),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        Text('Les auteurs ne sont pas indiqués. N’essayez pas de les retrouver.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.m),
        SegmentChoice<String>(
          options: [for (final e in feedbackStatusLabels.entries) (e.key, '${e.value}${count(e.key)}')],
          selected: _status,
          onChanged: (v) => setState(() => _status = v),
        ),
        const SizedBox(height: Space.m),
        AsyncView<BetaInbox>(
          value: inbox,
          onRetry: () => ref.invalidate(betaInboxProvider),
          builder: (data) => data.items.isEmpty
              ? const EmptyState(icon: Icons.inbox_rounded, title: 'Rien ici pour l’instant')
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final (i, f) in data.items.indexed)
                    FeedbackCard(
                      f,
                      action: Wrap(spacing: Space.s, runSpacing: Space.s, children: [
                        for (final e in feedbackStatusLabels.entries)
                          if (e.key != f.status)
                            OutlinedButton(onPressed: _busy ? null : () => _set(f, e.key), child: actionLabel('Marquer : ${e.value.toLowerCase()}', 'retour ${i + 1}, ${FeedbackCard.dateOf(f)}')),
                      ]),
                    ),
                ]),
        ),
      ]),
    );
  }
}
