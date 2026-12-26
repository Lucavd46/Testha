import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'chat_pane.dart' show newTogetherClientId;
import 'outing_form.dart';
import 'widgets.dart';

const _kinds = {
  'ACTIVITY': (label: 'Activité', question: 'Que faisons-nous ?', icon: Icons.local_activity_rounded),
  'PLACE': (label: 'Lieu', question: 'Où allons-nous ?', icon: Icons.place_rounded),
  'DATE': (label: 'Date', question: 'Quand sortons-nous ?', icon: Icons.event_rounded),
};

String pollOptionLabel(TogetherPollOption o) => o.startAt != null ? togetherDate(o.startAt!) : o.label;

/// Sondages d'un groupe : on touche une ligne pour voter ou retirer son vote. Seuls les totaux sont montrés.
class PollList extends StatelessWidget {
  final List<TogetherPoll> polls;
  final bool busy;
  final bool canPropose;
  final void Function(TogetherPoll poll, List<String> optionIds) onVote;
  final ValueChanged<TogetherPoll> onClose;
  final ValueChanged<TogetherPoll> onDelete;
  final ValueChanged<OutingDraft> onPlan;
  const PollList({super.key, required this.polls, required this.busy, required this.canPropose, required this.onVote, required this.onClose, required this.onDelete, required this.onPlan});

  void _tap(TogetherPoll poll, TogetherPollOption option) {
    final mine = {for (final o in poll.options) if (o.mine) o.id};
    if (option.mine) {
      mine.remove(option.id);
    } else {
      if (!poll.multiple) mine.clear();
      mine.add(option.id);
    }
    onVote(poll, mine.toList());
  }

  Widget _option(BuildContext context, TogetherPoll poll, TogetherPollOption o) {
    final p = context.palette;
    final share = poll.voters == 0 ? 0.0 : o.votes / poll.voters;
    final icon = poll.multiple
        ? (o.mine ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded)
        : (o.mine ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded);
    final votes = '${o.votes} vote${o.votes > 1 ? 's' : ''}';
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      // Fusion plutôt qu'exclusion : l'InkWell garde ainsi son focus pour le clavier et le contacteur.
      child: MergeSemantics(child: Semantics(
        button: true, enabled: !poll.closed && !busy, checked: o.mine,
        label: '${pollOptionLabel(o)}, $votes', hint: poll.closed ? null : (o.mine ? 'Retirer mon vote' : 'Voter'),
        child: Material(
          color: o.mine ? Color.alphaBlend(p.primary.withValues(alpha: 0.12), p.surface) : p.surfaceHigh,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.button), side: BorderSide(color: o.mine ? p.primary : p.outline, width: o.mine ? 2 : 1)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: poll.closed || busy ? null : () => _tap(poll, o),
            child: ExcludeSemantics(child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kPrimaryTap),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [
                    Icon(icon, color: o.mine ? p.primary : p.muted),
                    const SizedBox(width: Space.s),
                    Expanded(child: Text(pollOptionLabel(o), style: const TextStyle(fontWeight: FontWeight.w600))),
                    const SizedBox(width: Space.s),
                    Text('${o.votes}', style: TextStyle(color: p.onSurface, fontWeight: FontWeight.w800)),
                  ]),
                  if (o.place != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: PlaceBrief(o.place)),
                  const SizedBox(height: Space.s),
                  ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: share, minHeight: 6, color: p.accent, backgroundColor: p.outline.withValues(alpha: 0.3))),
                ]),
              ),
            )),
          ),
        ),
      )),
    );
  }

  OutingDraft _draft(TogetherPollOption o, String kind) => switch (kind) {
    'DATE' => OutingDraft(startAt: o.startAt),
    'PLACE' => OutingDraft(location: o.label, place: o.place),
    _ => OutingDraft(title: o.label),
  };

  Widget _poll(BuildContext context, TogetherPoll poll) {
    final p = context.palette;
    final best = poll.options.fold(0, (m, o) => o.votes > m ? o.votes : m);
    final winners = [for (final o in poll.options) if (best > 0 && o.votes == best) o];
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(_kinds[poll.kind]?.icon ?? Icons.how_to_vote_rounded, color: p.primary),
          const SizedBox(width: Space.s),
          Expanded(child: Semantics(header: true, child: Text(poll.title, style: Theme.of(context).textTheme.titleLarge))),
        ]),
        Text(poll.closed ? 'Sondage terminé' : poll.multiple ? 'Plusieurs choix possibles' : 'Un seul choix', style: TextStyle(color: p.muted)),
        for (final o in poll.options) _option(context, poll, o),
        const SizedBox(height: Space.s),
        Text('${poll.voters} participant${poll.voters > 1 ? 's' : ''}. Seuls les totaux sont visibles, jamais qui a voté quoi.', style: TextStyle(color: p.muted)),
        if (poll.closed && canPropose)
          for (final w in winners.take(3)) Padding(
            padding: const EdgeInsets.only(top: Space.s),
            child: FilledButton.icon(onPressed: busy ? null : () => onPlan(_draft(w, poll.kind)), icon: const Icon(Icons.celebration_rounded), label: Text('Créer la sortie : ${pollOptionLabel(w)}')),
          ),
        if (poll.canManage) ...[
          if (!poll.closed) Padding(padding: const EdgeInsets.only(top: Space.s), child: OutlinedButton(onPressed: busy ? null : () => onClose(poll), child: actionLabel('Terminer le sondage', poll.title))),
          TextButton(onPressed: busy ? null : () => onDelete(poll), child: actionLabel('Supprimer le sondage', poll.title)),
        ],
      ])),
    );
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    if (polls.isEmpty) const EmptyState(icon: Icons.how_to_vote_outlined, title: 'Aucun sondage', body: 'Décidez ensemble d’une activité, d’un lieu ou d’une date.'),
    for (final poll in polls) _poll(context, poll),
  ]);
}

