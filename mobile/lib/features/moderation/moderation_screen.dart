import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/account_screens.dart';

/// Interface de modération : réservée aux comptes MODERATOR/ADMIN (le serveur refuse les autres en 403).
class ModerationScreen extends StatelessWidget {
  const ModerationScreen({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Modération'),
            bottom: const TabBar(isScrollable: true, tabs: [Tab(text: 'Contributions'), Tab(text: 'Signalements'), Tab(text: 'Obstacles'), Tab(text: 'Together')]),
          ),
          body: const TabBarView(children: [_Queue(kind: 'contributions'), _Queue(kind: 'reports'), _Queue(kind: 'obstacles'), _Queue(kind: 'together')]),
        ),
      );
}

class _Queue extends ConsumerStatefulWidget {
  final String kind;
  const _Queue({required this.kind});
  @override
  ConsumerState<_Queue> createState() => _QueueState();
}

class _QueueState extends ConsumerState<_Queue> {
  late Future<List<Map<String, dynamic>>> _items = ref.read(repositoryProvider).moderationQueue(widget.kind);

  void _reload() => setState(() { _items = ref.read(repositoryProvider).moderationQueue(widget.kind); });

  (String, String) _describe(Map<String, dynamic> it) {
    final place = it['place'] as Map?;
    final where = place == null ? '' : '${place['name']}${place['city'] != null ? ' (${place['city']})' : ''}';
    return switch (widget.kind) {
      'contributions' => ('${it['key']} → ${it['value']}', [where, if (it['contradicts'] == true) 'contredit une information existante'].where((s) => s.isNotEmpty).join(' · ')),
      'reports' => ('${it['type']}', [where, if (it['description'] != null) '${it['description']}'].where((s) => s.isNotEmpty).join(' · ')),
      'together' => (
        'Profil signalé : ${it['reportedAlias']}',
        'Motif : ${const {'HARASSMENT': 'Harcèlement', 'INAPPROPRIATE_ALIAS': 'Pseudo inapproprié', 'SPAM': 'Spam', 'OTHER': 'Autre'}[it['reason']] ?? it['reason']} · Pseudo actuel : ${it['currentAlias'] ?? 'Profil retiré'}'
      ),
      _ => (
          obstacleKindLabels[it['kind']] ?? '${it['kind']}',
          [if (it['stopId'] != null) 'Arrêt ${it['stopId']}', '${(it['lat'] as num).toStringAsFixed(5)}, ${(it['lon'] as num).toStringAsFixed(5)}', if (it['description'] != null) '${it['description']}'].join(' · ')
        ),
    };
  }

  Future<void> _decide(Map<String, dynamic> it, bool approve) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(approve ? (widget.kind == 'reports' ? 'Marquer comme traité ?' : widget.kind == 'together' ? 'Retirer le profil communautaire ?' : 'Approuver ?') : 'Refuser ?'),
        content: TextField(controller: note, maxLength: 500, decoration: const InputDecoration(labelText: 'Note de modération (facultative)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmer')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(repositoryProvider).moderate(widget.kind, it['id'] as String, approve, note: note.text.trim());
      if (mounted) showMessage(context, 'Décision enregistrée');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _items,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snap.hasError) return ErrorPanel(message: ApiException.from(snap.error!).message, onRetry: _reload);
        final items = snap.data!;
        if (items.isEmpty) return const EmptyState(icon: Icons.inbox_rounded, title: 'Rien à traiter', body: 'La file de modération est vide.');
        return RefreshIndicator(
          onRefresh: () async => _reload(),
          child: ListView.separated(
            padding: const EdgeInsets.all(Space.m),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: Space.s),
            itemBuilder: (_, i) {
              final it = items[i];
              final (title, sub) = _describe(it);
              return GlassCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  if (sub.isNotEmpty) Text(sub),
                  if (widget.kind == 'together' && it['evidence'] is String) ...[
                    const SizedBox(height: Space.s),
                    const Text('Message transmis volontairement au signalement :'),
                    Text(it['evidence'] as String),
                  ],
                  Text('Reçu le ${DateFormat('d MMM yyyy HH:mm', 'fr_FR').format(DateTime.parse(it['createdAt'] as String).toLocal())}', style: TextStyle(color: p.muted)),
                  const SizedBox(height: Space.s),
                  Wrap(spacing: Space.s, runSpacing: Space.s, children: [
                    FilledButton.icon(onPressed: () => _decide(it, true), icon: const Icon(Icons.check_rounded), label: Text(widget.kind == 'reports' ? 'Traité' : widget.kind == 'together' ? 'Retirer le profil' : 'Approuver')),
                    OutlinedButton.icon(onPressed: () => _decide(it, false), icon: const Icon(Icons.close_rounded), label: const Text('Refuser')),
                  ]),
                ]),
              );
            },
          ),
        );
      },
    );
  }
}
