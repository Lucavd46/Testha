import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Identifiant stable de soumission pour un même brouillon. Pas de dépendance supplémentaire.
String newTogetherClientId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

Future<bool> _confirm(BuildContext context, String title, String explanation) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title), content: Text(explanation), scrollable: true,
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmer')),
        ],
      ),
    ) ?? false;

String _dateTime(DateTime value) => DateFormat('dd/MM/yyyy à HH:mm').format(value.toLocal());

class TogetherThreadScreen extends ConsumerStatefulWidget {
  final String connectionId;
  const TogetherThreadScreen({super.key, required this.connectionId});
  @override
  ConsumerState<TogetherThreadScreen> createState() => _TogetherThreadState();
}

class _TogetherThreadState extends ConsumerState<TogetherThreadScreen> {
  final _text = TextEditingController();
  String? _messageKey;
  String? _before;
  bool _outings = false;
  bool _busy = false;
  late Future<TogetherThread> _future = _fetch();

  Future<TogetherThread> _fetch() => ref.read(repositoryProvider).threadTogether(widget.connectionId, before: _before);
  void _reload({bool newest = true}) {
    if (newest) _before = null;
    setState(() { _future = _fetch(); });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _act(Future<void> Function(Repository) action, String success, {VoidCallback? after}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(ref.read(repositoryProvider));
      if (!mounted) return;
      after?.call();
      _reload();
      showMessage(context, success);
    } catch (e) {
      if (!mounted) return;
      final failure = ApiException.from(e);
      if (failure.status == 404) _reload();
      showMessage(context, failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final content = _text.text.trim();
    if (content.isEmpty || _busy) return;
    final key = _messageKey ??= newTogetherClientId();
    await _act((r) => r.sendTogetherMessage(widget.connectionId, key, content), 'Message envoyé', after: () {
      _text.clear();
      _messageKey = null;
    });
  }

  Future<void> _report(TogetherMessage msg) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Signaler ce message'),
        children: [
          const Padding(padding: EdgeInsets.all(Space.m), child: Text('Ce message seul sera transmis à la modération et pourra être conservé après un blocage. Choisissez un motif :')),
          for (final (code, label) in const [('HARASSMENT', 'Harcèlement'), ('SPAM', 'Spam'), ('OTHER', 'Autre')])
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, code), child: Padding(padding: const EdgeInsets.all(Space.s), child: Text(label))),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Padding(padding: EdgeInsets.all(Space.s), child: Text('Annuler'))),
        ],
      ),
    );
    if (!mounted || reason == null) return;
    if (await _confirm(context, 'Transmettre ce message ?', 'Seule cette copie sera accessible aux modérateurs habilités, sans accès à vos autres messages.') && mounted) {
      await _act((r) => r.reportTogetherMessage(widget.connectionId, msg.id, reason), 'Signalement envoyé');
    }
  }

  Future<void> _block(TogetherProfile peer) async {
    if (_busy || !await _confirm(context, 'Bloquer ${peer.alias} ?', 'La relation, les messages et les propositions de sortie seront supprimés pour vous deux. Les signalements déjà transmis sont conservés. Une invitation de groupe peut être retirée ; si vous êtes tous deux membres actifs, vous quitterez le groupe sauf si vous en êtes propriétaire.') || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).blockTogether(peer.id);
      if (!mounted) return;
      ref.invalidate(togetherProvider);
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/together');
      }
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _messageCard(TogetherMessage message, TogetherProfile peer) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(message.mine ? 'Vous' : peer.alias, style: Theme.of(context).textTheme.titleMedium),
      Text(_dateTime(message.createdAt), style: TextStyle(color: context.palette.muted)),
      const SizedBox(height: Space.s),
      SelectableText(message.content),
      Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(
        onPressed: _busy ? null : () async {
          if (!message.mine) {
            await _report(message);
          } else if (await _confirm(context, 'Supprimer ce message ?', 'Le message sera retiré de la conversation pour vous deux. Une copie déjà signalée pourra rester auprès de la modération.') && mounted) {
            await _act((r) => r.deleteTogetherMessage(widget.connectionId, message.id), 'Message supprimé');
          }
        },
        child: Text(message.mine ? 'Supprimer mon message' : 'Signaler ce message'),
      )),
    ])),
  );

  Widget _messages(TogetherThread data) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: _text, enabled: !_busy, minLines: 2, maxLines: 5, maxLength: 1000,
        textInputAction: TextInputAction.newline,
        decoration: const InputDecoration(labelText: 'Votre message', alignLabelWithHint: true),
        onChanged: (_) => setState(() => _messageKey = null),
      ),
      FilledButton(onPressed: _busy || _text.text.trim().isEmpty ? null : _send, child: const Text('Envoyer')),
    ])),
    const SectionHeader('Messages récents'),
    const Text('Les plus récents en premier. Actualisez pour recevoir les nouveaux messages.'),
    const SizedBox(height: Space.s),
    if (data.messages.isEmpty) const Text('Aucun message pour le moment.'),
    for (final message in data.messages) _messageCard(message, data.peer),
    if (_before != null) OutlinedButton(onPressed: _busy ? null : () => _reload(), child: const Text('Revenir aux messages récents')),
    if (data.nextCursor != null) OutlinedButton(onPressed: _busy ? null : () {
      _before = data.nextCursor;
      _reload(newest: false);
    }, child: const Text('Messages plus anciens')),
  ]);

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
        Text(outing.title, style: Theme.of(context).textTheme.titleLarge),
        Text(outing.location),
        Text(_dateTime(outing.startAt)),
        const SizedBox(height: Space.s),
        Text('${outing.mine ? 'Votre proposition' : 'Proposition reçue'} · $status', style: TextStyle(color: context.palette.muted)),
        if (future && outing.status == 'PENDING' && !outing.mine) ...[
          FilledButton(onPressed: _busy ? null : () => _act((r) => r.decideTogetherOuting(widget.connectionId, outing.id, 'accept'), 'Sortie acceptée'), child: const Text('Accepter la sortie')),
          OutlinedButton(onPressed: _busy ? null : () => _act((r) => r.decideTogetherOuting(widget.connectionId, outing.id, 'decline'), 'Sortie refusée'), child: const Text('Refuser la sortie')),
        ],
        if (future && (outing.status == 'ACCEPTED' || (outing.mine && outing.status == 'PENDING')))
          OutlinedButton(onPressed: _busy ? null : () async {
            if (await _confirm(context, 'Annuler cette sortie ?', 'Votre ami·e verra que la proposition est annulée. Aucune réservation ne sera modifiée.') && mounted) {
              await _act((r) => r.decideTogetherOuting(widget.connectionId, outing.id, 'cancel'), 'Sortie annulée');
            }
          }, child: const Text('Annuler la sortie')),
        if (outing.mine && (!future || ['DECLINED', 'CANCELLED', 'EXPIRED'].contains(outing.status)))
          TextButton(onPressed: _busy ? null : () async {
            if (await _confirm(context, 'Supprimer cette proposition ?', 'Elle disparaîtra pour vous deux.') && mounted) {
              await _act((r) => r.deleteTogetherOuting(widget.connectionId, outing.id), 'Proposition supprimée');
            }
          }, child: const Text('Supprimer la proposition')),
      ])),
    );
  }

  Widget _outingList(TogetherThread data) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const Text('Proposez une sortie à votre ami·e. Aucune réservation ni modification de planning automatique.'),
    const SizedBox(height: Space.m),
    FilledButton(onPressed: _busy ? null : () async {
      final result = await context.push<bool>('/together/thread/${widget.connectionId}/outing');
      if (mounted && result == true) _reload();
    }, child: const Text('Proposer une sortie')),
    const SectionHeader('Vos propositions'),
    if (data.outings.isEmpty) const Text('Aucune proposition pour le moment.'),
    for (final outing in data.outings) _outingCard(outing),
  ]);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Échanges'), actions: [
      IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : () => _reload(), icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: FutureBuilder<TogetherThread>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator(semanticsLabel: 'Chargement des échanges'));
        if (snap.hasError) return ErrorPanel(message: ApiException.from(snap.error!).message, onRetry: () => _reload());
        final data = snap.data!;
        return ListView(padding: const EdgeInsets.all(Space.m), children: [
          if (_busy) const LinearProgressIndicator(semanticsLabel: 'Action en cours'),
          Text(data.peer.alias, style: Theme.of(context).textTheme.headlineSmall),
          const Text('Échanges privés entre amis acceptés.'),
          const SizedBox(height: Space.s),
          Wrap(spacing: Space.s, runSpacing: Space.s, children: [
            ChoiceChip(label: const Text('Messages'), selected: !_outings, onSelected: _busy ? null : (_) => setState(() => _outings = false)),
            ChoiceChip(label: const Text('Sorties'), selected: _outings, onSelected: _busy ? null : (_) => setState(() => _outings = true)),
          ]),
          const SizedBox(height: Space.m),
          if (_outings) _outingList(data) else _messages(data),
          const SizedBox(height: Space.l),
          OutlinedButton(onPressed: _busy ? null : () => _block(data.peer), child: const Text('Bloquer ce contact')),
        ]);
      },
    ),
  );
}

