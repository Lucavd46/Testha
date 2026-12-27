import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'life_providers.dart';
import 'life_widgets.dart';
import '../profile/needs_consent.dart';

/// Aides humaines et accompagnateurs, avec leurs disponibilités DÉCLARÉES et leurs absences.
class HelpersScreen extends ConsumerWidget {
  const HelpersScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(helpersProvider);
    final p = context.palette;
    Future<void> edit([HelperPerson? h]) async {
      final ok = await showAppSheet<bool>(context, form: true, title: h?.name ?? 'Nouvelle personne', builder: (_) => HelperForm(existing: h));
      if (ok == true) ref.invalidate(helpersProvider);
    }

    return Scaffold(
      appBar: AppBar(title: const BarTitle('Aides et accompagnateurs')),
      bottomNavigationBar: BottomActionBar(children: [PrimaryAction(onPressed: edit, icon: Icons.person_add_rounded, label: 'Ajouter')]),
      body: AsyncView<List<HelperPerson>>(
        value: data,
        onRetry: () => ref.invalidate(helpersProvider),
        builder: (items) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m), children: [
          Text('Les disponibilités sont celles que vous indiquez : l’application ne les devine jamais et ne contacte personne. Ces informations restent privées et chiffrées.', style: TextStyle(color: p.muted)),
          if (items.isEmpty) const EmptyState(icon: Icons.handshake_rounded, title: 'Personne pour l’instant', body: 'Ajoutez une aide à domicile, une auxiliaire de vie, un proche qui vous accompagne…'),
          for (final h in items)
            Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: GlassCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: Icon(Icons.person_rounded, color: p.primary),
                  title: Text(h.name),
                  subtitle: Text([
                    helperRoleLabels[h.role] ?? h.role,
                    h.availabilities.isEmpty ? 'disponibilités non renseignées' : h.availabilities.map((a) => '${weekdayShort[a.weekday]} ${a.startTime}–${a.endTime}').join(', '),
                    if (h.absences.isNotEmpty) plural(h.absences.length, 'absence'),
                  ].join(' · ')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => edit(h),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class HelperForm extends ConsumerStatefulWidget {
  final HelperPerson? existing;
  const HelperForm({super.key, this.existing});
  @override
  ConsumerState<HelperForm> createState() => _HelperFormState();
}

class _HelperFormState extends ConsumerState<HelperForm> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _phone = TextEditingController(text: widget.existing?.phone ?? '');
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  late String _role = widget.existing?.role ?? 'HOME_AIDE';
  late final List<({int weekday, String startTime, String endTime})> _slots = [...?widget.existing?.availabilities];
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    if (_busy) return;
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Indiquez un nom ou un prénom.');
    if (_slots.any((s) => s.startTime.compareTo(s.endTime) >= 0)) return setState(() => _error = 'Chaque disponibilité doit finir après son début.');
    setState(() => _busy = true);
    try {
      if (!await ensureNeedsConsent(context, ref)) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = consentMissing;
          });
        }
        return;
      }
      await ref.read(repositoryProvider).saveHelper({
        'name': _name.text.trim(),
        'role': _role,
        'phone': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        'availabilities': [for (final s in _slots) {'weekday': s.weekday, 'startTime': s.startTime, 'endTime': s.endTime}],
      }, id: widget.existing?.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = ApiException.from(e).message;
      });
    }
  }

  /// Suppression : l'échec reste affiché, la fiche ne se ferme que si c'est vraiment fait.
  Future<void> _remove(Future<void> Function(Repository r) action, {bool close = true}) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      await action(ref.read(repositoryProvider));
      ref.invalidate(helpersProvider);
      if (!mounted) return;
      if (close) return Navigator.pop(context, true);
      setState(() => _busy = false);
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = ApiException.from(e).message; });
    }
  }

  Future<void> _addAbsence() async {
    final range = await showDateRangePicker(context: context, firstDate: DateTime.now().subtract(const Duration(days: 1)), lastDate: DateTime.now().add(const Duration(days: 365)));
    if (range == null) return;
    try {
      await ref.read(repositoryProvider).addAbsence(widget.existing!.id, range.start, range.end.add(const Duration(days: 1)), null);
      ref.invalidate(helpersProvider);
      // La fiche reste ouverte : les autres changements en cours ne sont pas perdus.
      if (mounted) showDone(context, 'Absence ajoutée');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = ApiException.from(e).message);
    }
  }

  Widget _times(int i) {
    final s = _slots[i];
    final day = weekdayLong[s.weekday];
    return Row(children: [
      Expanded(child: TimeButton(label: '', value: s.startTime, semanticLabel: 'début, $day, disponibilité ${i + 1}', onChanged: (v) => setState(() => _slots[i] = (weekday: s.weekday, startTime: v, endTime: s.endTime)))),
      const SizedBox(width: 4),
      Expanded(child: TimeButton(label: '', value: s.endTime, semanticLabel: 'fin, $day, disponibilité ${i + 1}', onChanged: (v) => setState(() => _slots[i] = (weekday: s.weekday, startTime: s.startTime, endTime: v)))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    const order = [1, 2, 3, 4, 5, 6, 0];
    // Lues dans la liste à jour : une absence ajoutée apparaît sans fermer la fiche.
    final absences = ref.watch(helpersProvider).value?.where((h) => h.id == widget.existing?.id).firstOrNull?.absences ?? widget.existing?.absences ?? const [];
    // Texte agrandi ou écran étroit : le jour passe au-dessus des heures, aucun champ n'est coupé.
    final stacked = MediaQuery.textScalerOf(context).scale(14) >= 18 || MediaQuery.sizeOf(context).width < 400;
    return UnsavedGuard(
      value: () => '${_name.text}|${_phone.text}|${_notes.text}|$_role|$_slots',
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nom ou prénom')),
          const SizedBox(height: Space.m),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _role,
            decoration: const InputDecoration(labelText: 'Rôle'),
            items: [for (final e in helperRoleLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _role = v ?? _role),
          ),
          const SizedBox(height: Space.m),
          TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone', helperText: 'Facultatif')),
          const SizedBox(height: Space.m),
          TextField(controller: _notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes', helperText: 'Facultatif')),
          SectionHeader('Disponibilités', trailing: TextButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('Ajouter'),
            onPressed: () => setState(() => _slots.add((weekday: 1, startTime: '09:00', endTime: '12:00'))),
          )),
          if (_slots.isEmpty) Text('Non renseignées : l’application ne supposera rien.', style: TextStyle(color: context.palette.muted)),
          for (var i = 0; i < _slots.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: Column(children: [
                Row(children: [
                  Expanded(
                    flex: 3,
                    child: DropdownButtonFormField<int>(
                      isExpanded: true,
                      initialValue: _slots[i].weekday,
                      decoration: const InputDecoration(labelText: 'Jour'),
                      items: [for (final d in order) DropdownMenuItem(value: d, child: Text(weekdayLong[d]))],
                      onChanged: (v) => setState(() => _slots[i] = (weekday: v ?? 1, startTime: _slots[i].startTime, endTime: _slots[i].endTime)),
                    ),
                  ),
                  if (!stacked) ...[const SizedBox(width: 4), Expanded(flex: 4, child: _times(i))],
                  IconButton(tooltip: 'Retirer la disponibilité ${i + 1}, ${weekdayLong[_slots[i].weekday]}', icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _slots.removeAt(i))),
                ]),
                if (stacked) ...[const SizedBox(height: Space.xs), _times(i)],
              ]),
            ),
          if (widget.existing != null) ...[
            SectionHeader('Absences', trailing: TextButton.icon(icon: const Icon(Icons.add_rounded), label: const Text('Déclarer'), onPressed: _addAbsence)),
            if (absences.isEmpty) Text('Aucune absence déclarée.', style: TextStyle(color: context.palette.muted)),
            for (final a in absences)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.beach_access_rounded),
                title: Text('Du ${dayLabel(a.startAt)} au ${dayLabel(a.endAt.subtract(const Duration(minutes: 1)))}'),
                subtitle: a.note == null ? null : Text(a.note!),
                trailing: IconButton(
                  tooltip: 'Retirer l’absence du ${dayLabel(a.startAt)}',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: _busy ? null : () => _remove((r) => r.deleteAbsence(widget.existing!.id, a.id), close: false),
                ),
              ),
          ],
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger))),
          const SizedBox(height: Space.s),
          FilledButton(onPressed: _busy ? null : _save, child: const Text('Enregistrer')),
          if (widget.existing != null) ...[
            const SizedBox(height: Space.s),
            OutlinedButton.icon(
              icon: Icon(Icons.delete_outline_rounded, color: context.palette.danger),
              label: Text('Supprimer', style: TextStyle(color: context.palette.danger)),
              onPressed: _busy ? null : () async {
                final sure = await confirmAction(context,
                    title: 'Supprimer ${widget.existing!.name} ?', body: 'Ses disponibilités et ses absences seront effacées. Cette personne ne sera pas prévenue.', action: 'Supprimer');
                if (sure && mounted) await _remove((r) => r.deleteHelper(widget.existing!.id));
              },
            ),
          ],
      ]),
    );
  }
}
