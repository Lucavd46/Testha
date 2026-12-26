import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../together/widgets.dart';
import 'widgets.dart';

/// Résumé des mesures non annulées des douze derniers mois, pour décider de façon graduée.
String previousMeasures(Map<String, dynamic> report) {
  final previous = (report['previous'] as Map?) ?? const {};
  final parts = [for (final e in sanctionLabels.entries) if (previous[e.key] is num) '${e.value.toLowerCase()} (${previous[e.key]})'];
  return parts.isEmpty ? 'Aucune mesure depuis un an' : 'Mesures depuis un an : ${parts.join(', ')}';
}

const _choices = <({String value, String title, String effect})>[
  (value: 'reject', title: 'Aucune mesure', effect: 'Le signalement est classé. La personne signalée n’est pas prévenue.'),
  (value: 'warn', title: 'Avertissement', effect: 'La personne lit le motif. Rien n’est bloqué.'),
  (value: 'restrict', title: 'Suspendre l’écriture', effect: 'Elle peut lire et répondre aux sorties, mais pas écrire ni inviter.'),
  (value: 'suspend', title: 'Suspendre l’accès', effect: 'Together est fermé et son profil est masqué pendant la durée choisie.'),
  (value: 'remove', title: 'Exclure', effect: 'Son profil, ses messages et les groupes qu’elle organise sont supprimés sans retour possible, même si la mesure est annulée ensuite. En cas de doute, préférez suspendre l’accès.'),
];

class TogetherDecisionScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> report;
  const TogetherDecisionScreen({super.key, required this.report});
  @override
  ConsumerState<TogetherDecisionScreen> createState() => _TogetherDecisionScreenState();
}

class _TogetherDecisionScreenState extends ConsumerState<TogetherDecisionScreen> with BusyAction {
  final _explanation = TextEditingController();
  final _note = TextEditingController();
  String? _choice;
  int _days = 7;
  String? _error;

  bool get _timed => _choice == 'restrict' || _choice == 'suspend';
  bool get _explained => _choice == 'reject' || _explanation.text.trim().length >= 10;

