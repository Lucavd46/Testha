import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/plan_edit.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../together/chat_pane.dart' show chatDraftsProvider, ChatDraft;
import '../together/meet_form.dart' show MeetDraft;

typedef _Op = Map<String, dynamic>;

const _modes = {
  'public_transport': (Icons.directions_bus_rounded, 'Transports en commun'),
  'adapted_transport': (Icons.airport_shuttle_rounded, 'Transport adapté'),
  'taxi': (Icons.local_taxi_rounded, 'Taxi accessible'),
  'car': (Icons.directions_car_rounded, 'Voiture'),
  'driven_by_relative': (Icons.people_alt_rounded, 'Un proche me conduit'),
};
const _locks = {'date': 'Le jour', 'time': 'L’heure', 'place': 'Le lieu', 'transport': 'Le transport', 'home': 'Le retour'};

String _hm(String t) => t.replaceFirst(':', ' h ');
TimeOfDay _time(String t) => TimeOfDay(hour: int.parse(t.substring(0, 2)), minute: int.parse(t.substring(3)));
String _two(int v) => '$v'.padLeft(2, '0');

/// « Modifier ce plan » : des boutons qui font la même chose que les phrases du Copilot,
/// un aperçu avant et après, puis une application demandée explicitement.
class PlanEditScreen extends ConsumerStatefulWidget {
  final String planId;
  /// Départ proposé (HH:MM) après une aide humaine décalée : mis en aperçu, jamais appliqué seul.
  final String? departAt;
  const PlanEditScreen({super.key, required this.planId, this.departAt});
  @override
  ConsumerState<PlanEditScreen> createState() => _PlanEditState();
}

class _PlanEditState extends ConsumerState<PlanEditScreen> {
  final _scroll = ScrollController();
  final _preview = GlobalKey();
  AsyncValue<PlanEditAnswer> _data = const AsyncLoading();
  bool _busy = false;
  String? _error;
  ({Plan plan, int friends, PendingMessage? message})? _done;

  Repository get _repo => ref.read(repositoryProvider);
  PlanEditAnswer? get _answer => _data.value;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _departDone = false;
  Future<void> _load() async {
    setState(() => _data = const AsyncLoading());
    final r = await AsyncValue.guard(() => _repo.planEdit(widget.planId));
    if (!mounted) return;
    setState(() => _data = r);
    if (widget.departAt case final at? when r.hasValue && !_departDone) {
      _departDone = true;
      _add([{'type': 'departure', 'at': at}]);
    }
  }