typedef _Option = ({String label, DateTime? startAt, TogetherPlace? place});

/// Première proposition reprise d'une idée. Le sondage reste à compléter puis à envoyer.
class PollDraft {
  final String kind; // ACTIVITY | PLACE
  final String label;
  final TogetherPlace? place;
  const PollDraft({required this.kind, required this.label, this.place});
}

class TogetherPollFormScreen extends ConsumerStatefulWidget {
  final String groupId;
  final PollDraft? draft;
  const TogetherPollFormScreen({super.key, required this.groupId, this.draft});
  @override
  ConsumerState<TogetherPollFormScreen> createState() => _TogetherPollFormState();
}

class _TogetherPollFormState extends ConsumerState<TogetherPollFormScreen> {
  static const _ideas = ['Concert', 'Cinéma', 'Restaurant', 'Café', 'Musée', 'Match', 'Promenade', 'Jeux de société'];
  late String _kind = widget.draft?.kind ?? 'ACTIVITY';
  late final _title = TextEditingController(text: _kinds[_kind]!.question);
  final _text = TextEditingController();
  late final List<_Option> _options = [if (widget.draft != null) (label: widget.draft!.label, startAt: null, place: widget.draft!.place)];
  bool _multiple = true;
  bool _busy = false;
  String? _clientId;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  void _edit(VoidCallback change) => setState(() {
    change();
    _clientId = null;
    _error = null;
  });

  void _setKind(String kind) => _edit(() {
    // La question proposée suit le type choisi, sauf si la personne l'a réécrite.
    if (_title.text.trim() == _kinds[_kind]!.question || _title.text.trim().isEmpty) _title.text = _kinds[kind]!.question;
    _kind = kind;
    _options.clear();
    _text.clear();
  });

  void _add(_Option o) {
    final text = o.label.toLowerCase();
    if (_options.length >= 8) return setState(() => _error = 'Huit propositions au plus.');
    if (_options.any((x) => o.startAt != null ? x.startAt == o.startAt : x.label.toLowerCase() == text)) return setState(() => _error = 'Cette proposition existe déjà.');
    _edit(() => _options.add(o));
  }

