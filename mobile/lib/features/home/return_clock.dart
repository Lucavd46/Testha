import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Calcul sur une horloge de 24 h, sans inventer de date ou de trajet.
({TimeOfDay leave, bool previousDay}) departure(TimeOfDay limit, int travel, int buffer) {
  if (travel < 1 || buffer < 0 || travel + buffer >= 1440) {
    throw ArgumentError('Durée hors limites');
  }
  final raw = limit.hour * 60 + limit.minute - travel - buffer;
  final minute = raw % 1440;
  return (leave: TimeOfDay(hour: minute ~/ 60, minute: minute % 60), previousDay: raw < 0);
}

void showReturnClock(BuildContext context, {DateTime? deadline}) {
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => ReturnClock(initial: deadline == null ? null : TimeOfDay.fromDateTime(deadline)),
  );
}

class ReturnClock extends StatefulWidget {
  final TimeOfDay? initial;
  const ReturnClock({super.key, this.initial});
  @override
  State<ReturnClock> createState() => _ReturnClockState();
}

class _ReturnClockState extends State<ReturnClock> {
  late TimeOfDay? limit = widget.initial;
  final trip = TextEditingController();
  final margin = TextEditingController(text: '15');

  @override
  void dispose() {
    trip.dispose();
    margin.dispose();
    super.dispose();
  }

  Future<void> _time() async {
    FocusScope.of(context).unfocus();
    final selected = await showTimePicker(
      context: context,
      helpText: 'Heure limite à destination',
      initialTime: limit ?? TimeOfDay.now(),
      initialEntryMode: TimePickerEntryMode.input,
    );
    if (mounted && selected != null) setState(() => limit = selected);
  }

  Widget _duration(String name, TextEditingController controller, List<int> values) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(name, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
          decoration: InputDecoration(labelText: name, suffixText: 'min'),
          onChanged: (_) => setState(() {}),
        ),
        Wrap(spacing: 8, children: [
          for (final m in values)
            ChoiceChip(
              label: Text('$m min'),
              selected: controller.text == '$m',
              onSelected: (_) => setState(() => controller.text = '$m'),
            ),
        ]),
        const SizedBox(height: 12),
      ]);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final travel = int.tryParse(trip.text);
    final buffer = int.tryParse(margin.text);
    final end = limit;
    final total = (travel ?? 0) + (buffer ?? 0);
    final result = end != null && travel != null && travel > 0 && buffer != null && total < 1440
        ? departure(end, travel, buffer) : null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Semantics(header: true, child: Text('Quand partir ?', style: t.textTheme.headlineSmall))),
            const CloseButton(),
          ]),
          const Text('Indiquez l’heure à laquelle vous voulez être chez vous. Incluez l’attente et les correspondances dans le trajet.'),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _time,
            icon: const Icon(Icons.schedule_rounded),
            label: Text(end == null ? 'Choisir l’heure limite' : 'Retour avant ${end.format(context)}'),
          ),
          const SizedBox(height: 16),
          _duration('Trajet retour', trip, [15, 30, 45, 60]),
          _duration('Marge souhaitée', margin, [0, 10, 15, 30]),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: t.colorScheme.primaryContainer, borderRadius: BorderRadius.circular(20)),
            child: Semantics(liveRegion: true, child: Text(
              result != null
                  ? 'Départ à ${result.leave.format(context)}${result.previousDay ? ' la veille du retour' : ' le jour du retour'}'
                  : total >= 1440 ? 'Le total doit rester inférieur à 24 h.'
                  : travel == 0 ? 'Prévoyez au moins une minute de trajet.'
                  : 'Complétez les trois champs pour voir l’heure de départ.',
              style: t.textTheme.titleLarge?.copyWith(color: t.colorScheme.onPrimaryContainer),
            )),
          ),
          const SizedBox(height: 12),
          const Text('Estimation locale, sans vérification des horaires, des accès ou des changements d’heure. Votre plan reste inchangé.'),
          TextButton(onPressed: () => setState(() {
            limit = widget.initial;
            trip.clear();
            margin.text = '15';
          }), child: const Text('Réinitialiser')),
        ]),
      )),
    );
  }
}