  /// Une seule demande à la fois. Après une coupure ou un refus, l'aperçu du serveur est relu : rien n'est rejoué en aveugle.
  Future<void> _run(Future<PlanEditAnswer> Function() f, {bool show = true}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await f();
      if (!mounted) return;
      setState(() => _data = AsyncData(r));
      if (show) _toPreview();
    } catch (e) {
      final err = ApiException.from(e);
      final fresh = err.status == 409 ? (await AsyncValue.guard(() => _repo.planEdit(widget.planId))).value : null;
      if (!mounted) return;
      setState(() {
        _error = [err.message, ...(err.details['reasons'] as List? ?? const []).cast<String>()].join('\n');
        if (fresh != null) _data = AsyncData(fresh);
      });
      _toPreview();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toPreview() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.animateTo(0, duration: MediaQuery.disableAnimationsOf(context) ? const Duration(milliseconds: 1) : const Duration(milliseconds: 250), curve: Curves.easeOut);
      });

  void _add(List<_Op> ops) => _run(() => _repo.addPlanEdit(widget.planId, ops, _answer?.edit?.revision ?? 0));
  void _set(Map<String, bool> actions) => _run(() => _repo.setPlanActions(widget.planId, actions, _answer?.edit?.revision ?? 0), show: false);
  void _repair(EditRepair x) => x.off.isEmpty ? _add(x.ops) : _run(() => _repo.setPlanActions(widget.planId, {for (final o in x.off) o: false}, _answer?.edit?.revision ?? 0));

  Future<void> _drop() async {
    if (!await confirmAction(context, title: 'Ne pas envoyer ce message ?', body: 'Le texte préparé est effacé. Le groupe n’a rien reçu.', action: 'Effacer le texte')) return;
    await _run(() async {
      await _repo.dropPlanMessage(widget.planId);
      return _repo.planEdit(widget.planId);
    }, show: false);
    if (mounted && _error == null && _done != null) setState(() => _done = (plan: _done!.plan, friends: _done!.friends, message: null));
  }

  void _undo() => _run(() => _repo.undoPlanEdit(widget.planId, _answer?.edit?.revision ?? 0));

  Future<void> _discard() async {
    if (!await confirmAction(context, title: 'Abandonner ces changements ?', body: 'Votre plan reste comme il est.', action: 'Abandonner')) return;
    await _run(() async {
      await _repo.discardPlanEdit(widget.planId);
      return _repo.planEdit(widget.planId);
    });
  }

  Future<void> _apply(PlanEdit e) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await _repo.applyPlanEdit(widget.planId, e.id, e.previewId!);
      ref.invalidate(plansProvider);
      ref.invalidate(homeProvider);
      ref.invalidate(planProvider(widget.planId));
      if (mounted) setState(() => _done = r);
    } catch (x) {
      final err = ApiException.from(x);
      final fresh = err.status == 409 ? (await AsyncValue.guard(() => _repo.planEdit(widget.planId))).value : null;
      if (mounted) {
        setState(() {
          _error = [err.message, ...(err.details['reasons'] as List? ?? const []).cast<String>()].join('\n');
          if (fresh != null) _data = AsyncData(fresh);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      _toPreview();
    }
  }

  // ── Sélecteurs ──
  Future<void> _pickDay(EditValues v) async {
    final now = DateUtils.dateOnly(DateTime.now());
    final day = DateTime.parse(v.day);
    final d = await showDatePicker(context: context, initialDate: day.isBefore(now) ? now : day, firstDate: now, lastDate: now.add(const Duration(days: 365)), helpText: 'Nouveau jour');
    if (d != null) _add([{'type': 'move', 'date': '${d.year}-${_two(d.month)}-${_two(d.day)}'}]);
  }

  Future<void> _pickTime(String from, String help, _Op Function(String t) op) async {
    final t = await showTimePicker(context: context, initialTime: _time(from), helpText: help);
    if (t != null) _add([op('${_two(t.hour)}:${_two(t.minute)}')]);
  }

  Future<void> _pickDeparture() async {
    final m = await showActionSheet<int>(context, title: 'Partir de chez vous', actions: const [
      (Icons.schedule_rounded, '10 minutes plus tôt', null, 10),
      (Icons.schedule_rounded, '20 minutes plus tôt', null, 20),
      (Icons.schedule_rounded, '30 minutes plus tôt', null, 30),
      (Icons.schedule_rounded, '1 heure plus tôt', null, 60),
      (Icons.update_rounded, '10 minutes plus tard', 'Seulement si vous aviez avancé le départ', -10),
    ]);
    if (m != null) _add([{'type': 'departure', 'minutes': m}]);
  }

  Future<void> _pickPlace(EditValues v) async {
    final id = await showActionSheet<String>(context, title: 'Un autre lieu', actions: [for (final a in v.alternatives) (Icons.place_rounded, a.name, 'Proposé avec ce plan', a.placeId)]);
    if (id != null) _add([{'type': 'place', 'placeId': id}]);
  }

  Future<void> _pickMode(EditValues v) async {
    final m = await showActionSheet<String>(context, title: 'Se déplacer autrement', actions: [for (final e in _modes.entries) (e.value.$1, e.value.$2, e.key == v.transport ? 'Choisi' : null, e.key)]);
    if (m != null) _add([{'type': 'transport', 'mode': m}]);
  }

  Future<void> _pickFriends(EditValues v) async {
    var n = v.friends;
    final ok = await showAppSheet<bool>(
      context,
      title: 'Ami·e·s avec vous',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          StepperField(label: 'Nombre d’ami·e·s', value: n, min: 0, max: 10, format: (x) => x == 0 ? 'Personne' : plural(x, 'ami·e', 'ami·e·s'), onChanged: (x) => set(() => n = x)),
          const SizedBox(height: Space.m),
          const Text('Personne n’est contacté. Vous préparerez l’invitation vous-même, après.'),
          const SizedBox(height: Space.m),
          PrimaryAction(label: 'Voir l’aperçu', onPressed: () => Navigator.pop(ctx, true)),
        ]),
      ),
    );
    if (ok == true && n != v.friends) _add([{'type': 'friends', 'count': n}]);
  }

  @override
  Widget build(BuildContext context) {
    final done = _done;
    final edit = _answer?.edit;
    final choice = _answer?.choice;
    final ready = done == null && edit != null && !edit.stale && choice == null;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Modifier ce plan')),
      body: done != null
          ? _Done(done.plan, done.friends, error: _error, message: done.message == null ? null : PreparedMessage(done.message!, onDrop: _busy ? null : _drop))
          : AsyncView<PlanEditAnswer>(value: _data, onRetry: _load, loadingLabel: 'Lecture du plan', builder: (a) => _body(a)),
      bottomNavigationBar: ready && edit.verdict != 'refused'
          ? BottomActionBar(children: [
              PrimaryAction(key: const Key('edit-apply'), icon: Icons.check_rounded, label: edit.planStatus == 'CONFIRMED' ? 'Créer le brouillon modifié' : 'Appliquer au brouillon', busy: _busy, onPressed: () => _apply(edit)),
            ])
          : null,
    );
  }

  Widget _body(PlanEditAnswer a) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final v = a.current;
    final e = a.edit;
    final choice = a.choice;
    void Function()? on(void Function() f) => _busy ? null : f;
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl),
      children: [
        if (_busy) Semantics(liveRegion: true, label: 'Calcul de l’aperçu', child: const LinearProgressIndicator()),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.m),
            child: GlassCard(tint: p.danger.withValues(alpha: 0.10), child: Semantics(liveRegion: true, child: Text(_error!, key: const Key('edit-error'), style: const TextStyle(fontWeight: FontWeight.w600)))),
          ),
        if (a.pending != null && e == null) PreparedMessage(a.pending!, onDrop: on(_drop)),
        if (choice != null) _ChoiceCard(choice, busy: _busy, onPick: _add, onKeep: () => setState(() => _data = AsyncData(a.withoutChoice()))),
        if (e == null && choice == null) ...[
          Text('Essayez un changement : vous verrez l’avant et l’après. Rien n’est enregistré tant que vous n’appliquez pas.', style: t.bodyLarge?.copyWith(color: p.muted)),
          if (a.canUndoApplied) ...[
            const SizedBox(height: Space.m),
            OutlinedButton.icon(key: const Key('undo-applied'), onPressed: on(_undo), icon: const Icon(Icons.history_rounded), label: const Text('Revenir à la version précédente')),
          ],
        ],
        if (e != null && e.stale)
          GlassCard(
            key: const Key('edit-stale'),
            tint: p.declared.withValues(alpha: 0.12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Semantics(header: true, child: Text('Aperçu à recalculer', style: t.titleMedium)),
              const SizedBox(height: Space.xs),
              Semantics(liveRegion: true, child: Text(e.message ?? '')),
              const SizedBox(height: Space.s),
              if (e.differences.isNotEmpty) ...[
                Semantics(header: true, child: Text('Ce qui a changé ailleurs', style: t.titleSmall)),
                for (final d in e.differences) Padding(padding: const EdgeInsets.only(top: Space.s), child: BeforeAfter(label: d.label, before: d.before, after: d.after)),
                const SizedBox(height: Space.m),
                Semantics(header: true, child: Text('Vos changements, à recalculer', style: t.titleSmall)),
              ],
              for (final s in e.steps) Text('• $s'),
              const SizedBox(height: Space.m),
              PrimaryAction(key: const Key('edit-rebase'), icon: Icons.refresh_rounded, label: 'Recalculer', busy: _busy, onPressed: () => _run(() => _repo.rebasePlanEdit(widget.planId))),
              const SizedBox(height: Space.s),
              OutlinedButton(onPressed: on(_discard), child: const Text('Abandonner ces changements')),
            ]),
          ),
        if (e != null && !e.stale && choice == null) KeyedSubtree(key: _preview, child: _Preview(e, onUndo: on(_undo), onDiscard: on(_discard), onSet: _busy ? null : (ref, v) => _set({ref: v}), onRepair: _busy ? null : _repair)),
        if (e == null || !e.stale) ...[
          SectionHeader(e == null ? 'Que voulez-vous changer ?' : 'Changer autre chose'),
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Column(children: [
              _Change('edit-day', Icons.event_rounded, 'Le jour', DateFormat('EEEE d MMMM', 'fr_FR').format(DateTime.parse(v.day)), on(() => _pickDay(v))),
              // L'horaire d'un événement est fixé par l'organisateur : pas de bouton qui ne mènerait à rien.
              if (!v.fixedTime) _Change('edit-time', Icons.schedule_rounded, 'L’heure de début', _hm(v.startTime), on(() => _pickTime(v.startTime, 'Heure de début', (x) => {'type': 'move', 'startTime': x}))),
              _Change('edit-departure', Icons.directions_walk_rounded, 'Partir plus tôt', 'De chez vous, pour avoir plus de marge', on(_pickDeparture)),
              _Change('edit-leave', Icons.logout_rounded, 'Quitter le lieu', 'À ${_hm(v.leaveAt)}', on(() => _pickTime(v.leaveAt, 'Heure où vous quittez le lieu', (x) => {'type': 'leave', 'at': x}))),
              _Change('edit-friends', Icons.group_add_rounded, 'Des ami·e·s', v.friends == 0 ? 'Personne pour l’instant' : plural(v.friends, 'ami·e', 'ami·e·s'), on(() => _pickFriends(v))),
              if (v.alternatives.isNotEmpty) _Change('edit-place', Icons.place_rounded, 'Le lieu', v.place, on(() => _pickPlace(v))),
              _Change('edit-mode', Icons.alt_route_rounded, 'Le transport', _modes[v.transport]?.$2 ?? 'Selon votre profil', on(() => _pickMode(v))),
              _Change('edit-message', Icons.chat_bubble_outline_rounded, 'Un message pour le groupe', (e?.actions.any((x) => x.type == 'message' && x.on) ?? false) ? 'Préparé avec ces changements' : 'Un texte à relire, jamais envoyé d’ici', on(() => _add([{'type': 'message', 'on': true}])), last: true),
            ]),
          ),
          const SectionHeader('Ce que je garde'),
          Text('Un élément gardé ne change jamais sans vous le demander.', style: TextStyle(color: p.muted)),
          const SizedBox(height: Space.s),
          GlassCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (final l in _locks.entries)
                SwitchListTile(
                  key: Key('lock-${l.key}'),
                  value: v.locks.contains(l.key),
                  onChanged: _busy ? null : (x) => _add([{'type': 'lock', 'field': l.key, 'on': x}]),
                  title: Text(l.value),
                ),
            ]),
          ),
          const SizedBox(height: Space.m),
          OutlinedButton.icon(
            key: const Key('edit-copilot'),
            onPressed: on(() => context.go('/assistant?planId=${widget.planId}')),
            icon: const Icon(Icons.auto_awesome_rounded),
            label: const Text('Le dire au Copilot'),
          ),
        ],
      ],
    );
  }
}

