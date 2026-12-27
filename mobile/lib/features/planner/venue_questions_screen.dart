import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/plan_questions.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/needs_consent.dart';

String _day(DateTime d) => DateFormat('d MMMM yyyy', 'fr_FR').format(d);
String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

/// « Que demander au lieu ? » : les questions utiles, un texte à envoyer soi-même, et des notes privées.
class VenueQuestionsScreen extends ConsumerStatefulWidget {
  final String planId;
  const VenueQuestionsScreen({super.key, required this.planId});
  @override
  ConsumerState<VenueQuestionsScreen> createState() => _VenueQuestionsScreenState();
}

class _VenueQuestionsScreenState extends ConsumerState<VenueQuestionsScreen> {
  final _message = TextEditingController();
  /// Texte proposé par le serveur : remplacé seulement si la personne ne l'a pas modifié.
  String? _proposed;
  bool _busy = false;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  void _fill(PlanQuestions q) {
    if (_message.text == (_proposed ?? '')) _message.text = q.message ?? '';
    _proposed = q.message;
  }

  Future<void> _run(Future<void> Function() f, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      ref.invalidate(planQuestionsProvider(widget.planId));
      ref.invalidate(planProvider(widget.planId));
      ref.invalidate(plansProvider);
      if (mounted) showMessage(context, done);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _write(PlanQuestions q, String topic, {VenueNote? edit}) async {
    final body = await showAppSheet<Map<String, dynamic>>(
      context,
      title: q.topic(topic).label,
      form: true,
      builder: (_) => _NoteForm(topic: q.topic(topic), outingDay: q.outingDay, edit: edit),
    );
    if (body == null || !mounted) return;
    if (!await ensureNeedsConsent(context, ref)) return;
    final repo = ref.read(repositoryProvider);
    await _run(
      () => edit == null ? repo.addPlanAnswer(widget.planId, {'topic': topic, ...body}) : repo.updatePlanAnswer(widget.planId, edit.id, body),
      'Note enregistrée, visible par vous seul·e',
    );
  }

  Future<void> _other(PlanQuestions q) async {
    final topic = await showActionSheet<String>(context, title: 'Noter une réponse', actions: [
      for (final t in q.topics) (Icons.edit_note_rounded, t.label, t.cm ? 'En centimètres' : null, t.topic),
    ]);
    if (topic != null && mounted) await _write(q, topic);
  }

  Future<void> _delete(VenueNote n) async {
    if (!await confirmAction(context, title: 'Supprimer cette note ?', body: 'Le point redeviendra à confirmer dans votre plan.', action: 'Supprimer')) return;
    await _run(() => ref.read(repositoryProvider).deletePlanAnswer(widget.planId, n.id), 'Note supprimée');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const BarTitle('Que demander au lieu ?')),
        body: AsyncView<PlanQuestions>(
          value: ref.watch(planQuestionsProvider(widget.planId)),
          onRetry: () => ref.invalidate(planQuestionsProvider(widget.planId)),
          loadingLabel: 'Préparation des questions',
          builder: _body,
        ),
      );

