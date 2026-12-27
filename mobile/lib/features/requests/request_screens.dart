import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../core/api/requests.dart';
import '../../core/api/trips.dart' show dayKey, dayOf, dayTitle;
import '../../core/notifications/reminders.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart' show syncReminders;
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../profile/needs_consent.dart';
import '../rooms/room_sheets.dart' show SheetSaveBar, SheetSaving, TextSheet;
import '../together/chat_pane.dart' show newTogetherClientId;

final requestsProvider = FutureProvider.autoDispose<List<RequestBrief>>((ref) => ref.watch(repositoryProvider).requests());
final requestProvider = FutureProvider.autoDispose.family<RequestFile, String>((ref, id) => ref.watch(repositoryProvider).request(id));

/// Icône et couleur d'un état. Le mot du serveur est toujours écrit à côté.
(IconData, Color) requestLook(String state, Palette p) => switch (state) {
      'confirmed' => (Icons.check_circle_rounded, p.verified),
      'refused' => (Icons.block_rounded, p.danger),
      'cancelled' => (Icons.cancel_rounded, p.muted),
      'sent' => (Icons.outgoing_mail, p.muted),
      'waiting' || 'partial' => (Icons.hourglass_bottom_rounded, p.declared),
      'check' || 'expired' => (Icons.report_rounded, p.declared),
      _ => (Icons.edit_note_rounded, p.unknown),
    };

class RequestState extends StatelessWidget {
  final String state, text;
  const RequestState(this.state, this.text, {super.key});
  @override
  Widget build(BuildContext context) {
    final (icon, color) = requestLook(state, context.palette);
    return Row(children: [Icon(icon, size: 20, color: color), const SizedBox(width: Space.s), Expanded(child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w700)))]);
  }
}

const requestKinds = [('concert', 'Concert ou spectacle', Icons.theater_comedy_rounded), ('train', 'Train', Icons.train_rounded), ('transport', 'Transport adapté', Icons.airport_shuttle_rounded), ('lodging', 'Hébergement', Icons.bed_rounded), ('other', 'Autre demande', Icons.support_agent_rounded)];

/// Toutes les demandes, ou celles d'un plan ou d'une étape de voyage.
class RequestsScreen extends ConsumerWidget {
  /// planId, tripId, itemId, title, date, backDate, kind : repris dans une nouvelle demande.
  final Map<String, String> from;
  const RequestsScreen({super.key, this.from = const {}});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes demandes')),
      bottomNavigationBar: BottomActionBar(children: [PrimaryAction(key: const Key('request-new'), label: 'Suivre une demande', icon: Icons.add_rounded, onPressed: () => context.push(Uri(path: '/requests/new', queryParameters: from.isEmpty ? null : from).toString()))]),
      body: AsyncView<List<RequestBrief>>(
        value: ref.watch(requestsProvider),
        onRetry: () => ref.invalidate(requestsProvider),
        builder: (all) {
          final items = all.where((r) => (from['planId'] == null || r.planId == from['planId']) && (from['itemId'] == null || r.itemId == from['itemId'])).toList();
          Widget card(RequestBrief r) => Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: GlassCard(
                  key: Key('request-${r.id}'),
                  onTap: () => context.push('/requests/${r.id}'),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(r.title, style: Theme.of(context).textTheme.titleMedium),
                        Text([r.kindText, ?r.dateText].join(', '), style: TextStyle(color: p.muted)),
                        const SizedBox(height: Space.xs),
                        RequestState(r.state, '${r.stateText} (${r.confirmed} sur ${r.total})'),
                        if (r.moved) const Text('La date de votre sortie a changé.'),
                        if (r.followUpDue) const Text('Relance prévue : c’est le moment.', style: TextStyle(fontWeight: FontWeight.w700)),
                      ]),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ]),
                ),
              );
          final past = items.where((r) => r.past).toList();
          return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            if (items.isEmpty) const EmptyState(icon: Icons.support_agent_rounded, title: 'Aucune demande suivie', body: 'Suivez séparément le billet, la place PMR, l’accompagnateur, l’aller et le retour. L’app n’envoie rien à votre place.'),
            for (final r in items.where((r) => !r.past)) card(r),
            if (past.isNotEmpty) ...[const SectionHeader('Date passée'), for (final r in past) card(r)],
          ]);
        },
      ),
    );
  }
}

