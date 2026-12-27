import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/api/requests.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'request_screens.dart';

/// Coller une réponse, relire ce que l'app en a compris, valider. Le message n'est gardé qu'à la validation.
class ReplyScreen extends ConsumerStatefulWidget {
  final String id;
  const ReplyScreen({super.key, required this.id});
  @override
  ConsumerState<ReplyScreen> createState() => _ReplyScreenState();
}

class _ReplyScreenState extends ConsumerState<ReplyScreen> {
  final _text = TextEditingController();
  ReplyReading? _read;
  String _readText = '';
  final _on = <int>{};

  /// Point choisi par la personne quand le message n'est pas clair (index de la proposition, id du point).
  final _target = <int, String>{};
  bool _keepRef = false, _busy = false;
  String _source = 'email';
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    if (d?.text == null || d!.text!.trim().isEmpty) return showMessage(context, 'Rien à coller pour l’instant.');
    setState(() {
      _text.text = d.text!;
      _read = null;
    });
  }

  Future<void> _go(Future<void> Function() f) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } catch (e) {
      _error = ApiException.from(e).message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _analyse() {
    final text = _text.text.trim();
    if (text.length < 3) return setState(() => _error = 'Collez ou écrivez d’abord la réponse.');
    FocusScope.of(context).unfocus();
    _go(() async {
      final x = await ref.read(repositoryProvider).readReply(widget.id, text);
      if (!mounted) return;
      _read = x;
      _readText = text;
      _target.clear();
      _on
        ..clear()
        ..addAll([for (final (i, p) in x.proposals.indexed) if (p.preselect) i]);
      _keepRef = x.ref != null;
    });
  }

  void _validate(RequestFile r) {
    final x = _read!;
    if (_on.any((i) => x.proposals[i].key == null && _target[i] == null)) return setState(() => _error = 'Choisissez le point concerné, ou décochez ce passage.');
    _go(() async {
      await ref.read(repositoryProvider).changeRequest(r.id, r.version, {
        'op': 'import', 'text': _readText, 'source': _source, 'ref': _keepRef ? x.ref : null,
        'accepted': [
          for (final i in _on.toList()..sort())
            {
              'segmentId': _target[i] ?? x.proposals[i].segmentId, 'key': _target[i] == null ? x.proposals[i].key : null, 'state': x.proposals[i].state, 'detail': x.proposals[i].detail, 'quote': x.proposals[i].quote,
              if (x.proposals[i].state == 'confirmed') 'expiresOn': x.expiresOn,
            },
        ],
      });
      if (!mounted) return;
      ref.invalidate(requestProvider(r.id));
      ref.invalidate(requestsProvider);
      showDone(context, _on.isEmpty ? 'Message gardé' : 'Réponse enregistrée');
      _text.clear();
      context.canPop() ? context.pop() : context.go('/requests/${r.id}');
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(requestProvider(widget.id));
    final r = v.value, x = _read;
    return UnsavedGuard(
      value: () => _text.text,
      child: Scaffold(
        appBar: AppBar(title: const BarTitle('Une réponse reçue')),
        bottomNavigationBar: r == null
            ? null
            : BottomActionBar(children: [
                if (_error != null) Semantics(liveRegion: true, child: Text(_error!, key: const Key('reply-error'), style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600))),
                if (x == null)
                  PrimaryAction(key: const Key('reply-read'), label: 'Lire ce message', busy: _busy, onPressed: _analyse)
                else
                  PrimaryAction(key: const Key('reply-save'), label: _on.isEmpty ? 'Garder le message seul' : 'Valider ${plural(_on.length, 'point')}', busy: _busy, onPressed: () => _validate(r)),
              ]),
        body: AsyncView<RequestFile>(value: v, onRetry: () => ref.invalidate(requestProvider(widget.id)), builder: (r) => x == null ? _entry() : _review(r, x)),
      ),
    );
  }

  Widget _entry() => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        Text('Collez le texte reçu. L’app y cherche ce qui est confirmé, en attente ou refusé. Rien n’est enregistré avant votre accord.', style: TextStyle(color: context.palette.muted)),
        const SizedBox(height: Space.m),
        OutlinedButton.icon(key: const Key('reply-paste'), onPressed: _busy ? null : _paste, icon: const Icon(Icons.content_paste_rounded), label: const Text('Coller le texte copié')),
        const SizedBox(height: Space.m),
        TextField(key: const Key('reply-text'), controller: _text, minLines: 6, maxLines: null, maxLength: 12000, decoration: const InputDecoration(labelText: 'Réponse reçue', alignLabelWithHint: true, counterText: '')),
        const SizedBox(height: Space.m),
        SegmentChoice<String>(options: const [('email', 'E-mail'), ('sms', 'SMS'), ('web', 'Site'), ('phone', 'Appel')], selected: _source, onChanged: (v) => setState(() => _source = v)),
        const SizedBox(height: Space.m),
        const Text('Le message est lu par le serveur de l’app, sans intelligence artificielle. Gardé, il est chiffré et vous pouvez le retirer.'),
      ]);

  Widget _review(RequestFile r, ReplyReading x) {
    final p = context.palette;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      if (x.alreadyKept) const Padding(padding: EdgeInsets.only(bottom: Space.m), child: Text('Vous avez déjà gardé ce message. Le valider à nouveau ne crée pas de doublon.', key: Key('reply-again'), style: TextStyle(fontWeight: FontWeight.w700))),
      if (x.proposals.isEmpty)
        EmptyState(icon: Icons.help_rounded, title: x.received == null ? 'Aucune réponse claire dans ce texte' : 'Un accusé de réception, pas une réponse', body: x.received == null ? 'Vous pouvez garder le message, puis noter vous-même où en est chaque point.' : 'Passage : « ${x.received} ». Aucun point ne change.')
      else
        Text('Ce que l’app a compris. Décochez ce qui est faux.', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: Space.s),
      for (final (i, q) in x.proposals.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              CheckboxListTile(
                key: Key('proposal-$i'), contentPadding: EdgeInsets.zero, value: _on.contains(i),
                onChanged: _busy ? null : (v) => setState(() => v! ? _on.add(i) : _on.remove(i)),
                title: Text('${_name(r, i, q)} : ${(q.stateText ?? 'précision').toLowerCase()}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(q.now == null || q.stateText == null ? 'Point ${q.segmentId == null ? 'pas encore suivi' : 'déjà suivi'}' : 'Aujourd’hui : ${q.now!.toLowerCase()}'),
              ),
              HighlightedText('« ${q.quote} »', [q.quote]),
              if (q.why != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text(q.why!, style: TextStyle(color: p.declared, fontWeight: FontWeight.w600))),
              if (q.key == null) ...[
                const SizedBox(height: Space.s),
                Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
                  for (final s in r.segments)
                    ChoiceChip(key: Key('target-$i-${s.key}'), label: Text(s.label), selected: _target[i] == s.id, labelStyle: TextStyle(color: _target[i] == s.id ? p.onPrimary : p.onSurface), onSelected: (_) => setState(() {
                      _target[i] = s.id;
                      _on.add(i);
                    })),
                ]),
              ],
            ]),
          ),
        ),
      if (x.ref != null) CheckboxListTile(key: const Key('reply-ref'), contentPadding: EdgeInsets.zero, value: _keepRef, onChanged: (v) => setState(() => _keepRef = v!), title: Text('Garder la référence ${x.ref}')),
      MoreContent(always: true, about: 'message entier', children: [HighlightedText(_readText, [for (final i in _on) x.proposals[i].quote])]),
      const SizedBox(height: Space.s),
      OutlinedButton(key: const Key('reply-edit'), onPressed: _busy ? null : () => setState(() => _read = null), child: const Text('Modifier le texte')),
    ]);
  }

  String _name(RequestFile r, int i, ReplyProposal q) => _target[i] != null ? r.segment(_target[i]!)?.label ?? 'Point' : q.label ?? 'À préciser';
}