  void _addText() {
    final label = _text.text.trim();
    if (label.isEmpty) return;
    _add((label: label, startAt: null, place: null));
    if (_error == null) _text.clear();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    ApiException? failure;
    try {
      await ref.read(repositoryProvider).createTogetherPoll(widget.groupId, _clientId ??= newTogetherClientId(), _kind, _title.text.trim(), _multiple,
          [for (final o in _options) (label: o.label, startAt: o.startAt, placeId: o.place?.id)]);
    } catch (e) {
      failure = ApiException.from(e);
    }
    if (!mounted) return;
    setState(() { _busy = false; _error = failure?.message; });
    if (failure != null) return;
    if (context.canPop()) {
      context.pop(true);
    } else {
      context.go('/together/groups/${widget.groupId}?section=polls');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ready = !_busy && _options.length >= 2 && _title.text.trim().length >= 3;
    return Scaffold(
      appBar: AppBar(title: const Text('Nouveau sondage')),
      body: ListView(padding: const EdgeInsets.all(Space.m), children: [
        const Text('Que voulez-vous décider ?'),
        const SizedBox(height: Space.s),
        Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          for (final k in _kinds.entries) ChoiceChip(
            avatar: Icon(k.value.icon, size: 18, color: _kind == k.key ? p.onPrimary : p.primary), showCheckmark: false,
            label: Text(k.value.label), selected: _kind == k.key, labelStyle: TextStyle(color: _kind == k.key ? p.onPrimary : p.onSurface),
            onSelected: _busy ? null : (_) { if (_kind != k.key) _setKind(k.key); },
          ),
        ]),
        const SizedBox(height: Space.m),
        TextField(controller: _title, enabled: !_busy, maxLength: 120, onChanged: (_) => _edit(() {}), decoration: const InputDecoration(labelText: 'Question')),
        const SectionHeader('Propositions'),
        if (_options.isEmpty) Text('Ajoutez au moins deux propositions.', style: TextStyle(color: p.muted)),
        for (final o in _options) Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(padding: const EdgeInsets.only(left: Space.m), child: Row(children: [
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: Space.s), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o.startAt == null ? o.label : togetherDate(o.startAt!), style: const TextStyle(fontWeight: FontWeight.w600)),
              if (o.place != null) PlaceBrief(o.place),
            ]))),
            IconButton(tooltip: 'Retirer ${o.startAt == null ? o.label : togetherDate(o.startAt!)}', onPressed: _busy ? null : () => _edit(() => _options.remove(o)), icon: const Icon(Icons.close_rounded)),
          ])),
        ),
        if (_kind == 'DATE')
          OutlinedButton.icon(onPressed: _busy ? null : () async {
            final d = await pickTogetherDateTime(context, initial: _options.lastOrNull?.startAt);
            if (d == null || !mounted) return;
            if (!d.isAfter(DateTime.now())) return setState(() => _error = 'Choisissez un jour et une heure à venir.');
            _add((label: '', startAt: d, place: null));
          }, icon: const Icon(Icons.event_rounded), label: const Text('Ajouter une date'))
        else ...[
          TextField(controller: _text, enabled: !_busy, maxLength: 80, onSubmitted: (_) => _addText(), onChanged: (_) => setState(() {}), textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: _kind == 'PLACE' ? 'Nom d’un lieu public' : 'Votre idée')),
          OutlinedButton.icon(onPressed: _busy || _text.text.trim().isEmpty ? null : _addText, icon: const Icon(Icons.add_rounded), label: const Text('Ajouter la proposition')),
          if (_kind == 'PLACE') Padding(padding: const EdgeInsets.only(top: Space.s), child: OutlinedButton.icon(onPressed: _busy ? null : () async {
            final place = await pickTogetherPlace(context);
            if (place != null && mounted) _add((label: place.name.length > 80 ? place.name.substring(0, 80) : place.name, startAt: null, place: place));
          }, icon: const Icon(Icons.accessible_forward_rounded), label: const Text('Chercher un lieu et son accessibilité'))),
          if (_kind == 'ACTIVITY') Padding(padding: const EdgeInsets.only(top: Space.m), child: Wrap(spacing: Space.s, runSpacing: Space.s, children: [
            for (final idea in _ideas) if (!_options.any((o) => o.label == idea)) SuggestionChip(label: idea, icon: Icons.add_rounded, onTap: () { if (!_busy) _add((label: idea, startAt: null, place: null)); }),
          ])),
        ],
        const SizedBox(height: Space.s),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Plusieurs choix possibles'), value: _multiple, onChanged: _busy ? null : (v) => _edit(() => _multiple = v)),
        if (_error != null) InlineError(_error!),
      ]),
      bottomNavigationBar: BottomAction(icon: Icons.how_to_vote_rounded, label: _busy ? 'Envoi…' : 'Envoyer le sondage', onPressed: ready ? _submit : null),
    );
  }
}