class NewRequestScreen extends ConsumerStatefulWidget {
  final Map<String, String> from;
  const NewRequestScreen({super.key, this.from = const {}});
  @override
  ConsumerState<NewRequestScreen> createState() => _NewRequestScreenState();
}

class _NewRequestScreenState extends ConsumerState<NewRequestScreen> {
  final _clientId = newTogetherClientId();
  late final _title = TextEditingController(text: widget.from['title']);
  final _provider = TextEditingController();
  late String? _kind = widget.from['kind'], _date = widget.from['date'], _back = widget.from['backDate'];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _provider.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_kind == null) return setState(() => _error = 'Choisissez le type de demande.');
    if (_title.text.trim().isEmpty) return setState(() => _error = 'Donnez un nom à cette demande.');
    setState(() => _error = null);
    // Demander une assistance révèle un besoin : même accord qu'ailleurs.
    if (!await ensureNeedsConsent(context, ref) || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await ref.read(repositoryProvider).createRequest({
        'clientId': _clientId, 'title': _title.text.trim(), 'kind': _kind, 'provider': _provider.text.trim(), 'date': _date, 'backDate': _date == null ? null : _back,
        for (final k in ['planId', 'tripId', 'itemId']) k: widget.from[k],
      });
      if (!mounted) return;
      ref.invalidate(requestsProvider);
      context.pushReplacement('/requests/${r.id}');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = ApiException.from(e).message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const BarTitle('Suivre une demande')),
        bottomNavigationBar: BottomActionBar(children: [
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!, key: const Key('request-error'), style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600))),
          PrimaryAction(key: const Key('request-create'), label: 'Créer ce suivi', busy: _busy, onPressed: _create),
        ]),
        body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          Semantics(header: true, child: Text('Type de demande', style: Theme.of(context).textTheme.titleMedium)),
          const SizedBox(height: Space.xs),
          for (final (k, label, icon) in requestKinds)
            MergeSemantics(
              child: Semantics(
                selected: _kind == k,
                child: ListTile(key: Key('kind-$k'), contentPadding: EdgeInsets.zero, leading: Icon(icon, color: context.palette.primary), title: Text(label), trailing: Icon(_kind == k ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded), onTap: () => setState(() => _kind = k)),
              ),
            ),
          const SizedBox(height: Space.m),
          TextField(key: const Key('request-title'), controller: _title, maxLength: 120, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Nom', hintText: 'Concert du 12 mars')),
          TextField(key: const Key('request-provider'), controller: _provider, maxLength: 120, decoration: const InputDecoration(labelText: 'Destinataire', helperText: 'Facultatif : à qui faites-vous la demande ?', helperMaxLines: 8)),
          _Dates(date: _date, back: _back, onChanged: (d, b) => setState(() {
                _date = d;
                _back = b;
              })),
          const SizedBox(height: Space.m),
          Text('Ce suivi est privé. L’app n’envoie rien : vous gardez la main sur chaque message.', style: TextStyle(color: context.palette.muted)),
        ]),
      );
}

/// Aller et retour facultatifs ; effaçables sans repasser par le calendrier.
class _Dates extends StatelessWidget {
  final String? date, back;
  final void Function(String? date, String? back) onChanged;
  const _Dates({required this.date, required this.back, required this.onChanged});
  Future<void> _pick(BuildContext context, {required bool isBack}) async {
    final now = DateTime.now();
    final first = isBack ? dayOf(date!) : now.subtract(const Duration(days: 30));
    final last = now.add(const Duration(days: 800));
    final wish = dayOf((isBack ? back ?? date : date) ?? dayKey(now));
    final d = await showDatePicker(context: context, initialDate: wish.isBefore(first) ? first : wish, firstDate: first, lastDate: last.isBefore(wish) ? wish : last, helpText: isBack ? 'Jour du retour' : 'Jour de la demande');
    if (d == null) return;
    final k = dayKey(d);
    isBack ? onChanged(date, k) : onChanged(k, back != null && back!.compareTo(k) < 0 ? null : back);
  }

  @override
  Widget build(BuildContext context) => GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AnswerRow(key: const Key('request-date'), icon: Icons.event_rounded, label: 'Jour', value: date == null ? 'Pas encore connu' : dayTitle(date!), onTap: () => _pick(context, isBack: false)),
          if (date != null) AnswerRow(key: const Key('request-back'), icon: Icons.keyboard_return_rounded, label: 'Retour un autre jour', value: back == null ? 'Non' : dayTitle(back!), onTap: () => _pick(context, isBack: true)),
          if (back != null) Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => onChanged(date, null), child: const Text('Enlever le retour'))),
        ]),
      );
}