  Widget _body(PlanQuestions q) {
    _fill(q);
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
      Text(q.title, style: t.titleLarge),
      Text('${q.when[0].toUpperCase()}${q.when.substring(1)}', style: TextStyle(color: p.muted)),
      SectionHeader(q.questions.isEmpty ? 'Rien d’important à demander' : 'À demander en priorité'),
      if (q.questions.isEmpty) const Text('Les points utiles à vos besoins ont une réponse, ou une réponse est attendue.'),
      for (final (i, x) in q.questions.indexed) _QuestionCard(index: i + 1, q: x, onNote: _busy ? null : () => _write(q, x.topic)),
      if (q.more.isNotEmpty)
        MoreContent(always: true, about: 'd’autres questions', children: [
          for (final x in q.more) _QuestionCard(q: x, onNote: _busy ? null : () => _write(q, x.topic)),
        ]),
      const SectionHeader('Contacter le lieu'),
      _Contact(contact: q.contact, none: 'Aucun contact officiel n’est enregistré pour ce lieu. L’app n’en invente pas : cherchez-le sur un support officiel, comme le billet ou l’affiche.'),
      if (q.message != null) ...[
        const SizedBox(height: Space.s),
        TextField(
          key: const Key('question-text'),
          controller: _message,
          minLines: 5,
          maxLines: null,
          decoration: const InputDecoration(labelText: 'Texte à modifier', helperText: 'Il ne parle ni de votre handicap ni de vos mesures. L’app ne l’envoie pas.', helperMaxLines: 4, alignLabelWithHint: true),
        ),
        const SizedBox(height: Space.s),
        PrimaryAction(
          key: const Key('copy-questions'),
          icon: Icons.copy_rounded,
          label: 'Copier le texte',
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: _message.text));
            if (mounted) showMessage(context, 'Texte copié. Rien n’a été envoyé.');
          },
        ),
      ],
      if (q.transport != null) ...[
        const SectionHeader('Demander au transport'),
        _QuestionCard(q: q.transport!, onNote: _busy ? null : () => _write(q, q.transport!.topic)),
        if (q.transportContact != null) _Contact(contact: q.transportContact, none: ''),
      ],
      const SectionHeader('Billet et place'),
      GlassCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (final (i, b) in q.bookings.indexed) ...[
            if (i > 0) const Divider(height: 1),
            ListTile(
              key: Key('booking-${b.topic}'),
              minTileHeight: context.u.primaryTap,
              leading: Icon(switch (b.state) { 'yes' => Icons.check_circle_rounded, 'asked' => Icons.schedule_rounded, 'no' => Icons.block_rounded, _ => Icons.radio_button_unchecked_rounded },
                  color: switch (b.state) { 'yes' => p.verified, 'asked' => p.declared, 'no' => p.danger, _ => p.muted }),
              title: Text(b.label),
              subtitle: Text(switch (b.state) { 'yes' => b.topic == 'pmr_request' ? 'Envoyée. Ce n’est pas une confirmation.' : 'Oui, selon votre note', 'asked' => 'Réponse attendue', 'no' => 'Non, selon votre note', _ => 'Rien de noté' }),
              trailing: const Icon(Icons.edit_rounded),
              onTap: _busy ? null : () => _write(q, b.topic, edit: q.answers.where((a) => a.id == b.answerId).firstOrNull),
            ),
          ],
        ]),
      ),
      const SectionHeader('Mes notes privées'),
      Text(q.note, style: TextStyle(color: p.muted)),
      const SizedBox(height: Space.s),
      for (final n in q.answers) _NoteCard(n: n, onEdit: _busy ? null : () => _write(q, n.topic, edit: n), onDelete: _busy ? null : () => _delete(n)),
      OutlinedButton.icon(key: const Key('add-note'), onPressed: _busy ? null : () => _other(q), icon: const Icon(Icons.add_rounded), label: const Text('Noter une autre réponse')),
    ]);
  }
}

class _QuestionCard extends StatelessWidget {
  final int? index;
  final VenueQuestion q;
  final VoidCallback? onNote;
  const _QuestionCard({this.index, required this.q, required this.onNote});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Space.s),
        child: GlassCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            MergeSemantics(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${index == null ? '' : '$index. '}${q.question}', style: const TextStyle(fontWeight: FontWeight.w700)),
                if (q.why.isNotEmpty) Text(q.essential ? 'Indispensable. ${q.why}' : q.why, style: TextStyle(color: context.palette.muted)),
              ]),
            ),
            TextButton.icon(
              key: Key('note-${q.topic}'),
              onPressed: onNote,
              icon: const Icon(Icons.edit_note_rounded),
              label: Text('Noter la réponse', semanticsLabel: 'Noter la réponse : ${q.label}'),
            ),
          ]),
        ),
      );
}

class _Contact extends StatelessWidget {
  final VenueContact? contact;
  final String none;
  const _Contact({required this.contact, required this.none});
  @override
  Widget build(BuildContext context) {
    final c = contact;
    if (c == null) return Text(none);
    Widget go(IconData icon, String label, Uri uri) => OutlinedButton.icon(onPressed: () => launchUrl(uri, mode: LaunchMode.externalApplication), icon: Icon(icon), label: Text(label));
    return Wrap(spacing: Space.s, runSpacing: Space.s, children: [
      if (c.phone != null) go(Icons.phone_rounded, 'Appeler ${c.name ?? 'le lieu'} · ${c.phone}', Uri(scheme: 'tel', path: c.phone!.replaceAll(' ', ''))),
      if (c.email != null) go(Icons.mail_rounded, 'Écrire à ${c.email}', Uri(scheme: 'mailto', path: c.email)),
      if (c.website != null) go(Icons.open_in_new_rounded, 'Site officiel', Uri.parse(c.website!)),
    ]);
  }
}

