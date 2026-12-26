import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'life_providers.dart';
import 'life_screen.dart' show confirmPrescribed, isoDate;
import 'life_widgets.dart';
import '../profile/needs_consent.dart';

/// Routines récurrentes : soins, aides humaines, routines personnelles, avec exceptions.
class RoutinesScreen extends ConsumerWidget {
  const RoutinesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(routinesProvider);
    final p = context.palette;
    Future<void> edit([LifeRoutine? r]) async {
      final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => RoutineForm(existing: r));
      if (ok == true) ref.invalidate(routinesProvider);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Routines')),
      floatingActionButton: FloatingActionButton.extended(onPressed: edit, icon: const Icon(Icons.add_rounded), label: const Text('Nouvelle routine')),
      body: AsyncView<List<LifeRoutine>>(
        value: data,
        onRetry: () => ref.invalidate(routinesProvider),
        builder: (items) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 96), children: [
          Text('Soins, passages d’aides, routines du quotidien : ils se répètent automatiquement. Les soins prescrits ne sont jamais déplacés par l’application.', style: TextStyle(color: p.muted)),
          if (items.isEmpty)
            const EmptyState(icon: Icons.repeat_rounded, title: 'Aucune routine', body: 'Ajoutez par exemple un soin chaque lundi et jeudi, ou une aide au lever chaque jour.'),
          for (final r in items)
            Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: GlassCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: Icon(r.prescribed ? Icons.medical_services_rounded : eventCategoryIcons[r.category] ?? Icons.repeat_rounded, color: r.isFixed ? p.accent : p.primary),
                  title: Text(r.title),
                  subtitle: Text([
                    '${r.recurrenceLabel}, ${r.startTime} (${minutesLabel(r.durationMinutes)})',
                    if (r.prescribed) 'soin prescrit',
                    if (r.helperName != null) 'avec ${r.helperName}',
                    if (r.exceptions.isNotEmpty) plural(r.exceptions.length, 'exception'),
                    if (r.endsOn != null) 'jusqu’au ${r.endsOn!.split('-').reversed.join('/')}',
                  ].join(' · ')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => edit(r),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class RoutineForm extends ConsumerStatefulWidget {
  final LifeRoutine? existing;
  const RoutineForm({super.key, this.existing});
  @override
  ConsumerState<RoutineForm> createState() => _RoutineFormState();
}

class _RoutineFormState extends ConsumerState<RoutineForm> {
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late String _category = widget.existing?.category ?? 'ROUTINE';
  late bool _prescribed = widget.existing?.prescribed ?? false;
  late bool _fixed = widget.existing?.isFixed ?? true;
  late String _freq = widget.existing?.freq ?? 'WEEKLY';
  late int _interval = widget.existing?.interval ?? 1;
  late final Set<int> _days = {...?widget.existing?.byWeekday};
  late int _monthDay = widget.existing?.byMonthDay ?? DateTime.now().day;
  late String _start = widget.existing?.startTime ?? '09:00';
  late int _duration = widget.existing?.durationMinutes ?? 60;
  late DateTime _startsOn = widget.existing != null ? DateTime.parse(widget.existing!.startsOn) : DateTime.now();
  late DateTime? _endsOn = widget.existing?.endsOn == null ? null : DateTime.parse(widget.existing!.endsOn!);
  late String? _helperId = widget.existing?.helperId;
  late int _prep = widget.existing?.prepMinutes ?? 0;
  late List<int> _reminders = widget.existing?.reminderMinutes ?? [60];
  bool _busy = false;
  String? _error;

  Future<void> _save({bool confirm = false}) async {
    if (_title.text.trim().isEmpty) return setState(() => _error = 'Donnez un titre.');
    if (_freq == 'WEEKLY' && _days.isEmpty) return setState(() => _error = 'Choisissez au moins un jour.');
    setState(() {
      _busy = true;
      _error = null;
    });
    final body = {
      'title': _title.text.trim(),
      'category': _category,
      'prescribed': _category == 'CARE' && _prescribed,
      'isFixed': _fixed,
      'freq': _freq,
      'interval': _interval,
      'byWeekday': _freq == 'WEEKLY' ? (_days.toList()..sort()) : <int>[],
      'byMonthDay': _freq == 'MONTHLY' ? _monthDay : null,
      'startTime': _start,
      'durationMinutes': _duration,
      'startsOn': isoDate(_startsOn),
      'endsOn': _endsOn == null ? null : isoDate(_endsOn!),
      'helperId': _helperId,
      'prepMinutes': _prep,
      'reminderMinutes': _reminders,
    };
    try {
      if (revealsCare(body) && !await ensureNeedsConsent(context, ref)) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = consentMissing;
          });
        }
        return;
      }
      await ref.read(repositoryProvider).saveRoutine(body, id: widget.existing?.id, confirmPrescribed: confirm);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      final err = ApiException.from(e);
      if (!mounted) return;
      setState(() => _busy = false);
      if (err.code == 'prescribed_confirmation_required' && mounted && await confirmPrescribed(context, err.message)) return _save(confirm: true);
      if (mounted) setState(() => _error = err.message);
    }
  }

  Future<void> _delete() async {
    final sure = await confirmAction(context,
        title: 'Supprimer cette routine ?', body: '« ${widget.existing!.title} » disparaîtra de tout votre planning, avec ses rappels. Pour un seul jour, choisissez plutôt « Pas cette fois » depuis le planning.', action: 'Supprimer');
    if (!sure || !mounted) return;
    final repo = ref.read(repositoryProvider);
    try {
      await repo.deleteRoutine(widget.existing!.id);
    } catch (e) {
      final err = ApiException.from(e);
      if (err.code == 'prescribed_confirmation_required' && mounted && await confirmPrescribed(context, err.message)) {
        try {
          await repo.deleteRoutine(widget.existing!.id, confirmPrescribed: true);
        } catch (e) {
          if (mounted) setState(() => _error = ApiException.from(e).message);
          return;
        }
      } else {
        if (mounted) setState(() => _error = err.message);
        return;
      }
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final helpers = ref.watch(helpersProvider).value ?? const <HelperPerson>[];
    const order = [1, 2, 3, 4, 5, 6, 0];
    final auto = _category == 'CARE' || _category == 'HUMAN_AID' || _prescribed;
    return UnsavedGuard(
      value: () => '${_title.text}|$_category|$_prescribed|$_fixed|$_freq|$_interval|$_days|$_monthDay|$_start|$_duration|$_startsOn|$_endsOn|$_helperId|$_prep|$_reminders',
      child: Padding(
      padding: EdgeInsets.fromLTRB(Space.m, 0, Space.m, MediaQuery.viewInsetsOf(context).bottom + Space.m),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text(widget.existing == null ? 'Nouvelle routine' : 'Modifier la routine', style: Theme.of(context).textTheme.titleLarge)),
          const SizedBox(height: Space.m),
          TextField(controller: _title, decoration: const InputDecoration(labelText: 'Titre (ex. Kiné, Aide au lever)')),
          const SizedBox(height: Space.m),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Catégorie'),
            items: [for (final e in eventCategoryLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          if (_category == 'CARE')
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _prescribed, onChanged: (v) => setState(() => _prescribed = v), title: const Text('Soin prescrit'), subtitle: const Text('Jamais déplacé ni annulé sans votre confirmation explicite.')),
          const SizedBox(height: Space.s),
          SegmentChoice<String>(
            options: const [('DAILY', 'Jour'), ('WEEKLY', 'Semaine'), ('MONTHLY', 'Mois')],
            selected: _freq,
            onChanged: (v) => setState(() => _freq = v),
          ),
          const SizedBox(height: Space.s),
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: _interval,
            decoration: const InputDecoration(labelText: 'Fréquence'),
            items: [
              for (final n in [1, 2, 3, 4])
                DropdownMenuItem(value: n, child: Text(n == 1 ? (_freq == 'DAILY' ? 'Chaque jour' : _freq == 'WEEKLY' ? 'Chaque semaine' : 'Chaque mois') : (_freq == 'DAILY' ? 'Tous les $n jours' : _freq == 'WEEKLY' ? 'Une semaine sur $n' : 'Tous les $n mois'))),
            ],
            onChanged: (v) => setState(() => _interval = v ?? 1),
          ),
          if (_freq == 'WEEKLY') ...[
            const SizedBox(height: Space.s),
            Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
              for (final d in order)
                FilterChip(
                  label: Text(weekdayShort[d]),
                  tooltip: weekdayLong[d],
                  selected: _days.contains(d),
                  labelStyle: TextStyle(color: _days.contains(d) ? context.palette.onPrimary : context.palette.onSurface),
                  onSelected: (on) => setState(() => on ? _days.add(d) : _days.remove(d)),
                ),
            ]),
          ],
          if (_freq == 'MONTHLY') ...[
            const SizedBox(height: Space.s),
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: _monthDay,
              decoration: const InputDecoration(labelText: 'Jour du mois', helperText: 'Un 31 devient le dernier jour des mois plus courts.'),
              items: [for (var d = 1; d <= 31; d++) DropdownMenuItem(value: d, child: Text('Le $d'))],
              onChanged: (v) => setState(() => _monthDay = v ?? 1),
            ),
          ],
          const SizedBox(height: Space.s),
          Row(children: [
            Expanded(child: TimeButton(label: 'Début', value: _start, onChanged: (v) => setState(() => _start = v))),
            const SizedBox(width: Space.s),
            Expanded(
              child: DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: [15, 30, 45, 60, 90, 120, 180, 240].contains(_duration) ? _duration : 60,
                decoration: const InputDecoration(labelText: 'Durée'),
                items: [for (final m in [15, 30, 45, 60, 90, 120, 180, 240]) DropdownMenuItem(value: m, child: Text(minutesLabel(m)))],
                onChanged: (v) => setState(() => _duration = v ?? 60),
              ),
            ),
          ]),
          const SizedBox(height: Space.s),
          OutlinedButton.icon(
            icon: const Icon(Icons.event_rounded),
            label: Text('À partir du ${dayLabel(_startsOn)}'),
            onPressed: () async {
              final d = await showDatePicker(context: context, initialDate: _startsOn, firstDate: DateTime(2020), lastDate: DateTime(2100), initialEntryMode: DatePickerEntryMode.calendarOnly);
              if (d != null) setState(() => _startsOn = d);
            },
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.event_busy_rounded),
            label: Text(_endsOn == null ? 'Sans date de fin' : 'Jusqu’au ${dayLabel(_endsOn!)}'),
            onPressed: () async {
              final d = await showDatePicker(context: context, initialDate: _endsOn ?? _startsOn, firstDate: _startsOn, lastDate: DateTime(2100), initialEntryMode: DatePickerEntryMode.calendarOnly);
              if (d != null) setState(() => _endsOn = d);
            },
          ),
          if (_endsOn != null) TextButton(onPressed: () => setState(() => _endsOn = null), child: const Text('Retirer la date de fin')),
          const SizedBox(height: Space.s),
          DropdownButtonFormField<String?>(
            isExpanded: true,
            initialValue: helpers.any((h) => h.id == _helperId) ? _helperId : null,
            decoration: const InputDecoration(labelText: 'Aide humaine (facultatif)'),
            items: [const DropdownMenuItem<String?>(value: null, child: Text('Personne')), for (final h in helpers) DropdownMenuItem<String?>(value: h.id, child: Text(h.name))],
            onChanged: (v) => setState(() => _helperId = v),
          ),
          const SizedBox(height: Space.s),
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: prepChoices.containsKey(_prep) ? _prep : 0,
            decoration: const InputDecoration(labelText: 'Temps de préparation avant'),
            items: [for (final e in prepChoices.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _prep = v ?? 0),
          ),
          const SizedBox(height: Space.s),
          ReminderPicker(value: _reminders, onChanged: (v) => setState(() => _reminders = v)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: auto || _fixed,
            onChanged: auto ? null : (v) => setState(() => _fixed = v),
            title: const Text('Non déplaçable'),
          ),
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger))),
          FilledButton(onPressed: _busy ? null : () => _save(), child: const Text('Enregistrer')),
          if (widget.existing != null) ...[
            const SizedBox(height: Space.s),
            OutlinedButton.icon(icon: Icon(Icons.delete_outline_rounded, color: context.palette.danger), label: Text('Supprimer la routine', style: TextStyle(color: context.palette.danger)), onPressed: _busy ? null : _delete),
          ],
        ]),
      ),
      ),
    );
  }
}
