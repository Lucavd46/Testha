import '../../seuil.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/plan_edit_screen.dart' show BeforeAfter;
import 'voice_input.dart';

const _starters = [
  (Icons.music_note_rounded, 'Quels concerts à Nancy prochainement ?'),
  (Icons.restaurant_rounded, 'Trouve-moi un restaurant accessible'),
  (Icons.compare_arrows_rounded, 'Propose-moi plusieurs scénarios pour samedi soir'),
  (Icons.event_note_rounded, 'Mes rendez-vous cette semaine'),
  (Icons.description_rounded, 'Aide-moi à préparer mon dossier MDPH'),
];

/// Mêmes demandes que les boutons de « Modifier ce plan ».
const _planStarters = [
  (Icons.event_repeat_rounded, 'Même sortie vendredi'),
  (Icons.lock_rounded, 'Garde la salle'),
  (Icons.group_add_rounded, 'Ajoute deux amis'),
  (Icons.schedule_rounded, 'Et si je pars 20 minutes plus tôt ?'),
];

class AssistantScreen extends ConsumerStatefulWidget {
  final String? initialMessage;
  /// Plan dont on parle : « même sortie vendredi » vise celui-ci.
  final String? planId;
  const AssistantScreen({super.key, this.initialMessage, this.planId});
  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _Msg {
  final String role;
  final String content;
  final Map<String, dynamic>? payload;
  final bool local;
  _Msg(this.role, this.content, [this.payload, this.local = true]);
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _scaffold = GlobalKey<ScaffoldState>();
  final List<_Msg> _messages = [];
  String? _conversationId;
  bool _sending = false;
  bool _localOnly = false;
  late String? _planId = widget.planId;

  @override
  void initState() {
    super.initState();
    final m = widget.initialMessage;
    if (m != null && m.trim().isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _send(m));
  }

  @override
  void didUpdateWidget(covariant AssistantScreen old) {
    super.didUpdateWidget(old);
    // Un autre plan ouvre une autre conversation : les demandes ne se mélangent pas.
    if (widget.planId != null && widget.planId != old.planId) {
      _reset();
      _planId = widget.planId;
    }
    final m = widget.initialMessage;
    if (m != null && m != old.initialMessage && m.trim().isNotEmpty) _send(m);
  }

  /// Change à chaque conversation ouverte ou commencée.
  int _thread = 0;

  Future<void> _send(String text) async {
    final msg = text.trim();
    if (msg.isEmpty || _sending) return;
    // Un nouvel essai remplace la question restée sans réponse au lieu de la répéter.
    if (_messages.length >= 2 && _messages.last.role == 'error' && _messages[_messages.length - 2].content == msg) _messages.removeRange(_messages.length - 2, _messages.length);
    setState(() {
      _messages.add(_Msg('user', msg));
      _sending = true;
      _input.clear();
    });
    _toBottom();
    final thread = _thread;
    try {
      final r = await ref.read(repositoryProvider).sendMessage(msg, conversationId: _conversationId, planId: _conversationId == null ? _planId : null);
      if (!mounted) return;
      // Autre conversation ouverte entre-temps : la réponse reste dans la sienne (historique).
      if (thread != _thread) return ref.invalidate(conversationsProvider);
      _conversationId = r.conversationId;
      setState(() {
        _localOnly = r.localOnly;
        _messages.add(_Msg('assistant', accord(r.reply.content), r.reply.payload, r.engine == 'local'));
      });
      ref.invalidate(conversationsProvider);
      if (r.reply.payload?['type'] == 'plan') {
        ref.invalidate(plansProvider);
        ref.invalidate(homeProvider);
      }
      // Annonce de la réponse aux lecteurs d'écran.
      if (mounted) SemanticsService.sendAnnouncement(View.of(context), 'Réponse du Copilot : ${accord(r.reply.content)}', TextDirection.ltr);
    } catch (e) {
      if (mounted && thread == _thread) setState(() => _messages.add(_Msg('error', ApiException.from(e).message)));
    } finally {
      if (mounted && thread == _thread) setState(() => _sending = false);
      _toBottom();
    }
  }

  Future<void> _open(ConversationInfo c) async {
    Navigator.of(context).maybePop();
    try {
      final msgs = await ref.read(repositoryProvider).conversation(c.id);
      if (!mounted) return;
      setState(() {
        _thread++;
        _sending = false;
        _conversationId = c.id;
        _planId = null;
        _localOnly = false;
        _messages
          ..clear()
          ..addAll(msgs.map((m) => _Msg(m.role, m.role == 'user' ? m.content : accord(m.content), m.payload)));
      });
      _toBottom();
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  void _reset() => setState(() {
        _thread++;
        _sending = false;
        _messages.clear();
        _planId = null;
        _conversationId = null;
        _localOnly = false;
      });

  /// Affichage simplifié : les actions secondaires tiennent dans un seul bouton.
  Future<void> _more() async {
    final a = await showActionSheet<String>(context, title: 'Plus d’actions', actions: [
      if (!ref.read(seuilProvider)) (Icons.wb_sunny_rounded, 'Résumé de ma journée', null, 'briefing'),
      (Icons.history_rounded, 'Historique des conversations', null, 'history'),
      (Icons.tune_rounded, 'Réglages du Copilot', 'Ce qu’il peut lire et retenir', 'settings'),
    ]);
    if (!mounted || a == null) return;
    a == 'history' ? _scaffold.currentState?.openEndDrawer() : context.push('/assistant/$a');
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        final d = context.u.motion;
        d == Duration.zero
            ? _scroll.jumpTo(_scroll.position.maxScrollExtent)
            : _scroll.animateTo(_scroll.position.maxScrollExtent, duration: d, curve: Curves.easeOut);
      }
    });
  }

