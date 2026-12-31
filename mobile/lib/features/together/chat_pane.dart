import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/auth/auth_controller.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../assistant/voice_input.dart';
import 'safety_actions.dart';
import 'widgets.dart';

/// Identifiant stable de soumission pour un même brouillon. Pas de dépendance supplémentaire.
String newTogetherClientId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class ChatMessage {
  final String id;
  final bool mine;
  final String author;
  final String content;
  final DateTime at;
  final bool canDelete;
  /// Auteur, pour pouvoir le bloquer depuis son message.
  final TogetherProfile? person;
  const ChatMessage({required this.id, required this.mine, required this.author, required this.content, required this.at, required this.canDelete, this.person});
}

typedef ChatPage = ({List<ChatMessage> items, String? next});

/// Accès aux messages d'une conversation privée ou d'un groupe.
class ChatSource {
  final Future<ChatPage> Function(String? before) fetch;
  final Future<void> Function(String clientId, String content) send;
  final Future<void> Function(String messageId) markRead;
  final Future<void> Function(String messageId) delete;
  final Future<void> Function(String messageId, String reason) report;
  /// Appelé après un blocage : la conversation a pu disparaître.
  final Future<void> Function() blocked;
  const ChatSource({required this.fetch, required this.send, required this.markRead, required this.delete, required this.report, required this.blocked});
}

/// Brouillons gardés en mémoire (jamais écrits sur le disque) : quitter l'écran ne perd pas le texte.
class ChatDraft {
  String text = '';
  String? clientId;
  /// Identifiant donné avec un texte préparé ailleurs : gardé pour le premier envoi, même si la personne retouche le texte.
  String? seed;
}

final chatDraftsProvider = Provider<Map<String, ChatDraft>>((ref) {
  ref.watch(authProvider.select((a) => a.status));
  return {};
});

const _quickReplies = [
  'Bonjour ! Comment ça va ?', 'Oui, avec plaisir !', 'Non, pas cette fois.', 'Je suis en route.',
  'Je suis arrivé·e.', 'J’ai besoin d’un peu plus de temps.', 'On se retrouve où ?', 'Merci beaucoup !',
];

/// Discussion : les plus récents en bas, champ de saisie sous le pouce, aucune action par geste.
class ChatPane extends ConsumerStatefulWidget {
  final String draftKey;
  final ChatSource source;
  final String emptyText;
  const ChatPane({super.key, required this.draftKey, required this.source, required this.emptyText});
  @override
  ConsumerState<ChatPane> createState() => ChatPaneState();
}

class ChatPaneState extends ConsumerState<ChatPane> {
  late final ChatDraft _draft = ref.read(chatDraftsProvider).putIfAbsent(widget.draftKey, ChatDraft.new);
  late final _text = TextEditingController(text: _draft.text);
  late final Live<ChatPage> _latest = Live(() => widget.source.fetch(null));
  late final Timer _timer = Timer.periodic(const Duration(seconds: 15), (_) => _poll());
  final List<ChatMessage> _older = [];
  String? _olderNext;
  bool _loadingOlder = false;
  bool _busy = false;
  String? _status;
  bool _statusIsError = false;
  String? _readUpTo;
  String _voiceBase = '';

  @override
  void initState() {
    super.initState();
    _timer;
    // Lu ici : si les messages ne chargent jamais, quitter l'écran ne doit pas chercher le brouillon trop tard.
    _text;
    _latest.addListener(_markRead);
    _latest.reload();
  }

  @override
  void dispose() {
    _timer.cancel();
    _latest.dispose();
    _text.dispose();
    super.dispose();
  }

  bool get _visible {
    final state = WidgetsBinding.instance.lifecycleState;
    return (state == null || state == AppLifecycleState.resumed) && (ModalRoute.of(context)?.isCurrent ?? true);
  }

  void _poll() {
    if (mounted && _visible && !_busy) _latest.reload(quiet: true);
  }

  /// Rechargement demandé par la personne : oublie aussi les pages anciennes (suppressions prises en compte).
  Future<void> refresh() {
    setState(() {
      _older.clear();
      _olderNext = null;
    });
    return _latest.reload();
  }

  void _markRead() {
    final newest = _latest.data?.items.firstOrNull;
    if (_latest.loading || newest == null || newest.id == _readUpTo || !mounted || !_visible) return;
    _readUpTo = newest.id;
    unawaited(() async {
      try {
        await widget.source.markRead(newest.id);
        if (mounted) refreshTogether(ref);
      } on ApiException {
        _readUpTo = null; // Repris au prochain rechargement.
      }
    }());
  }

  /// Première page à jour, suivie des pages anciennes déjà ouvertes (sans doublon).
  List<ChatMessage> _merged(ChatPage page) {
    final ids = page.items.map((m) => m.id).toSet();
    return [...page.items, ..._older.where((m) => !ids.contains(m.id))];
  }