class _NoteCard extends StatelessWidget {
  final VenueNote n;
  final VoidCallback? onEdit, onDelete;
  const _NoteCard({required this.n, required this.onEdit, required this.onDelete});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = switch (n.status) {
      'asked' => n.remindAt == null ? null : 'Rappel le ${DateFormat("d MMMM 'à' HH 'h' mm", 'fr_FR').format(n.remindAt!)}',
      'expired' => 'Trop ancienne pour cette date : à redemander',
      'other_day' => 'Notée pour le ${_day(DateTime.parse(n.outingDay!))} : ne vaut pas pour cette sortie',
      _ => n.validUntil == null ? null : 'Valable jusqu’au ${_day(n.validUntil!.subtract(const Duration(minutes: 1)))}',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        key: Key('answer-${n.topic}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(n.access == null ? n.label : '${n.label} · ${n.access}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(n.text),
              if (n.conditions != null) Text('Conditions : ${n.conditions}'),
              if (n.note != null) Text(n.note!),
              if (state != null) Text(state, style: TextStyle(color: p.muted)),
              if (n.opposed) Text('Une autre note dit le contraire : le point reste à vérifier.', style: TextStyle(color: p.danger, fontWeight: FontWeight.w600)),
            ]),
          ),
          Wrap(spacing: Space.s, children: [
            TextButton.icon(onPressed: onEdit, icon: const Icon(Icons.edit_rounded), label: Text(n.status == 'asked' ? 'Noter la réponse' : 'Modifier', semanticsLabel: 'Modifier la note : ${n.label}')),
            TextButton.icon(onPressed: onDelete, icon: const Icon(Icons.delete_outline_rounded), label: Text('Supprimer', semanticsLabel: 'Supprimer la note : ${n.label}')),
          ]),
        ]),
      ),
    );
  }
}

/// Formulaire d'une note : une question à la fois, l'essentiel d'abord, le reste derrière « Voir plus ».
class _NoteForm extends StatefulWidget {
  final AnswerTopic topic;
  final String outingDay;
  final VenueNote? edit;
  const _NoteForm({required this.topic, required this.outingDay, this.edit});
  @override
  State<_NoteForm> createState() => _NoteFormState();
}

class _NoteFormState extends State<_NoteForm> {
  late String _value = widget.edit?.value ?? '';
  /// Une réponse attendue s'ouvre pour être complétée.
  bool _asked = false;
  late final _cm = TextEditingController(text: widget.topic.cm ? widget.edit?.value ?? '' : '');
  late final _access = TextEditingController(text: widget.edit?.access ?? '');
  late final _conditions = TextEditingController(text: widget.edit?.conditions ?? '');
  late final _note = TextEditingController(text: widget.edit?.note ?? '');
  late String _source = widget.edit?.source ?? 'phone';
  late String _scope = widget.edit?.scope ?? 'OUTING';
  late DateTime _on = widget.edit?.answeredOn == null ? DateTime.now() : DateTime.parse(widget.edit!.answeredOn!);
  late DateTime _until = widget.edit?.validUntil?.subtract(const Duration(minutes: 1)) ?? DateTime.now().add(const Duration(days: 180));
  int? _remindDays;
  String? _error;