/// Une ligne « ce que je peux changer », avec la valeur actuelle.
class _Change extends StatelessWidget {
  final String id, title, value;
  final IconData icon;
  final VoidCallback? onTap;
  final bool last;
  const _Change(this.id, this.icon, this.title, this.value, this.onTap, {this.last = false});
  @override
  Widget build(BuildContext context) => Column(children: [
        ListTile(
          key: Key(id),
          onTap: onTap,
          leading: Icon(icon, color: context.palette.primary),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(value, style: TextStyle(color: context.palette.muted)),
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
        if (!last) const Divider(indent: 56, endIndent: Space.m),
      ]);
}

/// « Jour : samedi, puis vendredi » : lu d'une traite, compris sans la couleur.
class BeforeAfter extends StatelessWidget {
  final String label, before, after;
  const BeforeAfter({super.key, required this.label, required this.before, required this.after});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: '$label. Avant : $before. Après : $after.',
      child: ExcludeSemantics(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(Space.s),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: p.outline.withValues(alpha: 0.5))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)),
            Text('Avant : $before', style: TextStyle(color: p.muted)),
            Text('Après : $after', style: TextStyle(color: p.onSurface, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  final PlanEdit e;
  final VoidCallback? onUndo, onDiscard;
  final void Function(String ref, bool on)? onSet;
  final ValueChanged<EditRepair>? onRepair;
  const _Preview(this.e, {required this.onUndo, required this.onDiscard, required this.onSet, required this.onRepair});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final (String title, Color color, IconData icon) = switch (e.verdict) {
      'ok' => ('Possible', p.verified, Icons.check_circle_rounded),
      'refused' => ('Impossible en l’état', p.danger, Icons.block_rounded),
      _ => ('Possible, des points à confirmer', p.declared, Icons.pending_rounded),
    };
    final changed = e.rows.where((r) => r.changed).toList();
    final same = e.rows.where((r) => !r.changed).toList();
    Widget point(EditPoint x) => Padding(padding: const EdgeInsets.only(top: 2), child: Text('• ${x.text}${x.isNew ? ' (nouveau)' : ''}'));
    Widget head(String s, Color c) => Padding(padding: const EdgeInsets.only(top: Space.m), child: Semantics(header: true, child: Text(s, style: t.titleSmall?.copyWith(color: c))));
    return GlassCard(
      key: const Key('edit-preview'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Aperçu, rien n’est enregistré', style: TextStyle(color: p.muted)),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, color: color)),
          const SizedBox(width: Space.s),
          Expanded(child: Semantics(header: true, liveRegion: true, child: Text(title, style: t.titleMedium))),
        ]),
        for (final b in e.blocking) Padding(padding: const EdgeInsets.only(top: Space.s), child: Text(b, style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
        for (final (i, x) in e.repairs.indexed) ...[
          const SizedBox(height: Space.s),
          FilledButton.tonal(key: Key('repair-$i'), onPressed: onRepair == null ? null : () => onRepair!(x), child: Text(x.label, textAlign: TextAlign.center)),
        ],
        // Une seule action : « Annuler le dernier changement » suffit.
        if (e.actions.length > 1 || e.actions.any((x) => !x.on)) ...[
          head('Ce que vous demandez', p.onSurface),
          Text('Décochez une action : tout est recalculé sans elle.', style: TextStyle(color: p.muted)),
          for (final x in e.actions)
            CheckboxListTile(
              key: Key('action-${x.ref}'),
              value: x.on,
              onChanged: onSet == null ? null : (v) => onSet!(x.ref, v ?? false),
              title: Text(x.label),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
            ),
        ],
        const SizedBox(height: Space.s),
        if (changed.isEmpty) const Text('Aucun horaire ni lieu ne change : seulement ce que vous gardez.'),
        for (final r in changed) Padding(padding: const EdgeInsets.only(top: Space.s), child: BeforeAfter(key: Key('row-${r.field}'), label: r.label, before: r.before, after: r.after)),
        if (e.rows.any((r) => r.locked)) ...[
          const SizedBox(height: Space.s),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.lock_rounded, size: 18, color: p.primary),
            const SizedBox(width: Space.s),
            Expanded(child: Text('Vous gardez : ${e.rows.where((r) => r.locked).map((r) => '${r.label.toLowerCase()} (${r.after})').join(', ')}.', key: const Key('edit-locked'))),
          ]),
        ],
        if (e.effects.isNotEmpty) ...[head('Ce que cela entraîne', p.onSurface), for (final x in e.effects) Padding(padding: const EdgeInsets.only(top: 2), child: Text('• $x'))],
        if (e.groupText != null) ...[
          head('Message pour le groupe', p.onSurface),
          Text('« ${e.groupText} »', key: const Key('edit-group-text')),
          Text('Vous le relirez et l’enverrez vous-même. Rien n’est envoyé en appliquant.', style: TextStyle(color: p.muted)),
        ],
        if (e.conflicts.isNotEmpty) ...[head('Dans votre planning au même moment', p.danger), for (final c in e.conflicts) point(c)],
        if (e.uncertain.isNotEmpty) ...[head('À confirmer', p.declared), for (final c in e.uncertain) point(c)],
        const SizedBox(height: Space.m),
        for (final n in e.notes) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Text(n, style: TextStyle(color: p.muted))),
        if (same.isNotEmpty)
          MoreContent(always: true, about: 'ce qui ne change pas', children: [
            for (final r in same) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Text('${r.label} : ${r.after}')),
          ]),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(key: const Key('edit-undo'), onPressed: onUndo, icon: const Icon(Icons.undo_rounded), label: const Text('Annuler le dernier changement')),
        if (e.steps.length > 1) TextButton(key: const Key('edit-discard'), onPressed: onDiscard, child: Text('Abandonner les ${e.steps.length} changements')),
      ]),
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  final EditChoice choice;
  final bool busy;
  final ValueChanged<List<_Op>> onPick;
  final VoidCallback onKeep;
  const _ChoiceCard(this.choice, {required this.busy, required this.onPick, required this.onKeep});
  @override
  Widget build(BuildContext context) => GlassCard(
        key: const Key('edit-choice'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, liveRegion: true, child: Text(choice.question, style: Theme.of(context).textTheme.titleMedium)),
          for (final o in choice.options) ...[
            const SizedBox(height: Space.s),
            FilledButton.tonal(onPressed: busy ? null : () => onPick(o.ops), child: Text(o.label, textAlign: TextAlign.center)),
          ],
          const SizedBox(height: Space.s),
          OutlinedButton(key: const Key('edit-keep'), onPressed: busy ? null : onKeep, child: Text(choice.options.isEmpty ? 'D’accord' : 'Ne rien changer')),
        ]),
      );
}