  Widget _field() => TextField(
        controller: _input,
        minLines: 1,
        maxLines: 4,
        textInputAction: TextInputAction.send,
        onSubmitted: _send,
        decoration: const InputDecoration(labelText: 'Message'),
      );

  Widget _mic() => VoiceInputButton(onText: (t) => setState(() => _input.text = t));

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      key: _scaffold,
      appBar: AppBar(
        title: const BarTitle('Copilot'),
        actions: [
          if (context.simplified) IconButton(key: const Key('copilot-more'), tooltip: 'Plus d’actions', icon: const Icon(Icons.more_horiz_rounded), onPressed: _more) else ...[
          if (!ref.watch(seuilProvider)) IconButton(tooltip: 'Résumé de ma journée', icon: const Icon(Icons.wb_sunny_rounded), onPressed: () => context.push('/assistant/briefing')),
          IconButton(tooltip: 'Réglages du Copilot', icon: const Icon(Icons.tune_rounded), onPressed: () => context.push('/assistant/settings')),
          IconButton(tooltip: 'Historique des conversations', icon: const Icon(Icons.history_rounded), onPressed: () => _scaffold.currentState?.openEndDrawer()),
          ],
          if (_messages.isNotEmpty) IconButton(tooltip: 'Nouvelle conversation', icon: const Icon(Icons.add_comment_rounded), onPressed: _reset),
        ],
      ),
      endDrawer: _HistoryDrawer(onOpen: _open, currentId: _conversationId, onDeleted: (id) => id == null || id == _conversationId ? _reset() : null),
      body: Column(children: [
        if (_localOnly)
          Semantics(
            liveRegion: true,
            child: Container(
              width: double.infinity,
              color: p.accent.withValues(alpha: 0.12),
              padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 8),
              child: Row(children: [
                Icon(Icons.lock_rounded, size: 18, color: p.accent),
                const SizedBox(width: Space.s),
                Expanded(child: Text('Conversation sensible : elle reste traitée uniquement sur le serveur SEUIL.', style: TextStyle(color: p.onSurface))),
              ]),
            ),
          ),
        if (_planId != null) _AboutPlan(_planId!, onClose: _reset),
        Expanded(
          child: _messages.isEmpty
              ? _Welcome(onAsk: _send, aboutPlan: _planId != null)
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(Space.m),
                  itemCount: _messages.length + (_sending ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i == _messages.length) {
                      return Semantics(
                        label: 'Le Copilot réfléchit',
                        liveRegion: true,
                        child: const Align(alignment: Alignment.centerLeft, child: Padding(padding: EdgeInsets.all(Space.s), child: CircularProgressIndicator())),
                      );
                    }
                    return _Bubble(beta: ref.read(seuilProvider), msg: _messages[i], isLast: i == _messages.length - 1, onReply: _sending ? null : _send, retry: i > 0 && _messages[i].role == 'error' && i == _messages.length - 1 && !_sending ? () => _send(_messages[i - 1].content) : null);
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
            child: context.simplified
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    HandRow(children: [Expanded(child: _field()), const SizedBox(width: Space.xs), _mic()]),
                    const SizedBox(height: Space.s),
                    PrimaryAction(icon: Icons.send_rounded, label: 'Envoyer', busy: _sending, onPressed: () => _send(_input.text)),
                  ])
                : HandRow(children: [
                    Expanded(child: _field()),
                    const SizedBox(width: Space.xs),
                    _mic(),
                    const SizedBox(width: Space.xs),
                    IconButton.filled(
                      tooltip: 'Envoyer',
                      iconSize: 26,
                      style: IconButton.styleFrom(minimumSize: Size.square(context.u.iconTap > kPrimaryTap ? context.u.iconTap : kPrimaryTap)),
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

/// Le plan dont on parle, toujours visible : aucune demande ne s'applique à un autre.
class _AboutPlan extends ConsumerWidget {
  final String planId;
  final VoidCallback onClose;
  const _AboutPlan(this.planId, {required this.onClose});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final title = ref.watch(planProvider(planId)).value?.title;
    return Container(
      key: const Key('about-plan'),
      width: double.infinity,
      color: p.primary.withValues(alpha: 0.10),
      padding: const EdgeInsets.only(left: Space.m),
      child: Row(children: [
        Icon(Icons.auto_awesome_rounded, size: 18, color: p.primary),
        const SizedBox(width: Space.s),
        Expanded(child: Text(title == null ? 'À propos de votre plan' : 'À propos de : $title', style: TextStyle(color: p.onSurface))),
        IconButton(tooltip: 'Parler d’autre chose', onPressed: onClose, icon: const Icon(Icons.close_rounded)),
      ]),
    );
  }
}

/// Accueil du Copilot : ce qu'il est en deux phrases, puis des exemples en une seule liste.
class _Welcome extends StatelessWidget {
  final ValueChanged<String> onAsk;
  final bool aboutPlan;
  const _Welcome({required this.onAsk, this.aboutPlan = false});

  @override
  Widget build(BuildContext context) {
    final u = context.u;
    final p = u.palette;
    final t = Theme.of(context).textTheme;
    final starters = aboutPlan ? _planStarters : _starters;
    final shown = u.simplified ? starters.take(3) : starters;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m), children: [
      Semantics(header: true, child: Text(aboutPlan ? 'Que voulez-vous changer ?' : 'On prépare quoi ensemble ?', style: t.headlineSmall)),
      const SizedBox(height: Space.xs),
      Text(aboutPlan ? 'Je prépare un aperçu avant et après. Votre plan ne change que si vous l’appliquez.' : 'Je suis un programme automatique et je peux me tromper. Je ne réserve rien à votre place.', style: TextStyle(color: p.muted)),
      const SizedBox(height: Space.m),
      GlassCard(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Column(children: [
          for (final (i, (icon, s)) in shown.indexed) ...[
            if (i > 0) const Divider(indent: 56, endIndent: Space.m),
            InkWell(
              onTap: () => onAsk(s),
              child: Semantics(
                button: true,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: u.primaryTap),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
                    child: Row(children: [
                      Icon(icon, size: 22, color: p.primary),
                      const SizedBox(width: Space.m),
                      Expanded(child: Text(s, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.3))),
                    ]),
                  ),
                ),
              ),
            ),
          ],
        ]),
      ),
      const SizedBox(height: Space.s),
      const MoreContent(always: true, about: 'ce que je sais faire', children: [
        Text('Je cherche des lieux et des sorties réels, j’explique le Freedom Score, je prépare des brouillons de plans et je calcule vos trajets.'),
        SizedBox(height: Space.s),
        Text('Je ne prends aucune décision médicale. Je ne lis que ce que vous autorisez dans mes réglages.'),
      ]),
    ]);
  }
}