class TogetherOutingFormScreen extends ConsumerStatefulWidget {
  final String connectionId;
  final bool group;
  const TogetherOutingFormScreen({super.key, required this.connectionId, this.group = false});
  @override
  ConsumerState<TogetherOutingFormScreen> createState() => _TogetherOutingFormState();
}

class _TogetherOutingFormState extends ConsumerState<TogetherOutingFormScreen> {
  final _title = TextEditingController();
  final _place = TextEditingController();
  DateTime? _date;
  TimeOfDay? _time;
  String? _clientId;
  String? _error;
  bool _busy = false;

  bool get _valid => _title.text.trim().length >= 3 && _place.text.trim().length >= 2 && _date != null && _time != null;
  void _changed() => setState(() { _clientId = null; _error = null; });

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context, initialDate: _date ?? now, firstDate: DateTime(now.year, now.month, now.day), lastDate: now.add(const Duration(days: 366)),
      helpText: 'Date de la sortie',
    );
    if (mounted && selected != null) {
      _date = selected;
      _changed();
    }
  }

  Future<void> _pickTime() async {
    final selected = await showTimePicker(context: context, initialTime: _time ?? TimeOfDay.now(), helpText: 'Heure de la sortie');
    if (mounted && selected != null) {
      _time = selected;
      _changed();
    }
  }

  Future<void> _submit() async {
    if (_busy || !_valid) return;
    final date = _date!;
    final time = _time!;
    final start = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (!start.isAfter(DateTime.now())) {
      setState(() => _error = 'Choisissez un jour et une heure à venir.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final key = _clientId ??= newTogetherClientId();
      final repo = ref.read(repositoryProvider);
      if (widget.group) {
        await repo.proposeTogetherGroupOuting(widget.connectionId, key, _title.text.trim(), _place.text.trim(), start);
      } else {
        await repo.proposeTogetherOuting(widget.connectionId, key, _title.text.trim(), _place.text.trim(), start);
      }
      if (!mounted) return;
      if (context.canPop()) {
        context.pop(true);
      } else {
        context.go(widget.group ? '/together/groups/${widget.connectionId}' : '/together/thread/${widget.connectionId}');
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Nouvelle sortie')),
    body: ListView(padding: const EdgeInsets.all(Space.m), children: [
      Text(widget.group ? 'Les membres pourront répondre individuellement. Aucun billet ni trajet n’est réservé. Ce lieu sera visible par les membres actuels et futurs du groupe : indiquez uniquement un lieu public.' : 'Votre ami·e pourra accepter ou refuser. Aucun billet ni trajet n’est réservé. Choisissez un lieu public, sans adresse personnelle ni donnée médicale.'),
      const SizedBox(height: Space.m),
      TextField(controller: _title, enabled: !_busy, maxLength: 80, onChanged: (_) => _changed(),
        decoration: const InputDecoration(labelText: 'Activité', hintText: 'Ex. concert')),
      const SizedBox(height: Space.s),
      TextField(controller: _place, enabled: !_busy, maxLength: 120, onChanged: (_) => _changed(),
        decoration: const InputDecoration(labelText: 'Lieu public')),
      const SectionHeader('Date et heure'),
      OutlinedButton(onPressed: _busy ? null : _pickDate, child: Text(_date == null ? 'Choisir la date' : 'Date : ${DateFormat('dd/MM/yyyy').format(_date!)}')),
      const SizedBox(height: Space.s),
      OutlinedButton(onPressed: _busy ? null : _pickTime, child: Text(_time == null ? 'Choisir l’heure' : 'Heure : ${_time!.format(context)}')),
      const SizedBox(height: Space.s),
      const Text('Heure locale de votre téléphone.'),
      if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger))),
      const SizedBox(height: Space.l),
      FilledButton(onPressed: _busy || !_valid ? null : _submit, child: Text(_busy ? 'Envoi…' : 'Envoyer la proposition')),
    ]),
  );
}
