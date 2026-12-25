import 'package:flutter/material.dart';
import '../../design/labels.dart';
import '../../design/tokens.dart';
import '../../design/theme.dart';

/// Choix des rappels (minutes avant le début), en puces accessibles.
const reminderChoices = <int, String>{0: 'À l’heure', 15: '15 min', 30: '30 min', 60: '1 h', 120: '2 h', 1440: 'La veille'};
const prepChoices = <int, String>{0: 'Aucune', 15: '15 min', 30: '30 min', 45: '45 min', 60: '1 h', 90: '1 h 30', 120: '2 h'};
const helperRoleLabels = {
  'HOME_AIDE': 'Aide à domicile',
  'CAREGIVER': 'Auxiliaire de vie',
  'NURSE': 'Soignant·e',
  'RELATIVE': 'Proche',
  'COMPANION': 'Accompagnateur·rice',
  'TRANSPORT': 'Transport',
  'OTHER': 'Autre',
};

class ReminderPicker extends StatelessWidget {
  final List<int> value;
  final ValueChanged<List<int>> onChanged;
  const ReminderPicker({super.key, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Rappels', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
          for (final e in reminderChoices.entries)
            FilterChip(
              label: Text(e.value),
              selected: value.contains(e.key),
              labelStyle: TextStyle(color: value.contains(e.key) ? context.palette.onPrimary : context.palette.onSurface),
              onSelected: (on) {
                final next = {...value};
                on ? next.add(e.key) : next.remove(e.key);
                onChanged((next.toList()..sort()).take(5).toList());
              },
            ),
        ]),
        if (value.isEmpty) const Padding(padding: EdgeInsets.only(top: 4), child: Text('Aucun rappel')),
      ]);
}

class TimeButton extends StatelessWidget {
  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  /// Nom complet pour le lecteur d'écran quand l'heure est affichée seule.
  final String? semanticLabel;
  const TimeButton({super.key, this.semanticLabel, required this.label, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => OutlinedButton(
        onPressed: () async {
          final parts = value.split(':').map(int.parse).toList();
          final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: parts[0], minute: parts[1]), initialEntryMode: TimePickerEntryMode.input);
          if (t != null) onChanged('${two(t.hour)}:${two(t.minute)}');
        },
        child: Text('$label $value'.trim(), semanticsLabel: semanticLabel == null ? null : '$value, $semanticLabel'),
      );
}

String minutesLabel(int m) => m >= 60 ? '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${two(m % 60)}'}' : '$m min';
