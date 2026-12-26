import 'package:flutter/material.dart';
import '../../core/api/models.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';

/// Sélection multiple par puces (pas de glisser, grandes zones tactiles).
class ChipSelector extends StatelessWidget {
  final Map<String, String> options;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;
  const ChipSelector({super.key, required this.options, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: Space.s,
      runSpacing: Space.s,
      children: [
        for (final e in options.entries)
          FilterChip(
            label: Text(e.value),
            selected: selected.contains(e.key),
            labelStyle: TextStyle(color: selected.contains(e.key) ? context.palette.onPrimary : context.palette.onSurface),
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: (v) {
              final next = {...selected};
              v ? next.add(e.key) : next.remove(e.key);
              onChanged(next);
            },
          ),
      ],
    );
  }
}

/// Liste éditable de routines (ajout / suppression par boutons).
class RoutinesEditor extends StatelessWidget {
  final List<Routine> routines;
  final ValueChanged<List<Routine>> onChanged;
  const RoutinesEditor({super.key, required this.routines, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < routines.length; i++)
        Card(
          color: p.surfaceHigh,
          elevation: 0,
          child: ListTile(
            leading: Icon(routines[i].fixed ? Icons.lock_clock_rounded : Icons.repeat_rounded, color: p.primary),
            title: Text(routines[i].label),
            subtitle: Text('${routines[i].startTime}–${routines[i].endTime} · ${routines[i].days.map((d) => weekdayShort[d]).join(', ')}'
                '${routines[i].fixed ? ' · non déplaçable' : ''}'),
            trailing: IconButton(
              tooltip: 'Supprimer la routine ${routines[i].label}',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () => onChanged([...routines]..removeAt(i)),
            ),
          ),
        ),
      OutlinedButton.icon(
        icon: const Icon(Icons.add_rounded),
        label: const Text('Ajouter une routine'),
        onPressed: () async {
          final r = await showDialog<Routine>(context: context, builder: (_) => const RoutineDialog());
          if (r != null) onChanged([...routines, r]);
        },
      ),
    ]);
  }
}

class RoutineDialog extends StatefulWidget {
  const RoutineDialog({super.key});
  @override
  State<RoutineDialog> createState() => _RoutineDialogState();
}

class _RoutineDialogState extends State<RoutineDialog> {
  final _label = TextEditingController();
  TimeOfDay _start = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 9, minute: 0);
  final Set<int> _days = {1, 2, 3, 4, 5};
  bool _fixed = true;

  String? _error;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _add() {
    final start = _start.hour * 60 + _start.minute, end = _end.hour * 60 + _end.minute;
    final error = _label.text.trim().isEmpty
        ? 'Donnez un nom à la routine.'
        : _days.isEmpty
            ? 'Choisissez au moins un jour.'
            : start == end
                ? 'Le début et la fin sont identiques.'
                : null;
    if (error != null) return setState(() => _error = error);
    Navigator.pop(context, Routine(label: _label.text.trim(), startTime: _f(_start), endTime: _f(_end), days: _days.toList()..sort(), fixed: _fixed));
  }

  String _f(TimeOfDay t) => '${two(t.hour)}:${two(t.minute)}';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nouvelle routine'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: _label, decoration: const InputDecoration(labelText: 'Nom (ex. aide du matin)')),
          const SizedBox(height: Space.m),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final t = await showTimePicker(context: context, initialTime: _start, initialEntryMode: TimePickerEntryMode.input);
                  if (t != null) setState(() => _start = t);
                },
                child: Text('Début ${_f(_start)}'),
              ),
            ),
            const SizedBox(width: Space.s),
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final t = await showTimePicker(context: context, initialTime: _end, initialEntryMode: TimePickerEntryMode.input);
                  if (t != null) setState(() => _end = t);
                },
                child: Text('Fin ${_f(_end)}'),
              ),
            ),
          ]),
          const SizedBox(height: Space.m),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final d in [1, 2, 3, 4, 5, 6, 0])
              FilterChip(
                label: Text(weekdayShort[d]),
                tooltip: weekdayLong[d],
                selected: _days.contains(d),
                labelStyle: TextStyle(color: _days.contains(d) ? context.palette.onPrimary : context.palette.onSurface),
                onSelected: (v) => setState(() => v ? _days.add(d) : _days.remove(d)),
              ),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _fixed,
            onChanged: (v) => setState(() => _fixed = v),
            title: const Text('Non déplaçable'),
            subtitle: const Text('L’application ne proposera jamais de la décaler.'),
          ),
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: _add,
          child: const Text('Ajouter'),
        ),
      ],
    );
  }
}
