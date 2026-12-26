import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'chat_pane.dart';
import 'safety_actions.dart';
import 'widgets.dart';

/// Conversation privée entre deux amis : messages et propositions de sortie.
class TogetherThreadScreen extends ConsumerStatefulWidget {
  final String connectionId;
  const TogetherThreadScreen({super.key, required this.connectionId});
  @override
  ConsumerState<TogetherThreadScreen> createState() => _TogetherThreadState();
}

class _TogetherThreadState extends ConsumerState<TogetherThreadScreen> with BusyAction {
  final _chat = GlobalKey<ChatPaneState>();
  TogetherProfile? _peer;
  bool _outings = false;
  late final Live<TogetherThread> _thread = Live(() => _fetch(null));

  @override
  void dispose() {
    _thread.dispose();
    super.dispose();
  }

  Future<TogetherThread> _fetch(String? before) async {
    final data = await ref.read(repositoryProvider).threadTogether(widget.connectionId, before: before);
    if (mounted && _peer?.id != data.peer.id) setState(() => _peer = data.peer);
    return data;
  }

  late final ChatSource _source = ChatSource(
    fetch: (before) async {
      final t = await _fetch(before);
      return (items: [
        for (final m in t.messages) ChatMessage(id: m.id, mine: m.mine, author: t.peer.alias, content: m.content, at: m.createdAt.toLocal(), canDelete: m.mine, person: m.mine ? null : t.peer),
      ], next: t.nextCursor);
    },
    send: (key, content) => ref.read(repositoryProvider).sendTogetherMessage(widget.connectionId, key, content),
    markRead: (id) => ref.read(repositoryProvider).readTogetherThread(widget.connectionId, id),
    delete: (id) => ref.read(repositoryProvider).deleteTogetherMessage(widget.connectionId, id),
    report: (id, reason) => ref.read(repositoryProvider).reportTogetherMessage(widget.connectionId, id, reason),
    blocked: () async { if (mounted) _leave(); },
  );

  void _refresh() => _outings ? _thread.reload() : _chat.currentState?.refresh();

  void _show(bool outings) {
    if (outings == _outings) return;
    setState(() => _outings = outings);
    if (outings) _thread.reload();
  }

  Future<void> _act(Future<void> Function(Repository) action, String success) async {
    await run(action, success: success);
    if (mounted) await _thread.reload();
  }

  Future<void> _options(TogetherProfile peer) async {
    final choice = await showOptions<String>(context, title: peer.alias, options: [
      (icon: Icons.flag_rounded, label: 'Signaler ce compte', value: 'report', danger: false),
      (icon: Icons.block_rounded, label: 'Bloquer ce contact', value: 'block', danger: true),
    ]);
    if (!mounted || choice == null) return;
    if (choice == 'report') {
      final reason = await askReportReason(context);
      if (reason != null && mounted) await run((r) => r.reportTogether(peer.id, reason), success: 'Signalement envoyé à la modération');
      return;
    }
    if (!await confirmTogether(context, 'Bloquer ${peer.alias} ?', 'La relation, les messages et les propositions de sortie seront supprimés pour vous deux. Les signalements déjà transmis sont conservés. Une invitation de groupe peut être retirée ; si vous êtes tous deux membres actifs, vous quitterez le groupe sauf si vous en êtes propriétaire.') || !mounted) return;
    if (await run((r) => r.blockTogether(peer.id)) && mounted) {
      refreshTogether(ref);
      _leave();
    }
  }

  void _leave() => context.canPop() ? context.pop() : context.go('/together');