class RequestScreen extends ConsumerStatefulWidget {
  final String id;
  const RequestScreen({super.key, required this.id});
  @override
  ConsumerState<RequestScreen> createState() => _RequestScreenState();
}

class _RequestScreenState extends ConsumerState<RequestScreen> {
  bool _busy = false;
  final _message = TextEditingController();
  String? _filled;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<String?> _save(RequestFile r, Json change, [String? done]) async {
    if (_busy) return 'Un enregistrement est en cours.';
    setState(() => _busy = true);
    try {
      final repo = ref.read(repositoryProvider), scheduler = ref.read(reminderSchedulerProvider);
      await repo.changeRequest(r.id, r.version, change);
      if (change['op'] == 'followUp') unawaited(syncReminders(repo, scheduler));
      if (!mounted) return null;
      ref.invalidate(requestProvider(r.id));
      ref.invalidate(requestsProvider);
      await ref.read(requestProvider(r.id).future);
      if (mounted && done != null) showDone(context, done);
      return null;
    } catch (e) {
      final err = ApiException.from(e);
      if (mounted && (err.code == 'request_changed' || err.code.endsWith('_gone'))) ref.invalidate(requestProvider(r.id));
      return err.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _do(RequestFile r, Json change, [String? done]) async {
    final error = await _save(r, change, done);
    if (error != null && mounted) showMessage(context, error);
  }

  Future<void> _more(RequestFile r) async {
    final c = await showActionSheet<String>(context, title: 'Cette demande', actions: const [
      (Icons.edit_rounded, 'Nom, service et référence', null, 'edit'),
      (Icons.event_rounded, 'Changer la date', 'Les réponses déjà reçues seront à relire', 'dates'),
      (Icons.playlist_add_rounded, 'Ajouter un point à suivre', 'Accompagnateur, autre trajet…', 'segment'),
      (Icons.delete_rounded, 'Supprimer ce suivi', null, 'delete'),
    ]);
    if (c == null || !mounted) return;
    switch (c) {
      case 'edit':
        await showAppSheet<void>(context, title: 'Nom, service et référence', form: true, builder: (_) => _EditSheet(r, onSave: (v) => _save(r, {'op': 'edit', ...v})));
      case 'dates':
        await showAppSheet<void>(context, title: 'Changer la date', form: true, builder: (_) => _DatesSheet(r, onSave: (v) => _save(r, {'op': 'dates', ...v})));
      case 'segment':
        final key = await showActionSheet<String>(context, title: 'Que voulez-vous suivre ?', actions: [for (final a in r.addable) (Icons.add_rounded, a.label, null, a.key), (Icons.edit_rounded, 'Autre chose', 'Avec vos mots', '')]);
        if (key == null || !mounted) return;
        if (key.isNotEmpty) return _do(r, {'op': 'addSegment', 'key': key});
        final name = await showAppSheet<String>(context, title: 'Autre point à suivre', form: true, builder: (_) => const TextSheet(label: 'Nom', action: 'Ajouter', max: 60));
        if (name != null && mounted) await _do(r, {'op': 'addSegment', 'label': name});
      case 'delete':
        if (!await confirmAction(context, title: 'Supprimer ce suivi ?', body: 'Les messages gardés et les réponses notées seront effacés. Cela n’annule rien auprès du service.', action: 'Supprimer') || !mounted) return;
        try {
          final repo = ref.read(repositoryProvider), scheduler = ref.read(reminderSchedulerProvider);
          await repo.deleteRequest(r.id);
          unawaited(syncReminders(repo, scheduler));
          if (!mounted) return;
          ref.invalidate(requestsProvider);
          showDone(context, 'Suivi supprimé');
          context.canPop() ? context.pop() : context.go('/requests');
        } catch (e) {
          if (mounted) showMessage(context, ApiException.from(e).message);
        }
    }
  }

  Future<void> _followUp(RequestFile r) async {
    final now = DateTime.now(), first = DateTime(now.year, now.month, now.day);
    final set = r.followUpOn == null ? null : dayOf(r.followUpOn!);
    final d = await showDatePicker(context: context, initialDate: set == null || set.isBefore(first) ? first.add(const Duration(days: 3)) : set, firstDate: first, lastDate: first.add(const Duration(days: 365)), helpText: 'Jour de la relance');
    if (d == null || !mounted) return;
    await ref.read(reminderSchedulerProvider).ensurePermission();
    if (mounted) await _do(r, {'op': 'followUp', 'on': dayKey(d)}, 'Relance notée');
  }

  Future<void> _open(RequestFile r) async {
    final c = r.channel!;
    final uri = switch (c.type) {
      'phone' => Uri(scheme: 'tel', path: c.value.replaceAll(RegExp(r'[^+\d]'), '')),
      // Uri(queryParameters:) écrirait les espaces en « + », que les messageries affichent tels quels.
      'email' => Uri.parse('mailto:${Uri.encodeComponent(c.value)}?subject=${Uri.encodeComponent(r.message?.subject ?? r.title)}&body=${Uri.encodeComponent(_message.text)}'),
      _ => Uri.parse(c.value),
    };
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) showMessage(context, 'Aucune application ne peut ouvrir ce contact.');
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(requestProvider(widget.id));
    final r = v.value;
    return Scaffold(
      appBar: AppBar(title: BarTitle(r?.title ?? 'Demande'), actions: [if (r != null) IconButton(key: const Key('request-more'), tooltip: 'Options de la demande', icon: const Icon(Icons.more_vert_rounded), onPressed: () => _more(r))]),
      bottomNavigationBar: r == null
          ? null
          : BottomActionBar(children: [
              PrimaryAction(key: const Key('request-reply'), label: 'J’ai reçu une réponse', icon: Icons.mark_email_read_rounded, onPressed: _busy ? null : () => context.push('/requests/${r.id}/reply')),
              if (r.segments.any((s) => s.stored == 'draft')) OutlinedButton(key: const Key('request-sent'), onPressed: _busy ? null : () => _do(r, {'op': 'sent'}, 'Envoi noté'), child: const Text('J’ai envoyé la demande')),
            ]),
      body: AsyncView<RequestFile>(value: v, onRetry: () => ref.invalidate(requestProvider(widget.id)), builder: _body),
    );
  }

  Widget _body(RequestFile r) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    if (_filled != r.message?.text) {
      final untouched = _message.text == (_filled ?? '');
      _filled = r.message?.text;
      if (untouched) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _message.text = r.message?.text ?? '';
        });
      }
    }
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      GlassCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DefaultTextStyle.merge(style: t.titleMedium, child: RequestState(r.state, r.stateText)),
          const SizedBox(height: Space.xs),
          Text('${plural(r.confirmed, 'point confirmé', 'points confirmés')} sur ${r.total}'),
          Text([r.kindText, ?r.provider, ?r.dateText].join(', '), style: TextStyle(color: p.muted)),
          if (r.ref != null) SelectableText('Référence : ${r.ref}'),
        ]),
      ),
      if (r.moved case final m?) ...[
        const SizedBox(height: Space.s),
        GlassCard(
          tint: p.declared.withValues(alpha: 0.12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Votre sortie est maintenant le ${m.text}', style: t.titleMedium),
            const Text('Cette demande porte encore sur l’ancienne date.'),
            const SizedBox(height: Space.s),
            OutlinedButton(key: const Key('request-moved'), onPressed: _busy ? null : () => _do(r, {'op': 'dates', 'date': m.date, 'backDate': m.backDate}), child: const Text('Passer à la nouvelle date')),
          ]),
        ),
      ],
      const SectionHeader('Point par point'),
      GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (n, s) in r.segments.indexed) ...[
            if (n > 0) const Divider(height: 1),
            ListRow(
              key: Key('segment-${s.key}'),
              onTap: _busy ? null : () => showAppSheet<void>(context, title: s.label, form: true, builder: (_) => _SegmentSheet(requestId: r.id, segmentId: s.id, save: _save)),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                    RequestState(s.state, s.stateText),
                    if (s.why != null) Text(s.why!),
                    if (s.detail != null) Text(s.detail!),
                    if (s.sourceText != null) Text([s.sourceText!, if (s.onText != null) 'le ${s.onText}'].join(', '), style: TextStyle(color: p.muted)),
                  ]),
                ),
                Icon(Icons.edit_rounded, size: 20, color: p.muted),
              ]),
            ),
          ],
        ]),
      ),
      if (r.message != null) ...[
        SectionHeader(r.message!.kind == 'first' ? 'Faire la demande' : 'Relancer'),
        TextField(key: const Key('request-message'), controller: _message, minLines: 5, maxLines: null, decoration: const InputDecoration(labelText: 'Texte à relire', helperText: 'Modifiable. Ouvrir votre messagerie ne marque rien comme envoyé.', helperMaxLines: 8, alignLabelWithHint: true)),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(
          key: const Key('request-copy'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: _message.text));
            if (mounted) showMessage(context, 'Texte copié. Rien n’a été envoyé.');
          },
          icon: const Icon(Icons.copy_rounded), label: const Text('Copier le texte'),
        ),
        const SizedBox(height: Space.s),
      ],
      if (r.message == null) const SectionHeader('Contact'),
      if (r.channel case final c?)
        Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          OutlinedButton.icon(key: const Key('request-open'), onPressed: () => _open(r), icon: Icon(switch (c.type) { 'phone' => Icons.phone_rounded, 'email' => Icons.mail_rounded, _ => Icons.open_in_new_rounded }), label: Text(switch (c.type) { 'phone' => 'Appeler ${c.value}', 'email' => 'Écrire à ${c.value}', _ => 'Ouvrir ${Uri.parse(c.value).host}' })),
          TextButton(onPressed: _busy ? null : () => _channel(r), child: const Text('Changer le contact')),
        ])
      else
        OutlinedButton.icon(key: const Key('request-channel'), onPressed: _busy ? null : () => _channel(r), icon: const Icon(Icons.contact_phone_rounded), label: const Text('Ajouter le contact officiel')),
      const SectionHeader('Relance'),
      AnswerRow(key: const Key('request-follow-up'), icon: Icons.notifications_rounded, label: r.followUpDue ? 'Relance prévue : c’est le moment' : 'Me rappeler de relancer', value: r.followUpText == null ? 'Pas de rappel' : 'Le ${r.followUpText}, à 10 h', onTap: _busy ? null : () => _followUp(r)),
      if (r.followUpOn != null) Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _busy ? null : () => _do(r, {'op': 'followUp', 'on': null}), child: const Text('Enlever le rappel'))),
      if (r.replies.isNotEmpty) ...[
        SectionHeader('Messages gardés (${r.replies.length})'),
        for (final m in r.replies)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: GlassCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Message du ${m.onText}', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(m.used.isEmpty ? 'Ne justifie aucun point.' : 'Justifie : ${m.used.join(', ')}.', style: TextStyle(color: p.muted)),
                MoreContent(always: true, about: 'texte du message du ${m.onText}', children: [HighlightedText(m.text, [for (final s in r.segments) ?s.quote])]),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () async {
                          final body = m.used.isEmpty ? 'Son texte sera effacé.' : 'Son texte sera effacé. À revérifier ensuite : ${m.used.join(', ')}.';
                          if (await confirmAction(context, title: 'Retirer ce message ?', body: body, action: 'Retirer') && mounted) await _do(r, {'op': 'removeReply', 'replyId': m.id});
                        },
                  child: Text('Retirer ce message', semanticsLabel: 'Retirer le message du ${m.onText}'),
                ),
              ]),
            ),
          ),
      ],
      if (r.log.isNotEmpty) MoreContent(always: true, about: 'historique', children: [for (final l in r.log) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Text(l))]),
      const SizedBox(height: Space.m),
      Text(r.note, style: TextStyle(color: p.muted)),
    ]);
  }

  Future<void> _channel(RequestFile r) => showAppSheet<void>(context, title: 'Contact officiel', form: true, builder: (_) => _ChannelSheet(r.channel, onSave: (v) => _save(r, {'op': 'channel', 'channel': v})));
}