class _HistoryDrawer extends ConsumerWidget {
  final ValueChanged<ConversationInfo> onOpen;
  final String? currentId;
  final void Function(String? id) onDeleted;
  const _HistoryDrawer({required this.onOpen, required this.currentId, required this.onDeleted});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(conversationsProvider);
    final p = context.palette;
    final fmt = DateFormat('d MMM, HH:mm', 'fr_FR');
    return Drawer(
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.all(Space.m),
            child: Semantics(header: true, child: Text('Historique', style: Theme.of(context).textTheme.titleLarge)),
          ),
          Expanded(
            child: AsyncView<List<ConversationInfo>>(
              value: list,
              onRetry: () => ref.invalidate(conversationsProvider),
              builder: (items) => items.isEmpty
                  ? Padding(padding: const EdgeInsets.all(Space.m), child: Text('Aucune conversation enregistrée.', style: TextStyle(color: p.muted)))
                  : ListView(children: [
                      for (final c in items)
                        ListTile(
                          selected: c.id == currentId,
                          minVerticalPadding: 12,
                          title: Text(c.title ?? 'Conversation'),
                          subtitle: Text(fmt.format(c.updatedAt.toLocal())),
                          onTap: () => onOpen(c),
                          trailing: IconButton(
                            tooltip: 'Supprimer « ${c.title ?? 'Conversation'} », ${fmt.format(c.updatedAt.toLocal())}',
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () async {
                              if (!await confirmAction(context, title: 'Supprimer cette conversation ?', body: '« ${c.title ?? 'Conversation'} » sera effacée définitivement.', action: 'Supprimer')) return;
                              try {
                                await ref.read(repositoryProvider).deleteConversation(c.id);
                                ref.invalidate(conversationsProvider);
                                onDeleted(c.id);
                              } catch (e) {
                                if (context.mounted) showMessage(context, ApiException.from(e).message);
                              }
                            },
                          ),
                        ),
                    ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(Space.m),
            child: OutlinedButton.icon(
              key: const Key('delete-all-conversations'),
              style: OutlinedButton.styleFrom(side: BorderSide(color: p.danger)),
              icon: Icon(Icons.delete_sweep_rounded, color: p.danger),
              label: Text('Tout effacer', style: TextStyle(color: p.danger)),
              onPressed: () async {
                if (!await confirmAction(context, title: 'Effacer tout l’historique ?', body: 'Toutes vos conversations avec le Copilot seront supprimées définitivement.', action: 'Effacer')) return;
                try {
                  await ref.read(repositoryProvider).deleteAllConversations();
                  ref.invalidate(conversationsProvider);
                  onDeleted(null);
                  if (context.mounted) showDone(context, 'Historique effacé');
                } catch (e) {
                  if (context.mounted) showMessage(context, ApiException.from(e).message);
                }
              },
            ),
          ),
        ]),
      ),
    );
  }
}

