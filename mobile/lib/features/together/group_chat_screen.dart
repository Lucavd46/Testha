import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import 'chat_pane.dart';

/// Discussion d'un groupe privé. Un nouveau membre ne voit que les messages envoyés depuis son arrivée.
class TogetherGroupChatScreen extends ConsumerStatefulWidget {
  final String groupId;
  const TogetherGroupChatScreen({super.key, required this.groupId});
  @override
  ConsumerState<TogetherGroupChatScreen> createState() => _TogetherGroupChatState();
}

class _TogetherGroupChatState extends ConsumerState<TogetherGroupChatScreen> {
  final _chat = GlobalKey<ChatPaneState>();
  Repository get _repo => ref.read(repositoryProvider);

  late final ChatSource _source = ChatSource(
    fetch: (before) async {
      final page = await _repo.togetherGroupMessages(widget.groupId, before: before);
      return (items: [
        for (final m in page.items) ChatMessage(id: m.id, mine: m.mine, author: m.author, content: m.content, at: m.createdAt, canDelete: m.canDelete,
          person: m.mine || m.profileId == null ? null : TogetherProfile(id: m.profileId!, alias: m.author, interests: const [])),
      ], next: page.next);
    },
    send: (key, content) => _repo.sendTogetherGroupMessage(widget.groupId, key, content),
    markRead: (id) => _repo.readTogetherGroup(widget.groupId, id),
    delete: (id) => _repo.deleteTogetherGroupMessage(widget.groupId, id),
    report: (id, reason) => _repo.reportTogetherGroupMessage(widget.groupId, id, reason),
    // Selon la règle des groupes, je reste (organisateur) ou j'ai quitté : la liste des groupes montre le résultat.
    blocked: () async { if (mounted) context.canPop() ? context.pop() : context.go('/together/groups'); },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Discussion'), actions: [
      IconButton(tooltip: 'Actualiser', onPressed: () => _chat.currentState?.refresh(), icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: ChatPane(
      key: _chat, draftKey: 'group:${widget.groupId}', source: _source,
      emptyText: 'Seuls les membres actuels du groupe peuvent lire cette discussion. Une personne qui rejoint le groupe ne voit pas les messages plus anciens.',
    ),
  );
}