/// Texte brut : aucun lien n'est actif, les passages retenus sont surlignés et annoncés entre guillemets.
class HighlightedText extends StatelessWidget {
  final String text;
  final List<String> quotes;
  const HighlightedText(this.text, this.quotes, {super.key});
  @override
  Widget build(BuildContext context) {
    final marks = [for (final q in quotes) if (text.contains(q)) (text.indexOf(q), text.indexOf(q) + q.length)]..sort((a, b) => a.$1.compareTo(b.$1));
    final spans = <TextSpan>[];
    var at = 0;
    for (final (a, b) in marks) {
      if (b <= at) continue;
      final from = a < at ? at : a;
      spans
        ..add(TextSpan(text: text.substring(at, from)))
        ..add(TextSpan(text: text.substring(from, b), style: TextStyle(fontWeight: FontWeight.w700, backgroundColor: context.palette.primary.withValues(alpha: 0.16), decoration: TextDecoration.underline)));
      at = b;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return Text.rich(TextSpan(children: spans));
  }
}

class _EditSheet extends StatefulWidget {
  final RequestFile r;
  final Future<String?> Function(Json) onSave;
  const _EditSheet(this.r, {required this.onSave});
  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> with SheetSaving {
  late final _title = TextEditingController(text: widget.r.title), _provider = TextEditingController(text: widget.r.provider), _ref = TextEditingController(text: widget.r.ref);
  @override
  void dispose() {
    for (final c in [_title, _provider, _ref]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: _title, maxLength: 120, decoration: const InputDecoration(labelText: 'Nom')),
        TextField(controller: _provider, maxLength: 120, decoration: const InputDecoration(labelText: 'Service')),
        TextField(key: const Key('request-ref'), controller: _ref, maxLength: 40, decoration: const InputDecoration(labelText: 'Référence')),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () {
          if (_title.text.trim().isEmpty) return setState(() => error = 'Donnez un nom à cette demande.');
          run(() => widget.onSave({'title': _title.text.trim(), 'provider': _provider.text.trim(), 'ref': _ref.text.trim()}));
        }),
      ]);
}