/// Message préparé : à relire dans la discussion choisie, à copier, ou à écarter. Aucun bouton ne l'envoie.
class PreparedMessage extends ConsumerWidget {
  final PendingMessage message;
  final VoidCallback? onDrop;
  const PreparedMessage(this.message, {super.key, required this.onDrop});

  Future<void> _open(BuildContext context, WidgetRef ref, MessageGroup g) async {
    final draft = ref.read(chatDraftsProvider).putIfAbsent('group:${g.id}', ChatDraft.new);
    final busy = draft.text.trim().isNotEmpty && draft.text != message.text;
    if (busy && !await confirmAction(context, title: 'Remplacer votre texte en cours ?', body: 'Vous aviez commencé à écrire dans ce groupe : « ${draft.text} »', action: 'Remplacer')) return;
    draft
      ..text = message.text
      ..clientId = null
      ..seed = message.clientId;
    if (context.mounted) context.push('/together/groups/${g.id}/chat');
  }

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final id = await showActionSheet<String>(context, title: 'Dans quel groupe ?', actions: [for (final g in message.groups) (Icons.groups_rounded, g.name, null, g.id)]);
    final g = message.groups.where((x) => x.id == id).firstOrNull;
    if (g != null && context.mounted) await _open(context, ref, g);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final one = message.groups.length == 1 ? message.groups.single : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: GlassCard(
        key: const Key('prepared-message'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text('Message prêt, pas envoyé', style: Theme.of(context).textTheme.titleMedium)),
          const SizedBox(height: Space.xs),
          Text('« ${message.text} »'),
          const SizedBox(height: Space.s),
          if (message.groups.isEmpty)
            Text('Vous n’avez pas de groupe où écrire. Vous pouvez copier ce texte.', style: TextStyle(color: p.muted))
          else
            FilledButton.tonalIcon(
              key: const Key('message-open'),
              onPressed: () => one != null ? _open(context, ref, one) : _choose(context, ref),
              icon: const Icon(Icons.edit_note_rounded),
              label: Text(one != null ? 'Relire dans « ${one.name} »' : 'Choisir le groupe et relire', textAlign: TextAlign.center),
            ),
          const SizedBox(height: Space.s),
          OutlinedButton.icon(
            key: const Key('message-copy'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: message.text));
              if (context.mounted) showMessage(context, 'Texte copié');
            },
            icon: const Icon(Icons.copy_rounded),
            label: const Text('Copier le texte'),
          ),
          const SizedBox(height: Space.xs),
          TextButton(key: const Key('message-drop'), onPressed: onDrop, child: const Text('Ne pas envoyer ce message')),
        ]),
      ),
    );
  }
}

