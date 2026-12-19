import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';

const _starters = [
  'Organise ma soirée de vendredi au concert',
  'Trouve-moi un restaurant accessible',
  'Mes rendez-vous cette semaine',
  'Aide-moi à préparer mon dossier MDPH',
];

class AssistantScreen extends ConsumerStatefulWidget {
  final String? initialMessage;
  const AssistantScreen({super.key, this.initialMessage});
  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _Msg {
  final String role;
  final String content;
  final Map<String, dynamic>? payload;
  _Msg(this.role, this.content, [this.payload]);
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_Msg> _messages = [];
  String? _conversationId;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    final m = widget.initialMessage;
    if (m != null && m.trim().isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _send(m));
  }

  @override
  void didUpdateWidget(covariant AssistantScreen old) {
    super.didUpdateWidget(old);
    final m = widget.initialMessage;
    if (m != null && m != old.initialMessage && m.trim().isNotEmpty) _send(m);
  }

  Future<void> _send(String text) async {
    final msg = text.trim();
    if (msg.isEmpty || _sending) return;
    setState(() {
      _messages.add(_Msg('user', msg));
      _sending = true;
      _input.clear();
    });
    _toBottom();
    try {
      final r = await ref.read(repositoryProvider).sendMessage(msg, conversationId: _conversationId);
      _conversationId = r.conversationId;
      setState(() => _messages.add(_Msg('assistant', r.reply.content, r.reply.payload)));
      if (r.reply.payload?['type'] == 'plan') {
        ref.invalidate(plansProvider);
        ref.invalidate(homeProvider);
      }
      // Annonce de la réponse aux lecteurs d'écran.
      if (mounted) SemanticsService.sendAnnouncement(View.of(context), 'Réponse de l’assistant : ${r.reply.content}', TextDirection.ltr);
    } catch (e) {
      setState(() => _messages.add(_Msg('error', ApiException.from(e).message)));
    } finally {
      if (mounted) setState(() => _sending = false);
      _toBottom();
    }
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        final d = context.u.motion;
        d == Duration.zero
            ? _scroll.jumpTo(_scroll.position.maxScrollExtent)
            : _scroll.animateTo(_scroll.position.maxScrollExtent, duration: d, curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Assistant'),
        actions: [
          if (_messages.isNotEmpty)
            IconButton(
              tooltip: 'Nouvelle conversation',
              icon: const Icon(Icons.add_comment_rounded),
              onPressed: () => setState(() {
                _messages.clear();
                _conversationId = null;
              }),
            ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: _messages.isEmpty
              ? ListView(padding: const EdgeInsets.all(Space.m), children: [
                  Icon(Icons.auto_awesome_rounded, size: 44, color: p.primary),
                  const SizedBox(height: Space.s),
                  Text('Que puis-je organiser pour vous ?', style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                  const SizedBox(height: Space.s),
                  Text('Je tiens compte de vos besoins renseignés. Je ne prends aucune décision médicale et ne réserve rien sans vous.',
                      textAlign: TextAlign.center, style: TextStyle(color: p.muted)),
                  const SizedBox(height: Space.l),
                  for (final s in _starters)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: OutlinedButton(onPressed: () => _send(s), child: Align(alignment: Alignment.centerLeft, child: Text(s))),
                    ),
                ])
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(Space.m),
                  itemCount: _messages.length + (_sending ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i == _messages.length) {
                      return Semantics(
                        label: 'L’assistant réfléchit',
                        liveRegion: true,
                        child: const Align(alignment: Alignment.centerLeft, child: Padding(padding: EdgeInsets.all(Space.s), child: CircularProgressIndicator())),
                      );
                    }
                    return _Bubble(msg: _messages[i]);
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: _send,
                  decoration: const InputDecoration(labelText: 'Écrire ou dicter un message'),
                ),
              ),
              const SizedBox(width: Space.s),
              IconButton.filled(
                tooltip: 'Envoyer',
                iconSize: 26,
                style: IconButton.styleFrom(minimumSize: const Size(kPrimaryTap, kPrimaryTap)),
                onPressed: _sending ? null : () => _send(_input.text),
                icon: const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  final _Msg msg;
  const _Bubble({required this.msg});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final mine = msg.role == 'user';
    final err = msg.role == 'error';
    final payload = msg.payload;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
        child: Container(
          margin: const EdgeInsets.only(bottom: Space.s),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: mine ? p.primary : (err ? p.danger.withValues(alpha: 0.12) : p.surface),
            borderRadius: BorderRadius.circular(20),
            border: mine ? null : Border.all(color: err ? p.danger : p.outline.withValues(alpha: 0.35)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              label: mine ? 'Vous' : (err ? 'Erreur' : 'Assistant'),
              child: Text(msg.content, style: TextStyle(color: mine ? p.onPrimary : p.onSurface, height: 1.4)),
            ),
            if (payload?['type'] == 'plan') ...[
              const SizedBox(height: Space.s),
              FilledButton.icon(
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('Ouvrir le plan'),
                onPressed: () => context.push('/plans/${payload!['planId']}'),
              ),
            ],
            if (payload?['type'] == 'places')
              for (final pl in (payload!['places'] as List))
                TextButton(onPressed: () => context.push('/places/${(pl as Map)['id']}'), child: Text('Voir ${pl['name']}')),
            if (payload?['type'] == 'schedule')
              TextButton(onPressed: () => context.go('/calendar'), child: const Text('Ouvrir le planning')),
            if (payload?['type'] == 'info')
              for (final s in (payload!['sources'] as List))
                TextButton.icon(
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text((s as Map)['label'] as String),
                  onPressed: () => launchUrl(Uri.parse(s['url'] as String), mode: LaunchMode.externalApplication),
                ),
          ]),
        ),
      ),
    );
  }
}

/// Exposé pour les tests.
typedef AssistantMessage = ChatMessage;