class _DatesSheet extends StatefulWidget {
  final RequestFile r;
  final Future<String?> Function(Json) onSave;
  const _DatesSheet(this.r, {required this.onSave});
  @override
  State<_DatesSheet> createState() => _DatesSheetState();
}

class _DatesSheetState extends State<_DatesSheet> with SheetSaving {
  late String? _date = widget.r.date, _back = widget.r.backDate;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Les réponses déjà notées restent visibles, avec la mention « à revérifier » : elles portaient sur l’ancienne date.'),
        const SizedBox(height: Space.m),
        _Dates(date: _date, back: _back, onChanged: (d, b) => setState(() {
                _date = d;
                _back = b;
              })),
        SheetSaveBar(error: error, busy: busy, label: 'Garder cette date', onSave: () => run(() => widget.onSave({'date': _date, 'backDate': _back}))),
      ]);
}

class _ChannelSheet extends StatefulWidget {
  final RequestChannel? channel;
  final Future<String?> Function(Json?) onSave;
  const _ChannelSheet(this.channel, {required this.onSave});
  @override
  State<_ChannelSheet> createState() => _ChannelSheetState();
}

class _ChannelSheetState extends State<_ChannelSheet> with SheetSaving {
  late String _type = widget.channel?.type ?? 'phone';
  late final _value = TextEditingController(text: widget.channel?.value);
  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  bool get _ok => switch (_type) {
        'phone' => RegExp(r'^\+?[\d .()-]{4,25}$').hasMatch(_value.text.trim()),
        'email' => RegExp(r'^\S+@\S+\.\S+$').hasMatch(_value.text.trim()),
        _ => _value.text.trim().startsWith('https://') && _value.text.trim().length > 11,
      };

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Prenez-le sur le site officiel ou sur votre billet, pas dans un message reçu.'),
        const SizedBox(height: Space.m),
        SegmentChoice<String>(options: const [('phone', 'Téléphone'), ('email', 'E-mail'), ('web', 'Site')], selected: _type, onChanged: (v) => setState(() => _type = v)),
        const SizedBox(height: Space.m),
        TextField(key: const Key('channel-value'), controller: _value, keyboardType: switch (_type) { 'phone' => TextInputType.phone, 'email' => TextInputType.emailAddress, _ => TextInputType.url }, autocorrect: false, decoration: InputDecoration(labelText: switch (_type) { 'phone' => 'Numéro', 'email' => 'Adresse e-mail', _ => 'Adresse du site, avec https://' })),
        SheetSaveBar(error: error, busy: busy, label: 'Garder ce contact', onSave: () {
          if (!_ok) return setState(() => error = switch (_type) { 'phone' => 'Vérifiez ce numéro.', 'email' => 'Vérifiez cette adresse e-mail.', _ => 'L’adresse doit commencer par https://.' });
          run(() => widget.onSave({'type': _type, 'value': _value.text.trim()}));
        }),
        if (widget.channel != null) TextButton(onPressed: busy ? null : () => run(() => widget.onSave(null)), child: const Text('Enlever ce contact')),
      ]);
}