class _Done extends StatelessWidget {
  final Plan plan;
  final int friends;
  final Widget? message;
  final String? error;
  const _Done(this.plan, this.friends, {this.message, this.error});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
        GlassCard(
          key: const Key('edit-done'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, liveRegion: true, child: Text(plan.replacesId == null ? 'Brouillon à jour' : 'Nouveau brouillon prêt', style: Theme.of(context).textTheme.titleLarge)),
            const SizedBox(height: Space.xs),
            Text(plan.title),
            const SizedBox(height: Space.s),
            Text(plan.replacesId == null ? 'Votre planning n’a pas changé. Validez le plan quand il vous convient.' : 'Votre plan validé reste dans votre planning jusqu’à ce que vous validiez ce brouillon.'),
            const SizedBox(height: Space.m),
            PrimaryAction(
              icon: Icons.auto_awesome_rounded,
              label: 'Ouvrir le plan',
              // Même plan juste dessous : on y revient, sans l'empiler une seconde fois.
              onPressed: () => plan.replacesId == null && context.canPop() ? context.pop() : context.pushReplacement('/plans/${plan.id}'),
            ),
            if (friends > 0) ...[
              const SizedBox(height: Space.s),
              OutlinedButton.icon(
                key: const Key('edit-invite'),
                onPressed: () => context.push('/together/meet', extra: MeetDraft.fromPlan(plan)),
                icon: const Icon(Icons.group_add_rounded),
                label: Text('Préparer l’invitation (${plural(friends, 'ami·e', 'ami·e·s')})', textAlign: TextAlign.center),
              ),
              const SizedBox(height: Space.xs),
              const Text('Rien n’a été envoyé.'),
            ],
          ]),
        ),
        const SizedBox(height: Space.m),
        if (error != null) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Semantics(liveRegion: true, child: Text(error!, style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600)))),
        ?message,
      ]);
}