String _when(String iso, {bool allDay = false}) {
  final d = DateTime.parse(iso).toLocal();
  return DateFormat(allDay ? 'EEE d MMM' : "EEE d MMM 'à' HH:mm", 'fr_FR').format(d);
}

class _Bubble extends StatelessWidget {
  final bool beta;
  final _Msg msg;
  final bool isLast;
  final ValueChanged<String>? onReply;
  /// Message non envoyé : le renvoyer sans avoir à le retaper ou à le redicter.
  final VoidCallback? retry;
  const _Bubble({required this.beta, required this.msg, required this.isLast, required this.onReply, this.retry});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final mine = msg.role == 'user';
    final err = msg.role == 'error';
    final payload = msg.payload;
    final type = payload?['type'];
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.88),
        child: Container(
          margin: const EdgeInsets.only(bottom: Space.s),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: mine ? p.primary : (err ? p.danger.withValues(alpha: 0.12) : p.surface),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(20),
              topRight: const Radius.circular(20),
              bottomLeft: Radius.circular(mine ? 20 : 6),
              bottomRight: Radius.circular(mine ? 6 : 20),
            ),
            border: mine ? null : Border.all(color: err ? p.danger : p.outline.withValues(alpha: 0.35)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              label: mine ? 'Vous' : (err ? 'Erreur' : 'Copilot'),
              child: Text(msg.content, style: TextStyle(color: mine ? p.onPrimary : p.onSurface, height: 1.4)),
            ),
            if (retry != null)
              Padding(
                padding: const EdgeInsets.only(top: Space.s),
                child: OutlinedButton.icon(onPressed: retry, icon: const Icon(Icons.refresh_rounded), label: const Text('Renvoyer')),
              ),
            if (type == 'plan_edit') ...[
              for (final r in (payload!['rows'] as List).cast<Map>()) ...[const SizedBox(height: Space.s), BeforeAfter(label: '${r['label']}', before: '${r['before']}', after: '${r['after']}')],
              if (payload['open'] == true) ...[
                const SizedBox(height: Space.s),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.compare_arrows_rounded),
                  label: const Text('Ouvrir l’aperçu'),
                  onPressed: () => context.push('/plans/${payload['planId']}/edit'),
                ),
              ],
            ],
            if ((type == 'question' || type == 'plan_edit') && isLast) ...[
              const SizedBox(height: Space.s),
              Wrap(spacing: Space.s, runSpacing: Space.s, children: [
                for (final q in (payload!['quickReplies'] as List).cast<String>())
                  SuggestionChip(label: q, onTap: onReply == null ? () {} : () => onReply!(q)),
              ]),
            ],
            if (type == 'plan') ...[
              const SizedBox(height: Space.s),
              FilledButton.icon(
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('Ouvrir le plan'),
                onPressed: () => context.push('/plans/${payload!['planId']}'),
              ),
            ],
            if (type == 'places')
              for (final (i, pl) in (payload!['places'] as List).cast<Map>().indexed)
                _ResultTile(
                  icon: Icons.place_rounded,
                  title: '${i + 1}. ${pl['name']}',
                  subtitle: '${pl['city']}${pl['isDemo'] == true ? ' · démo' : ''}',
                  semanticsLabel: 'Voir ${pl['name']}',
                  onTap: () => context.push('/places/${pl['id']}'),
                ),
            if (type == 'events') ...[
              for (final (i, e) in (payload!['events'] as List).cast<Map>().indexed)
                _ResultTile(
                  icon: Icons.music_note_rounded,
                  title: '${i + 1}. ${e['title']}',
                  subtitle: [_when(e['startDate'] as String, allDay: e['allDay'] == true), if (e['venueName'] != null) '${e['venueName']}', if (e['city'] != null) '${e['city']}'].join(' · '),
                  onTap: () => context.push('/events/${e['id']}'),
                ),
              if ((payload['total'] as num? ?? 0) > (payload['events'] as List).length)
                TextButton(onPressed: () => context.push('/events'), child: Text('Voir les ${payload['total']} sorties')),
            ],
            if (type == 'scenarios')
              for (final s in (payload!['scenarios'] as List).cast<Map>())
                Padding(
                  padding: const EdgeInsets.only(top: Space.s),
                  child: GlassCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Scénario ${s['index']} : ${s['name']}', style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 4),
                      AccessBadge(level: s['accessLevel'] as String, compact: true),
                      if (s['departure'] != null) Text('Départ ${_hm(s['departure'] as String)}${s['homeArrival'] != null ? ' · retour ${_hm(s['homeArrival'] as String)}' : ''}'),
                      Text('${s['travel']}', style: TextStyle(color: p.muted)),
                      if (onReply != null)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(onPressed: () => onReply!('Je choisis le scénario ${s['index']}'), child: const Text('Choisir ce scénario')),
                        ),
                    ]),
                  ),
                ),
            if (type == 'score') ...[
              const SizedBox(height: Space.s),
              if (payload!['compatibilityScore'] != null)
                Semantics(
                  label: 'Freedom Score ${payload['compatibilityScore']} sur 100',
                  child: Row(children: [
                    Expanded(child: LinearProgressIndicator(value: (payload['compatibilityScore'] as num) / 100, minHeight: 10, borderRadius: BorderRadius.circular(5))),
                    const SizedBox(width: Space.s),
                    Text('${payload['compatibilityScore']}/100', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ]),
                ),
              for (final f in (payload['factors'] as List).cast<Map>().take(6))
                Padding(padding: const EdgeInsets.only(top: 4), child: Text('• ${f['label']} : ${f['explanation']}')),
              TextButton(onPressed: () => context.push('/places/${payload['placeId']}'), child: const Text('Voir la fiche')),
            ],
            if (type == 'journey' && payload!['journey'] is Map) ...[
              const SizedBox(height: Space.s),
              _JourneySummary(journey: payload['journey'] as Map),
            ],
            if (type == 'action' && payload != null && (!beta || !frozenPath('${payload['route']}')))
              TextButton(onPressed: () => context.push('${payload['route']}'), child: Text('${payload['label']}')),
            if (!beta && type == 'schedule') TextButton(onPressed: () => context.go('/calendar'), child: const Text('Ouvrir le planning')),
            // Freedom Life : créneaux proposés autour d'une envie (rien n'est ajouté sans validation).
            if (type == 'organization')
              for (final o in (payload!['proposals'] as List).cast<Map>())
                Padding(
                  padding: const EdgeInsets.only(top: Space.s),
                  child: GlassCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Créneau ${o['index']} · ${_hm(o['startAt'] as String)}–${_hm(o['endAt'] as String)}', style: Theme.of(context).textTheme.titleSmall),
                      Text(_when(o['startAt'] as String, allDay: true), style: TextStyle(color: p.muted)),
                      if (o['prepStartAt'] != o['startAt']) Text('Préparation dès ${_hm(o['prepStartAt'] as String)}'),
                      if (o['companion'] == 'available') Text('Accompagnement : ${o['companionName']} (disponibilité déclarée)'),
                      if (o['companion'] == 'unknown') const Text('Disponibilité de l’accompagnateur non renseignée'),
                      if (o['companion'] == 'none_available') const Text('Aucun accompagnateur disponible déclaré'),
                      if (onReply != null)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(onPressed: () => onReply!('le créneau ${o['index']}'), child: const Text('Préparer ce créneau')),
                        ),
                    ]),
                  ),
                ),
            if (!beta && type == 'day') TextButton(onPressed: () => context.go('/calendar'), child: const Text('Ouvrir le planning du jour')),
            if (type == 'info')
              for (final s in (payload!['sources'] as List))
                TextButton.icon(
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text((s as Map)['label'] as String),
                  onPressed: () => launchUrl(Uri.parse(s['url'] as String), mode: LaunchMode.externalApplication),
                ),
            if (!mine && !err && !msg.local)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Réponse générée avec une IA externe (consentement donné)', style: TextStyle(color: p.muted, fontSize: 12)),
              ),
          ]),
        ),
      ),
    );
  }
}