const _states = [('draft', 'À demander'), ('sent', 'Demande envoyée'), ('waiting', 'En attente'), ('confirmed', 'Confirmé'), ('refused', 'Refusé'), ('cancelled', 'Annulé')];

class _SegmentSheet extends ConsumerStatefulWidget {
  final String requestId, segmentId;
  final Future<String?> Function(RequestFile r, Json change, [String? done]) save;
  const _SegmentSheet({required this.requestId, required this.segmentId, required this.save});
  @override
  ConsumerState<_SegmentSheet> createState() => _SegmentSheetState();
}

class _SegmentSheetState extends ConsumerState<_SegmentSheet> with SheetSaving {
  final _detail = TextEditingController();
  String? _state, _expires;
  @override
  void initState() {
    super.initState();
    final s = ref.read(requestProvider(widget.requestId)).value?.segment(widget.segmentId);
    _state = s?.stored;
    _expires = s?.expiresOn;
    _detail.text = s?.detail ?? '';
  }

  @override
  void dispose() {
    _detail.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = ref.watch(requestProvider(widget.requestId)).value;
    final s = r?.segment(widget.segmentId);
    if (r == null || s == null) return const Text('Ce point n’existe plus.');
    final p = context.palette;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (s.why != null) ...[
        Text(s.why!, style: TextStyle(color: p.declared, fontWeight: FontWeight.w700)),
        // Une dépendance rompue se règle sur l'autre point, pas ici.
        if (s.state == 'check' && !s.why!.startsWith('Dépend')) ...[
          const SizedBox(height: Space.s),
          OutlinedButton.icon(key: const Key('segment-keep'), onPressed: busy ? null : () => run(() => widget.save(r, {'op': 'keep', 'segmentId': s.id})), icon: const Icon(Icons.done_rounded), label: const Text('Oui, toujours valable')),
        ],
        const SizedBox(height: Space.m),
      ],
      if (s.quote != null) ...[Text('Passage du message : « ${s.quote} »'), const SizedBox(height: Space.m)],
      Semantics(header: true, child: Text('Où en est ce point ?', style: Theme.of(context).textTheme.titleMedium)),
      const SizedBox(height: Space.xs),
      Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
        for (final (k, label) in _states) ChoiceChip(key: Key('state-$k'), label: Text(label), selected: _state == k, labelStyle: TextStyle(color: _state == k ? p.onPrimary : p.onSurface), onSelected: (_) => setState(() => _state = k)),
      ]),
      const SizedBox(height: Space.m),
      TextField(key: const Key('segment-detail'), controller: _detail, maxLength: 400, minLines: 1, maxLines: 5, decoration: const InputDecoration(labelText: 'Précision : lieu, heure, numéro')),
      if (_state == 'confirmed') ...[
        AnswerRow(
          icon: Icons.event_busy_rounded, label: 'Valable jusqu’au', value: _expires == null ? 'Pas de limite connue' : dayTitle(_expires!),
          onTap: () async {
            final now = DateTime.now();
            final wish = _expires == null ? now : dayOf(_expires!);
            final d = await showDatePicker(context: context, initialDate: wish, firstDate: now.subtract(const Duration(days: 730)), lastDate: now.add(const Duration(days: 1500)), helpText: 'Dernier jour de validité');
            if (d != null && mounted) setState(() => _expires = dayKey(d));
          },
        ),
        if (_expires != null) Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setState(() => _expires = null), child: const Text('Enlever cette limite'))),
      ],
      SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () => run(() => widget.save(r, {'op': 'set', 'segmentId': s.id, 'state': _state, 'detail': _detail.text.trim(), 'expiresOn': _state == 'confirmed' ? _expires : null}))),
      if (r.segments.length > 1) TextButton.icon(style: TextButton.styleFrom(foregroundColor: p.danger), onPressed: busy ? null : () => run(() => widget.save(r, {'op': 'removeSegment', 'segmentId': s.id})), icon: const Icon(Icons.delete_rounded), label: const Text('Ne plus suivre ce point')),
    ]);
  }
}