  @override
  void dispose() {
    for (final c in [_cm, _access, _conditions, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final value = widget.topic.cm ? _cm.text.trim() : _value;
    if (!_asked && value.isEmpty) {
      setState(() => _error = widget.topic.cm ? 'Indiquez la mesure en centimètres.' : 'Choisissez la réponse obtenue.');
      return;
    }
    final now = DateTime.now();
    String? text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    Navigator.pop(context, {
      'state': _asked ? 'ASKED' : 'ANSWERED',
      if (!_asked) 'value': value,
      if (widget.topic.access) 'access': text(_access),
      'conditions': text(_conditions),
      'note': text(_note),
      'source': _source,
      'scope': _scope,
      if (!_asked) 'answeredOn': _iso(_on),
      if (!_asked && _scope == 'PLACE') 'validUntil': _iso(_until),
      if (_asked && _remindDays != null) 'remindAt': DateTime(now.year, now.month, now.day + _remindDays!, 10).toUtc().toIso8601String(),
    });
  }

  Future<void> _pick(DateTime initial, DateTime first, DateTime last, String help, ValueChanged<DateTime> set) async {
    final d = await showDatePicker(context: context, initialDate: initial, firstDate: first, lastDate: last, helpText: help);
    if (d != null) setState(() => set(d));
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final t = Theme.of(context).textTheme;
    Widget head(String s) => Padding(padding: const EdgeInsets.only(top: Space.m, bottom: Space.s), child: Semantics(header: true, child: Text(s, style: t.titleMedium)));
    Widget chips<T>(Map<T, String> options, T? selected, ValueChanged<T> on) => Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          for (final e in options.entries) ChoiceChip(label: Text(e.value), selected: selected == e.key, onSelected: (_) => setState(() => on(e.key))),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.topic.cm)
        TextField(
          key: const Key('answer-cm'),
          controller: _cm,
          enabled: !_asked,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))],
          decoration: InputDecoration(labelText: widget.topic.label, suffixText: 'cm'),
        )
      else
        chips({'yes': 'Oui', 'no': 'Non', 'partial': 'En partie'}, _asked ? null : _value, (v) {
          _value = v;
          _asked = false;
        }),
      const SizedBox(height: Space.s),
      SwitchListTile(
        key: const Key('answer-asked'),
        contentPadding: EdgeInsets.zero,
        title: const Text('J’attends encore la réponse'),
        value: _asked,
        onChanged: (v) => setState(() => _asked = v),
      ),
      if (_asked) ...[
        head('Me le rappeler'),
        chips<int?>({null: 'Sans rappel', 1: 'Demain, 10 h', 3: 'Dans 3 jours', 7: 'Dans 7 jours'}, _remindDays, (v) => _remindDays = v),
        const SizedBox(height: Space.xs),
        Text('Le rappel ne montre pas le nom du lieu.', style: TextStyle(color: context.palette.muted)),
      ] else ...[
        if (!widget.topic.oneDay) ...[
          head('Cette réponse vaut'),
          chips({'OUTING': 'Pour cette sortie', 'PLACE': 'Pour ce lieu'}, _scope, (v) => _scope = v),
          if (_scope == 'PLACE')
            TextButton.icon(onPressed: () => _pick(_until, now, now.add(const Duration(days: 547)), 'Valable jusqu’au', (d) => _until = d), icon: const Icon(Icons.event_rounded), label: Text('Jusqu’au ${_day(_until)}')),
        ],
        const SizedBox(height: Space.m),
        TextField(key: const Key('answer-conditions'), controller: _conditions, maxLength: 300, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'Conditions (facultatif)', hintText: 'Sonner, venir avant 20 h…', counterText: '')),
      ],
      MoreContent(always: true, about: 'source, date, note', children: [
        if (widget.topic.access) TextField(key: const Key('answer-access'), controller: _access, maxLength: 80, decoration: const InputDecoration(labelText: 'Autre entrée (facultatif)', helperText: 'Laissez vide pour l’entrée principale.', counterText: '')),
        if (!_asked) ...[
          head('Réponse obtenue'),
          chips({'phone': 'Au téléphone', 'email': 'Par e-mail', 'onsite': 'Sur place', 'website': 'Site officiel', 'other': 'Autrement'}, _source, (v) => _source = v),
          TextButton.icon(onPressed: () => _pick(_on, now.subtract(const Duration(days: 547)), now, 'Date de la réponse', (d) => _on = d), icon: const Icon(Icons.event_rounded), label: Text('Le ${_day(_on)}')),
        ],
        const SizedBox(height: Space.s),
        TextField(controller: _note, maxLength: 1000, minLines: 1, maxLines: 5, decoration: const InputDecoration(labelText: 'Note pour moi (facultatif)', counterText: '')),
      ]),
      if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600))),
      const SizedBox(height: Space.m),
      PrimaryAction(key: const Key('save-answer'), label: 'Enregistrer ma note', onPressed: _save),
    ]);
  }
}
