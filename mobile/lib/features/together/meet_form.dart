import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/models.dart' show Plan;
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'chat_pane.dart' show newTogetherClientId;
import 'outing_form.dart' show PlaceBrief, pickTogetherDateTime, pickTogetherPlace;
import 'widgets.dart';

/// Point de départ du formulaire, par exemple mon plan. Le plan lui-même n'est jamais montré au groupe.
class MeetDraft {
  final String? planId, title, location;
  final TogetherPlace? place;
  final DateTime? startAt;
  const MeetDraft({this.planId, this.title, this.location, this.place, this.startAt});
  factory MeetDraft.fromPlan(Plan plan) {
    final p = plan.place;
    return MeetDraft(
      planId: plan.id, startAt: plan.date,
      // Titre neutre : celui du plan peut contenir une information personnelle.
      title: p == null ? null : 'Sortie : ${p.name}'.characters.take(80).toString(),
      location: p?.name,
      place: p == null || p.virtualVenue ? null : TogetherPlace(id: p.placeId, name: p.name, city: '', isDemo: p.isDemo, accessLevel: p.accessLevel),
    );
  }
}

String slotText(MeetSlot s) => s.endAt == null ? togetherDate(s.startAt) : '${togetherDate(s.startAt)}, jusqu’à ${TimeOfDay.fromDateTime(s.endAt!).hour.toString().padLeft(2, '0')}:${s.endAt!.minute.toString().padLeft(2, '0')}';

/// Proposer au moins deux créneaux ou deux lieux. Rien ne part avant l'aperçu.
class MeetFormScreen extends ConsumerStatefulWidget {
  final String? groupId;
  final MeetDraft draft;
  const MeetFormScreen({super.key, this.groupId, this.draft = const MeetDraft()});
  @override
  ConsumerState<MeetFormScreen> createState() => _MeetFormState();
}

class _MeetFormState extends ConsumerState<MeetFormScreen> with BusyAction {
  late String? _group = widget.groupId;
  late final _title = TextEditingController(text: widget.draft.title ?? '');
  late final _place = TextEditingController(text: widget.draft.location ?? '');
  late TogetherPlace? _linked = widget.draft.place;
  int? _hours;
  late final List<MeetSlot> _slots = [
    if (widget.draft.startAt case final d? when d.isAfter(DateTime.now()) && (widget.draft.location ?? '').isNotEmpty) MeetSlot(startAt: d, label: widget.draft.location!, place: widget.draft.place),
  ];
  String? _clientId, _error;
  /// Groupes où je peux proposer ; seulement si aucun n'est déjà choisi.
  late final Live<List<TogetherGroup>> _groups = Live(() async => widget.groupId != null ? const [] : [for (final g in await ref.read(repositoryProvider).togetherGroups()) if (g.state == 'ACTIVE' && g.canPropose) g]);

