import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

DateTime _startOfWeek(DateTime d) {
  final day = DateTime(d.year, d.month, d.day);
  return day.subtract(Duration(days: (day.weekday + 6) % 7)); // lundi
}

class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});
  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  DateTime _week = _startOfWeek(DateTime.now());

  void _reload() {
    ref.invalidate(calendarProvider(_week));
    ref.invalidate(homeProvider);
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(calendarProvider(_week));
    final end = _week.add(const Duration(days: 6));
    return Scaffold(
      appBar: AppBar(title: const Text('Planning')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => EventForm(day: _week));
          if (ok == true) _reload();
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Ajouter'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.s),
          child: Row(children: [
            IconButton(tooltip: 'Semaine précédente', icon: const Icon(Icons.chevron_left_rounded), onPressed: () => setState(() => _week = _week.subtract(const Duration(days: 7)))),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text('Semaine du ${_week.day}/${_week.month} au ${end.day}/${end.month}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              ),
            ),
            IconButton(tooltip: 'Semaine suivante', icon: const Icon(Icons.chevron_right_rounded), onPressed: () => setState(() => _week = _week.add(const Duration(days: 7)))),
          ]),
        ),
        TextButton(onPressed: () => setState(() => _week = _startOfWeek(DateTime.now())), child: const Text('Revenir à cette semaine')),
        Expanded(
          child: AsyncView<CalendarRange>(
            value: data,
            onRetry: _reload,
            loadingLabel: 'Chargement du planning',
            builder: (range) => _WeekList(range: range, week: _week, onChanged: _reload),
          ),
        ),
      ]),
    );
  }
}

class _WeekList extends ConsumerWidget {
  final CalendarRange range;
  final DateTime week;
  final VoidCallback onChanged;
  const _WeekList({required this.range, required this.week, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final all = range.all;
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, 96),
      children: [
        if (range.conflicts.isNotEmpty) ...[
          SectionHeader('${range.conflicts.length} conflit(s) détecté(s)'),
          for (final c in range.conflicts)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(
                tint: p.declared.withValues(alpha: 0.10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(Icons.warning_amber_rounded, color: p.declared),
                    const SizedBox(width: Space.s),
                    Expanded(child: Text('${c.aTitle} / ${c.bTitle}', style: t.titleSmall)),
                  ]),
                  const SizedBox(height: 4),
                  Text(c.suggestion),
                  if (c.proposed != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.tonal(
                        onPressed: () async {
                          try {
                            await ref.read(repositoryProvider).applySlot(c.proposed!.eventId, c.proposed!.startAt, c.proposed!.endAt);
                            onChanged();
                            if (context.mounted) showMessage(context, 'Créneau mis à jour');
                          } catch (e) {
                            if (context.mounted) showMessage(context, ApiException.from(e).message);
                          }
                        },
                        child: Text('Appliquer (${hm(c.proposed!.startAt)})'),
                      ),
                    ),
                ]),
              ),
            ),
        ],
        for (var i = 0; i < 7; i++) ...[
          Builder(builder: (context) {
            final day = week.add(Duration(days: i));
            final items = all.where((e) => e.startAt.year == day.year && e.startAt.month == day.month && e.startAt.day == day.day).toList();
            final isToday = DateUtils.isSameDay(day, DateTime.now());
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SectionHeader('${dayLabel(day)}${isToday ? ' · aujourd’hui' : ''}'),
              if (items.isEmpty)
                Padding(padding: const EdgeInsets.only(left: 4), child: Text('Libre', style: TextStyle(color: p.muted)))
              else
                GlassCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    for (final e in items)
                      ListTile(
                        leading: Icon(eventCategoryIcons[e.category] ?? Icons.event_rounded, color: e.isFixed ? p.accent : p.primary),
                        title: Text(e.title),
                        subtitle: Text([
                          '${hm(e.startAt)}–${hm(e.endAt)}',
                          eventCategoryLabels[e.category] ?? e.category,
                          if (e.isFixed) 'non déplaçable',
                          if (e.routine) 'routine du profil',
                          if (e.location != null) e.location!,
                        ].join(' · ')),
                        onTap: e.routine ? () => context.push('/profile/needs') : () => _edit(context, ref, e),
                      ),
                  ]),
                ),
            ]);
          }),
        ],
      ],
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, CalendarEvent e) async {
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => EventForm(day: e.startAt, existing: e));
    if (ok == true) onChanged();
  }
}

class EventForm extends ConsumerStatefulWidget {
  final DateTime day;
  final CalendarEvent? existing;
  const EventForm({super.key, required this.day, this.existing});
  @override
  ConsumerState<EventForm> createState() => _EventFormState();
}