  @override
  void dispose() {
    _explanation.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final choice = _choices.firstWhere((c) => c.value == _choice);
    if (!await confirmTogether(context, '${choice.title} ?', choice.effect) || !mounted) return;
    setState(() => _error = null);
    final note = _note.text.trim();
    final ok = await run(
      (r) => r.decideTogetherReport(widget.report['id'] as String, choice.value, days: _timed ? _days : null,
          explanation: choice.value == 'reject' ? null : _explanation.text.trim(), note: note.isEmpty ? null : note),
      onError: (e) => setState(() => _error = e.message),
    );
    if (ok && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = widget.report;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Décision')),
      body: ListView(padding: const EdgeInsets.all(Space.m), children: [
        Semantics(header: true, child: Text('Profil signalé : ${r['reportedAlias']}', style: t.titleLarge)),
        Text('Motif : ${reportReasonLabels[r['reason']] ?? r['reason']}'),
        Text(previousMeasures(r)),
        if (r['active'] is Map) Text('En cours : ${sanctionLabels[(r['active'] as Map)['kind']]}', style: const TextStyle(fontWeight: FontWeight.w700)),
        if (r['evidence'] is String) ...[
          const SizedBox(height: Space.s),
          const Text('Message transmis volontairement au signalement :'),
          Text(r['evidence'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
        const SectionHeader('Votre décision'),
        RadioGroup<String>(
          groupValue: _choice,
          onChanged: (v) { if (!busy) setState(() => _choice = v); },
          child: Column(children: [
            for (final c in _choices) RadioListTile<String>(
              value: c.value, contentPadding: EdgeInsets.zero,
              title: Text(c.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(c.effect, style: TextStyle(color: p.muted)),
            ),
          ]),
        ),
        if (_timed) ...[
          const SectionHeader('Durée'),
          Wrap(spacing: Space.s, runSpacing: Space.s, children: [
            for (final d in const [1, 7, 30, 90]) ChoiceChip(
              label: Text(d == 1 ? '1 jour' : '$d jours'), selected: _days == d,
              labelStyle: TextStyle(color: _days == d ? p.onPrimary : p.onSurface),
              onSelected: busy ? null : (_) => setState(() => _days = d),
            ),
          ]),
        ],
        if (_choice != null) ...[
          const SizedBox(height: Space.m),
          if (_choice != 'reject') TextField(controller: _explanation, enabled: !busy, minLines: 3, maxLines: 8, maxLength: 1000, onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Explication pour la personne', helperText: 'Elle la lira. Décrivez les faits, sans permettre de deviner qui a signalé.', helperMaxLines: 5)),
          const SizedBox(height: Space.s),
          TextField(controller: _note, enabled: !busy, maxLength: 500, maxLines: null,
            decoration: const InputDecoration(labelText: 'Note interne (facultative)', helperText: 'Visible par la modération seulement.', helperMaxLines: 3)),
        ],
        if (_error != null) InlineError(_error!),
      ]),
      bottomNavigationBar: BottomAction(icon: Icons.gavel_rounded, label: busy ? 'Enregistrement…' : 'Enregistrer la décision', onPressed: busy || _choice == null || !_explained ? null : _confirm),
    );
  }
}

class AppealDecisionScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> appeal;
  const AppealDecisionScreen({super.key, required this.appeal});
  @override
  ConsumerState<AppealDecisionScreen> createState() => _AppealDecisionScreenState();
}

class _AppealDecisionScreenState extends ConsumerState<AppealDecisionScreen> with BusyAction {
  final _reply = TextEditingController();
  bool? _overturn;
  String? _error;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _error = null);
    final ok = await run((r) => r.decideAppeal(widget.appeal['id'] as String, _overturn!, _reply.text.trim()), onError: (e) => setState(() => _error = e.message));
    if (ok && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.appeal;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Réexamen')),
      body: ListView(padding: const EdgeInsets.all(Space.m), children: [
        Semantics(header: true, child: Text('${sanctionLabels[a['kind']] ?? a['kind']}${a['reportedAlias'] == null ? '' : ' : ${a['reportedAlias']}'}', style: t.titleLarge)),
        const SizedBox(height: Space.s),
        Fact('Ce que dit la personne', a['message']),
        Fact('Motif de la mesure', reportReasonLabels[a['reason']]),
        Fact('Explication donnée', a['explanation']),
        Fact('Message signalé', a['evidence']),
        Fact('Note interne', a['note']),
        const SectionHeader('Votre décision'),
        RadioGroup<bool>(
          groupValue: _overturn,
          onChanged: (v) { if (!busy) setState(() => _overturn = v); },
          child: Column(children: [
            const RadioListTile<bool>(value: false, contentPadding: EdgeInsets.zero, title: Text('Maintenir la mesure')),
            RadioListTile<bool>(value: true, contentPadding: EdgeInsets.zero, title: const Text('Annuler la mesure'),
              subtitle: a['kind'] == 'EXCLUSION' ? const Text('La personne pourra recréer un profil. L’ancien contenu n’est pas récupérable.') : null),
          ]),
        ),
        const SizedBox(height: Space.m),
        TextField(controller: _reply, enabled: !busy, minLines: 3, maxLines: 8, maxLength: 1000, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Réponse à la personne', helperText: 'Expliquez votre décision simplement.', helperMaxLines: 3)),
        if (_error != null) InlineError(_error!),
      ]),
      bottomNavigationBar: BottomAction(icon: Icons.send_rounded, label: busy ? 'Envoi…' : 'Envoyer la réponse', onPressed: busy || _overturn == null || _reply.text.trim().length < 10 ? null : _send),
    );
  }
}

/// Levée anticipée : une mesure s'arrête avant sa date, avec un motif lu par la personne.
class LiftSanctionScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> measure;
  const LiftSanctionScreen({super.key, required this.measure});
  @override
  ConsumerState<LiftSanctionScreen> createState() => _LiftSanctionScreenState();
}

class _LiftSanctionScreenState extends ConsumerState<LiftSanctionScreen> with BusyAction {
  final _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  String get _effect => widget.measure['kind'] == 'EXCLUSION'
      ? 'La personne pourra recréer un profil. L’ancien contenu n’est pas récupérable.'
      : 'Cette mesure s’arrête tout de suite. Une autre mesure en cours continue.';

  Future<void> _lift() async {
    if (!await confirmTogether(context, 'Lever la mesure ?', _effect) || !mounted) return;
    setState(() => _error = null);
    final ok = await run((r) => r.liftSanction(widget.measure['sanctionId'] as String, _reason.text.trim()), onError: (e) => setState(() => _error = e.message));
    if (ok && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.measure;
    return Scaffold(
      appBar: AppBar(title: const Text('Levée')),
      body: ListView(padding: const EdgeInsets.all(Space.m), children: [
        Semantics(header: true, child: Text('${kindOf(m)}${m['alias'] == null ? '' : ' : ${m['alias']}'}', style: Theme.of(context).textTheme.titleLarge)),
        const SizedBox(height: Space.s),
        Fact('Motif de la mesure', reasonOf(m)),
        Fact('Explication donnée', m['text']),
        Fact('Situation', stateOf(m)),
        Text(_effect),
        const SizedBox(height: Space.m),
        TextField(controller: _reason, enabled: !busy, minLines: 3, maxLines: 8, maxLength: 1000, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Motif de la levée', helperText: 'La personne le lira. Ne dites pas qui a signalé.', helperMaxLines: 4)),
        if (_error != null) InlineError(_error!),
      ]),
      bottomNavigationBar: BottomAction(icon: Icons.lock_open_rounded, label: busy ? 'Enregistrement…' : 'Lever la mesure', onPressed: busy || _reason.text.trim().length < 10 ? null : _lift),
    );
  }
}