  @override
  void initState() {
    super.initState();
    _groups.reload();
  }

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    _groups.dispose();
    super.dispose();
  }

  void _edit(VoidCallback change) => setState(() {
        change();
        _clientId = null;
        _error = null;
      });

  Future<void> _addDate() async {
    final d = await pickTogetherDateTime(context, initial: _slots.lastOrNull?.startAt ?? widget.draft.startAt);
    if (d == null || !mounted) return;
    if (!d.isAfter(DateTime.now())) return setState(() => _error = 'Choisissez un jour et une heure à venir.');
    final slot = MeetSlot(startAt: d, endAt: _hours == null ? null : d.add(Duration(hours: _hours!)), label: _place.text.trim(), place: _linked);
    if (_slots.any(slot.same)) return setState(() => _error = 'Ce créneau existe déjà.');
    _edit(() => _slots.add(slot));
  }

  Future<void> _preview() async {
    final group = _group!, title = _title.text.trim();
    MeetPreview? preview;
    if (!await run((r) async => preview = await r.previewMeet(group, title, _slots), onError: (e) => setState(() => _error = e.message)) || !mounted) return;
    final send = await showAppSheet<bool>(context, title: 'Ce que le groupe verra', builder: (ctx) => _Preview(preview!));
    if (send != true || !mounted) return;
    String? id;
    if (await run((r) async => id = await r.createMeet(group, _clientId ??= newTogetherClientId(), title, _slots, planId: widget.draft.planId), onError: (e) => setState(() => _error = e.message)) && mounted) {
      context.pushReplacement('/together/groups/$group/meets/$id');
    }
  }

  Widget _groupPicker(List<TogetherGroup> groups) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader('Avec quel groupe ?'),
        if (groups.isEmpty) ...[
          const Text('Vous n’organisez encore aucun groupe. Créez-en un, invitez vos contacts, puis revenez ici.'),
          const SizedBox(height: Space.s),
          OutlinedButton.icon(onPressed: () async {
            await context.push('/together/groups/new');
            if (mounted) await _groups.reload(quiet: true);
          }, icon: const Icon(Icons.group_add_rounded), label: const Text('Créer un groupe')),
        ],
        RadioGroup<String>(
          groupValue: _group,
          onChanged: (v) => _edit(() => _group = v),
          child: Column(children: [for (final g in groups) RadioListTile<String>(contentPadding: EdgeInsets.zero, value: g.id, title: Text(g.name), subtitle: Text(plural(g.memberCount, 'membre')))]),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final placed = _linked != null || _place.text.trim().length >= 2;
    final ready = !busy && _group != null && _slots.length >= 2 && _title.text.trim().length >= 3;
    return Scaffold(
      appBar: AppBar(title: const Text('Créneaux')),
      body: LiveView<List<TogetherGroup>>(live: _groups, loadingLabel: 'Chargement de vos groupes', builder: (context, groups) => ListView(padding: const EdgeInsets.all(Space.m), children: [
        const Text('Proposez au moins deux créneaux. Chacun dira quand il peut, sans donner de raison.'),
        if (widget.draft.planId != null) Text('Votre plan reste privé : le groupe ne voit que ce que vous écrivez ici.', style: TextStyle(color: p.muted)),
        if (widget.groupId == null) _groupPicker(groups),
        const SizedBox(height: Space.m),
        TextField(controller: _title, enabled: !busy, maxLength: 80, onChanged: (_) => _edit(() {}), textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Activité')),
        const SectionHeader('Créneaux proposés'),
        if (_slots.length < 2) Text(_slots.isEmpty ? 'Ajoutez-en au moins deux.' : 'Ajoutez-en encore un.', style: TextStyle(color: p.muted)),
        for (final s in _slots) Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(padding: const EdgeInsets.only(left: Space.m), child: Row(children: [
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: Space.s), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(slotText(s), style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(s.label),
            ]))),
            IconButton(tooltip: 'Retirer ${slotText(s)}, ${s.label}', onPressed: busy ? null : () => _edit(() => _slots.remove(s)), icon: const Icon(Icons.close_rounded)),
          ])),
        ),
        const SizedBox(height: Space.s),
        TextField(controller: _place, enabled: !busy, maxLength: 120, onChanged: (_) => _edit(() => _linked = null), decoration: const InputDecoration(labelText: 'Lieu public')),
        if (_linked != null) PlaceBrief(_linked) else Text('Sans fiche, l’accès et le trajet ne peuvent pas être vérifiés.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(onPressed: busy ? null : () async {
          final place = await pickTogetherPlace(context);
          if (place != null && mounted) _edit(() { _linked = place; _place.text = place.name; });
        }, icon: const Icon(Icons.accessible_forward_rounded), label: const Text('Chercher une fiche de lieu')),
        const SizedBox(height: Space.m),
        const Text('Durée sur place'),
        const SizedBox(height: Space.s),
        Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          for (final h in const [null, 1, 2, 3, 4]) ChoiceChip(
            showCheckmark: false, selected: _hours == h, label: Text(h == null ? 'Je ne sais pas' : '$h h'),
            labelStyle: TextStyle(color: _hours == h ? p.onPrimary : p.onSurface), onSelected: busy ? null : (_) => setState(() => _hours = h),
          ),
        ]),
        const SizedBox(height: Space.m),
        FilledButton.tonalIcon(key: const Key('add-slot'), onPressed: busy || !placed || _slots.length >= 6 ? null : _addDate, icon: const Icon(Icons.add_rounded), label: const Text('Ajouter une date')),
        if (_error != null) InlineError(_error!),
      ])),
      bottomNavigationBar: BottomAction(icon: Icons.visibility_rounded, label: busy ? 'Un instant…' : 'Voir l’aperçu', onPressed: ready ? _preview : null),
    );
  }
}

class _Preview extends StatelessWidget {
  final MeetPreview preview;
  const _Preview(this.preview);
  @override
  Widget build(BuildContext context) {
    final m = preview.meet;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(m.title, style: Theme.of(context).textTheme.titleMedium),
      if (m.author != null) Text('Proposé par ${m.author!.alias}'),
      for (final o in m.options) Padding(padding: const EdgeInsets.only(top: Space.s), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(slotText(o), style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(o.label),
        PlaceBrief(o.place),
      ])),
      const SizedBox(height: Space.m),
      Text(preview.readers.isEmpty ? 'Personne n’a encore rejoint le groupe.' : 'Le verront : ${preview.readers.join(', ')}, et les personnes qui rejoindront le groupe.'),
      const Text('Vos besoins, votre planning et votre plan ne sont pas envoyés.'),
      const SizedBox(height: Space.m),
      PrimaryAction(key: const Key('send-meet'), label: 'Envoyer au groupe', onPressed: () => Navigator.pop(context, true)),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Modifier')),
    ]);
  }
}