class _EventFormState extends ConsumerState<EventForm> {
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _location = TextEditingController(text: widget.existing?.location ?? '');
  late String _category = widget.existing?.category ?? 'PERSONAL';
  late DateTime _date = widget.existing?.startAt ?? (DateUtils.isSameDay(_startOfWeek(DateTime.now()), widget.day) ? DateTime.now() : widget.day);
  late TimeOfDay _start = widget.existing != null ? TimeOfDay.fromDateTime(widget.existing!.startAt) : const TimeOfDay(hour: 10, minute: 0);
  late TimeOfDay _end = widget.existing != null ? TimeOfDay.fromDateTime(widget.existing!.endAt) : const TimeOfDay(hour: 11, minute: 0);
  late bool _fixed = widget.existing?.isFixed ?? false;
  bool _busy = false;
  String? _error;

  DateTime _at(TimeOfDay t) => DateTime(_date.year, _date.month, _date.day, t.hour, t.minute);

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) return setState(() => _error = 'Donnez un titre.');
    var end = _at(_end);
    final start = _at(_start);
    if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
    setState(() {
      _busy = true;
      _error = null;
    });
    final body = {
      'title': _title.text.trim(),
      'category': _category,
      'startAt': start.toUtc().toIso8601String(),
      'endAt': end.toUtc().toIso8601String(),
      'location': _location.text.trim().isEmpty ? null : _location.text.trim(),
      'isFixed': _fixed || _category == 'CARE' || _category == 'HUMAN_AID',
    };
    try {
      final repo = ref.read(repositoryProvider);
      widget.existing == null ? await repo.createEvent(body) : await repo.updateEvent(widget.existing!.id, body);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() {
        _busy = false;
        _error = ApiException.from(e).message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final autoFixed = _category == 'CARE' || _category == 'HUMAN_AID';
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.m, 0, Space.m, MediaQuery.viewInsetsOf(context).bottom + Space.m),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text(widget.existing == null ? 'Nouvel élément' : 'Modifier', style: Theme.of(context).textTheme.titleLarge)),
          const SizedBox(height: Space.m),
          TextField(controller: _title, decoration: const InputDecoration(labelText: 'Titre')),
          const SizedBox(height: Space.m),
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Catégorie'),
            items: [for (final e in eventCategoryLabels.entries) if (e.key != 'ROUTINE') DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          const SizedBox(height: Space.m),
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today_rounded),
            label: Text('Date : ${dayLabel(_date)}'),
            onPressed: () async {
              final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime(2100), initialEntryMode: DatePickerEntryMode.calendarOnly);
              if (d != null) setState(() => _date = d);
            },
          ),
          const SizedBox(height: Space.s),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final t = await showTimePicker(context: context, initialTime: _start, initialEntryMode: TimePickerEntryMode.input);
                  if (t != null) setState(() => _start = t);
                },
                child: Text('Début ${two(_start.hour)}:${two(_start.minute)}'),
              ),
            ),
            const SizedBox(width: Space.s),
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final t = await showTimePicker(context: context, initialTime: _end, initialEntryMode: TimePickerEntryMode.input);
                  if (t != null) setState(() => _end = t);
                },
                child: Text('Fin ${two(_end.hour)}:${two(_end.minute)}'),
              ),
            ),
          ]),
          const SizedBox(height: Space.m),
          TextField(controller: _location, decoration: const InputDecoration(labelText: 'Lieu (facultatif)')),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: autoFixed || _fixed,
            onChanged: autoFixed ? null : (v) => setState(() => _fixed = v),
            title: const Text('Non déplaçable'),
            subtitle: Text(autoFixed ? 'Les soins et l’aide humaine ne sont jamais déplacés par l’application.' : 'L’application ne proposera jamais de le décaler.'),
          ),
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger))),
          const SizedBox(height: Space.s),
          FilledButton(onPressed: _busy ? null : _save, child: const Text('Enregistrer')),
          if (widget.existing != null) ...[
            const SizedBox(height: Space.s),
            OutlinedButton.icon(
              icon: Icon(Icons.delete_outline_rounded, color: context.palette.danger),
              label: Text('Supprimer', style: TextStyle(color: context.palette.danger)),
              onPressed: _busy
                  ? null
                  : () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Supprimer cet élément ?'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
                            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer')),
                          ],
                        ),
                      );
                      if (ok != true) return;
                      try {
                        await ref.read(repositoryProvider).deleteEvent(widget.existing!.id);
                        if (context.mounted) Navigator.pop(context, true);
                      } catch (e) {
                        setState(() => _error = ApiException.from(e).message);
                      }
                    },
            ),
          ],
        ]),
      ),
    );
  }
}