  Widget _outingCard(TogetherOuting outing) {
    final future = outing.startAt.isAfter(DateTime.now());
    final status = switch (outing.status) {
      'ACCEPTED' => 'Acceptée',
      'DECLINED' => 'Refusée',
      'CANCELLED' => 'Annulée',
      'EXPIRED' => 'Expirée',
      _ => 'En attente',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DateBlock(outing.startAt),
          const SizedBox(width: Space.m),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(outing.title, style: Theme.of(context).textTheme.titleLarge),
            Text(togetherDate(outing.startAt)),
            Text(outing.location),
            Text('${outing.mine ? 'Votre proposition' : 'Proposition reçue'} · $status', style: TextStyle(color: context.palette.muted)),
          ])),
        ]),
        const SizedBox(height: Space.s),
        if (future && outing.status == 'PENDING' && !outing.mine) ...[
          FilledButton(onPressed: busy ? null : () => _act((r) => r.decideTogetherOuting(widget.connectionId, outing.id, 'accept'), 'Sortie acceptée'), child: actionLabel('Accepter la sortie', outing.title)),
          const SizedBox(height: Space.xs),
          OutlinedButton(onPressed: busy ? null : () => _act((r) => r.decideTogetherOuting(widget.connectionId, outing.id, 'decline'), 'Sortie refusée'), child: actionLabel('Refuser la sortie', outing.title)),
        ],
        if (future && (outing.status == 'ACCEPTED' || (outing.mine && outing.status == 'PENDING')))
          OutlinedButton(onPressed: busy ? null : () async {
            if (await confirmTogether(context, 'Annuler cette sortie ?', 'Votre ami·e verra que la proposition est annulée. Aucune réservation ne sera modifiée.') && mounted) {
              await _act((r) => r.decideTogetherOuting(widget.connectionId, outing.id, 'cancel'), 'Sortie annulée');
            }
          }, child: actionLabel('Annuler la sortie', outing.title)),
        if (outing.mine && (!future || ['DECLINED', 'CANCELLED', 'EXPIRED'].contains(outing.status)))
          TextButton(onPressed: busy ? null : () async {
            if (await confirmTogether(context, 'Supprimer cette proposition ?', 'Elle disparaîtra pour vous deux.') && mounted) {
              await _act((r) => r.deleteTogetherOuting(widget.connectionId, outing.id), 'Proposition supprimée');
            }
          }, child: actionLabel('Supprimer la proposition', outing.title)),
      ])),
    );
  }

  Widget _outingPane() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Expanded(child: LiveView<TogetherThread>(
      live: _thread, loadingLabel: 'Chargement des sorties',
      builder: (context, data) => ListView(padding: const EdgeInsets.all(Space.m), children: [
        const Text('Proposez une sortie à votre ami·e. Aucune réservation ni modification de planning automatique.'),
        const SizedBox(height: Space.m),
        if (data.outings.isEmpty) const EmptyState(icon: Icons.celebration_outlined, title: 'Aucune proposition pour le moment'),
        for (final outing in data.outings) _outingCard(outing),
      ]),
    )),
    BottomAction(icon: Icons.add_rounded, label: 'Proposer une sortie', onPressed: busy ? null : () async {
      final result = await context.push<bool>('/together/thread/${widget.connectionId}/outing');
      if (mounted && result == true) await _thread.reload();
    }),
  ]);

  @override
  Widget build(BuildContext context) {
    final peer = _peer;
    Color ink(bool selected) => selected ? context.palette.onPrimary : context.palette.onSurface;
    return Scaffold(
      appBar: AppBar(title: Text(peer?.alias ?? 'Échanges'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: busy ? null : _refresh, icon: const Icon(Icons.refresh_rounded)),
        if (peer != null) IconButton(tooltip: 'Options pour ${peer.alias}', onPressed: busy ? null : () => _options(peer), icon: const Icon(Icons.more_vert_rounded)),
      ]),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: Wrap(spacing: Space.s, children: [
            ChoiceChip(label: const Text('Messages'), selected: !_outings, labelStyle: TextStyle(color: ink(!_outings)), onSelected: busy ? null : (_) => _show(false)),
            ChoiceChip(label: const Text('Sorties'), selected: _outings, labelStyle: TextStyle(color: ink(_outings)), onSelected: busy ? null : (_) => _show(true)),
          ]),
        ),
        if (busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
        Expanded(child: _outings ? _outingPane() : ChatPane(
          key: _chat, draftKey: 'thread:${widget.connectionId}', source: _source,
          emptyText: 'Échanges privés entre amis acceptés. Dites bonjour !',
        )),
      ]),
    );
  }
}