  Future<void> _loadOlder(String cursor) async {
    setState(() => _loadingOlder = true);
    ChatPage? page;
    String? failure;
    try {
      page = await widget.source.fetch(cursor);
    } catch (e) {
      failure = ApiException.from(e).message;
    }
    if (!mounted) return;
    setState(() {
      _loadingOlder = false;
      if (page != null) {
        // Garde la page courante entière : elle glissera quand de nouveaux messages arriveront.
        final known = {for (final m in _older) m.id};
        _older.addAll([..._latest.data!.items, ...page.items].where((m) => known.add(m.id)));
        _older.sort((a, b) => b.at.compareTo(a.at));
        _olderNext = page.next ?? '';
      }
    });
    if (failure != null) showMessage(context, failure);
  }

  void _setText(String value) {
    _text.value = TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length));
    _changed(value);
  }

  void _changed(String value) => setState(() {
        _draft
          ..text = value
          ..clientId = null;
        _status = null;
      });

  Future<void> _send() async {
    final content = _text.text.trim();
    if (content.isEmpty || _busy) return;
    // Même identifiant tant que le texte ne change pas : un nouvel essai ne crée pas de doublon.
    final key = _draft.clientId ??= _draft.seed ?? newTogetherClientId();
    _draft.seed = null;
    setState(() { _busy = true; _status = null; });
    ApiException? failure;
    try {
      await widget.source.send(key, content);
    } catch (e) {
      failure = ApiException.from(e);
    }
    if (failure == null) {
      _draft
        ..text = ''
        ..clientId = null;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusIsError = failure != null;
      _status = failure == null ? 'Message envoyé' : 'Message non envoyé, votre texte est gardé. ${failure.message}';
      if (failure == null) _text.clear();
    });
    if (failure == null || failure.status == 404) await _latest.reload(quiet: true);
  }

  Future<void> _act(Future<void> Function() action, String success, {String? removed}) async {
    if (_busy) return;
    setState(() => _busy = true);
    ApiException? failure;
    try {
      await action();
    } catch (e) {
      failure = ApiException.from(e);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (failure == null && removed != null) _older.removeWhere((m) => m.id == removed);
    });
    showMessage(context, failure?.message ?? success);
    await _latest.reload(quiet: true);
  }

  Future<void> _options(ChatMessage m) async {
    final choice = await showOptions<String>(context, title: m.mine ? 'Mon message' : 'Message de ${m.author}', options: [
      (icon: Icons.copy_rounded, label: 'Copier le texte', value: 'copy', danger: false),
      if (!m.mine) (icon: Icons.flag_rounded, label: 'Signaler ce message', value: 'report', danger: false),
      if (m.person != null) (icon: Icons.block_rounded, label: 'Bloquer ${m.person!.alias}', value: 'block', danger: true),
      if (m.canDelete) (icon: Icons.delete_outline_rounded, label: m.mine ? 'Supprimer mon message' : 'Retirer ce message', value: 'delete', danger: true),
    ]);
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.content));
        if (mounted) showMessage(context, 'Texte copié');
      case 'delete':
        if (await confirmTogether(context, 'Supprimer ce message ?', 'Le message sera retiré de la conversation pour tout le monde. Une copie déjà signalée pourra rester auprès de la modération.')) {
          await _act(() => widget.source.delete(m.id), 'Message supprimé', removed: m.id);
        }
      case 'block':
        final person = m.person!;
        if (!await confirmTogether(context, 'Bloquer ${person.alias} ?', SafetyActions.blockBody) || !mounted) return;
        var done = false;
        await _act(() async {
          await ref.read(repositoryProvider).blockTogether(person.id);
          done = true;
        }, 'Compte bloqué');
        if (!done || !mounted) return;
        refreshTogether(ref);
        await widget.source.blocked();
      case 'report':
        final reason = await askReportReason(context, message: true);
        if (reason == null || !mounted) return;
        if (await confirmTogether(context, 'Transmettre ce message ?', 'Seule cette copie sera accessible aux modérateurs habilités, sans accès aux autres messages.')) {
          await _act(() => widget.source.report(m.id, reason), 'Signalement envoyé');
        }
    }
  }

  Future<void> _quick() async {
    final reply = await showOptions<String>(context, title: 'Réponses rapides', body: 'Le texte choisi est placé dans votre message : vous pouvez le modifier avant d’envoyer.', options: [
      for (final r in _quickReplies) (icon: Icons.chat_bubble_outline_rounded, label: r, value: r, danger: false),
    ]);
    if (mounted && reply != null) _setText(_text.text.trim().isEmpty ? reply : '${_text.text.trimRight()} $reply');
  }

  static String _excerpt(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.characters.length <= 30 ? line : '${line.characters.take(30)}…';
  }

  Widget _bubble(ChatMessage m, {required bool newest}) {
    final p = context.palette;
    final options = IconButton(
      // Le début du message distingue deux boutons voisins à l'oreille (TalkBack) et à la voix (Voice Access).
      tooltip: '${m.mine ? 'Options de mon message' : 'Options du message de ${m.author}'} : ${_excerpt(m.content)}',
      onPressed: _busy ? null : () => _options(m),
      icon: Icon(Icons.more_vert_rounded, color: p.muted),
    );
    final bubble = Flexible(
      child: Semantics(
        container: true,
        liveRegion: newest && !m.mine,
        label: '${m.mine ? 'Vous' : m.author}, ${dayLabel(m.at)} à ${hm(m.at)} : ${m.content}',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: m.mine ? p.primary : p.surface,
            border: context.u.glass ? null : Border.all(color: p.outline, width: 2),
            boxShadow: m.mine ? null : context.u.cardShadow,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18), topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(m.mine ? 18 : 4), bottomRight: Radius.circular(m.mine ? 4 : 18),
            ),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (!m.mine) Text(m.author, style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 13)),
            Text(m.content, style: TextStyle(color: m.mine ? p.onPrimary : p.onSurface, fontSize: 16, height: 1.4)),
            Text(hm(m.at), style: TextStyle(color: m.mine ? p.onPrimary : p.muted, fontSize: 12)),
          ]),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: m.mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: m.mine ? [options, bubble] : [bubble, options],
      ),
    );
  }

  Widget _list(ChatPage page) {
    final p = context.palette;
    final items = _merged(page);
    if (items.isEmpty) {
      return Center(child: SingleChildScrollView(child: EmptyState(icon: Icons.forum_outlined, title: 'Aucun message pour le moment', body: widget.emptyText)));
    }
    final next = _olderNext == null ? page.next : (_olderNext!.isEmpty ? null : _olderNext);
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.s),
      itemCount: items.length + 1,
      itemBuilder: (context, i) {
        if (i == items.length) {
          return next == null
              ? const SizedBox(height: Space.s)
              : Padding(
                  padding: const EdgeInsets.only(bottom: Space.m),
                  child: OutlinedButton(onPressed: _loadingOlder ? null : () => _loadOlder(next), child: Text(_loadingOlder ? 'Chargement…' : 'Messages plus anciens')),
                );
        }
        final m = items[i];
        final previous = i + 1 < items.length ? items[i + 1] : null;
        final newDay = previous == null || !DateUtils.isSameDay(previous.at, m.at);
        return Column(key: ValueKey(m.id), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (newDay)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.s),
              child: Text(dayLabel(m.at), textAlign: TextAlign.center, style: TextStyle(color: p.muted, fontWeight: FontWeight.w700)),
            ),
          _bubble(m, newest: i == 0),
        ]);
      },
    );
  }

  Widget _composer() {
    final p = context.palette;
    return Material(
      color: p.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.xs),
                child: Semantics(liveRegion: true, child: Text(_status!, style: TextStyle(color: _statusIsError ? p.danger : p.verified, fontWeight: FontWeight.w600))),
              ),
            TextField(
              controller: _text, readOnly: _busy, minLines: 1, maxLines: 4, maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              buildCounter: (_, {required currentLength, required isFocused, maxLength}) => currentLength < 900 ? null : Text('$currentLength/$maxLength'),
              decoration: const InputDecoration(labelText: 'Votre message'),
              onChanged: _changed,
            ),
            const SizedBox(height: Space.s),
            Row(children: [
              IconButton(
                tooltip: 'Réponses rapides', iconSize: 26, style: IconButton.styleFrom(minimumSize: const Size(kPrimaryTap, kPrimaryTap)),
                onPressed: _busy ? null : _quick, icon: const Icon(Icons.bolt_rounded),
              ),
              VoiceInputButton(
                onStart: () => _voiceBase = _text.text.trimRight(),
                onText: (t) { if (mounted) _setText(_voiceBase.isEmpty ? t : '$_voiceBase $t'); },
              ),
              const SizedBox(width: Space.xs),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12), minimumSize: const Size(kMinTap, kPrimaryTap)),
                  onPressed: _busy || _text.text.trim().isEmpty ? null : _send,
                  child: Text(_busy ? 'Envoi…' : 'Envoyer'),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LiveView<ChatPage>(
        live: _latest,
        loadingLabel: 'Chargement des échanges',
        builder: (context, page) => LayoutBuilder(
          builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: _list(page)),
            // Clavier ouvert, texte très agrandi ou paysage : la saisie défile au lieu de déborder.
            ConstrainedBox(constraints: BoxConstraints(maxHeight: box.maxHeight * 0.68), child: SingleChildScrollView(child: _composer())),
          ]),
        ),
      );
}