String _hm(String iso) => DateFormat('HH:mm', 'fr_FR').format(DateTime.parse(iso).toLocal());

class _ResultTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? semanticsLabel;
  final VoidCallback onTap;
  const _ResultTile({required this.icon, required this.title, required this.subtitle, required this.onTap, this.semanticsLabel});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: semanticsLabel,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Icon(icon, color: p.primary),
              const SizedBox(width: Space.s),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (subtitle.isNotEmpty) Text(subtitle, style: TextStyle(color: p.muted, fontSize: 13)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded),
            ]),
          ),
        ),
      ),
    );
  }
}

class _JourneySummary extends StatelessWidget {
  final Map journey;
  const _JourneySummary({required this.journey});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final confirmed = journey['accessibility'] == 'confirmed';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${_hm(journey['departure'] as String)} → ${_hm(journey['arrival'] as String)} · ${journey['durationMinutes']} min', style: const TextStyle(fontWeight: FontWeight.w700)),
      for (final l in (journey['legs'] as List).cast<Map>().where((l) => l['kind'] == 'ride'))
        Text('Ligne ${l['line']} : ${(l['from'] as Map)['name']} → ${(l['to'] as Map)['name']}'),
      Text(confirmed ? 'Accessibilité déclarée par la source' : 'Accessibilité du trajet non confirmée',
          style: TextStyle(color: confirmed ? p.verified : p.unknown, fontWeight: FontWeight.w700)),
    ]);
  }
}

/// Exposé pour les tests.
typedef AssistantMessage = ChatMessage;
