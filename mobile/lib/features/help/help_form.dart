import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/models.dart' show Plan;
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart';
import '../life/life_screen.dart' show isoDate;
import '../life/life_widgets.dart';
import '../profile/needs_consent.dart';
import '../together/chat_pane.dart' show newTogetherClientId;
import '../together/widgets.dart';
import 'help_screen.dart';

/// Point de départ : une sortie prévue. Elle reste privée ; elle sert à signaler une aide qui finirait trop tard.
class HelpDraft {
  final String? planId, planTitle;
  final DateTime? before;
  const HelpDraft({this.planId, this.planTitle, this.before});
  factory HelpDraft.fromPlan(Plan plan) => HelpDraft(planId: plan.id, planTitle: plan.title, before: plan.date);
}

const _rhythms = [('ONCE', 'Une fois'), ('WEEKLY1', 'Chaque semaine'), ('WEEKLY2', 'Une semaine sur deux'), ('DAILY1', 'Chaque jour'), ('MONTHLY1', 'Chaque mois')];

/// Créer ou modifier un besoin. Enregistrer ne contacte personne.
class HelpFormScreen extends ConsumerStatefulWidget {
  final HelpNeed? existing;
  final HelpDraft draft;
  const HelpFormScreen({super.key, this.existing, this.draft = const HelpDraft()});
  @override
  ConsumerState<HelpFormScreen> createState() => _HelpFormState();
}

class _HelpFormState extends ConsumerState<HelpFormScreen> with BusyAction {
  late final HelpNeed? _e = widget.existing;
  late final DateTime? _before = widget.draft.before;
  late final String _clientId = newTogetherClientId();
  late String _mode = _e?.mode ?? 'ASKED';
  late final _title = TextEditingController(text: _e?.title ?? '');
  late final _note = TextEditingController(text: _e?.note ?? '');
  late String _rhythm = _e == null || _e.freq == null ? 'ONCE' : '${_e.freq}${_e.interval}';
  late DateTime _day = _e != null ? DateTime.parse(_e.startsOn) : _before ?? DateTime.now().add(const Duration(days: 1));
  late DateTime? _endsOn = _e?.endsOn == null ? null : DateTime.parse(_e!.endsOn!);
  late final Set<int> _days = {...?_e?.byWeekday};
  late String _from = _e?.windowStart ?? (_before == null || _before.hour < 3 ? '09:00' : hm(_before.subtract(const Duration(hours: 2))));
  late String _to = _e?.windowEnd ?? (_before == null || _before.hour < 3 ? '10:00' : hm(_before.subtract(const Duration(hours: 1))));
  late int _duration = _e?.durationMinutes ?? 60;
  late String? _helperId = _e?.helperId;
  String? _error;

  /// Fréquence d'un besoin existant que la liste ne propose pas (« une semaine sur 3 ») : gardée telle quelle.
  late final _choices = [..._rhythms, if (!_rhythms.any((r) => r.$1 == _rhythm)) (_rhythm, cap(_e?.recurrenceLabel ?? 'Autre'))];
  String get _freq => _rhythm.replaceAll(RegExp(r'\d+$'), '');

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  void _set(VoidCallback f) => setState(() {
        f();
        _error = null;
      });

  static int _min(String t) => int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3));
  int get _span => (_min(_to) - _min(_from) + 1439) % 1440 + 1;

  Future<void> _pickDay({required bool end}) async {
    final now = DateUtils.dateOnly(DateTime.now());
    final initial = end ? (_endsOn ?? _day.add(const Duration(days: 28))) : _day;
    final first = end ? _day : (_day.isBefore(now) ? DateUtils.dateOnly(_day) : now);
    final d = await showDatePicker(context: context, initialDate: initial.isBefore(first) ? first : initial, firstDate: first, lastDate: now.add(const Duration(days: 730)), helpText: end ? 'Dernier jour' : _freq == 'ONCE' ? 'Jour de l’aide' : 'À partir du');
    if (d != null && mounted) _set(() => end ? _endsOn = d : _day = d);
  }

  Future<void> _save() async {
    if (busy) return;
    if (_mode == 'NOTED' && _helperId == null) return setState(() => _error = 'Choisissez la personne avec qui c’est convenu.');
    if (_freq == 'WEEKLY' && _days.isEmpty) return setState(() => _error = 'Choisissez au moins un jour.');
    if (_span < _duration) return setState(() => _error = 'Une aide de ${minutesLabel(_duration)} ne tient pas entre $_from et $_to.');
    final e = _e;
    if (e != null && e.asks.any((a) => const {'PENDING', 'PROPOSED', 'ACCEPTED'}.contains(a.state))) {
      final sure = await confirmAction(context, title: 'Modifier cette aide ?', danger: false, action: 'Modifier',
          body: 'Si l’horaire ou la tâche change, chaque personne devra répondre à nouveau. Le créneau reste à couvrir en attendant.');
      if (!sure || !mounted) return;
    }
    if (!await ensureNeedsConsent(context, ref)) {
      if (mounted) setState(() => _error = consentMissing);
      return;
    }
    HelpNeed? saved;
    final ok = await run((r) async => saved = await r.saveHelp({
          'clientId': _clientId, 'mode': _mode, 'title': _title.text.trim(), 'note': _note.text.trim(), 'helperId': _mode == 'NOTED' ? _helperId : null,
          'planId': _freq == 'ONCE' ? e?.planId ?? widget.draft.planId : null,
          'freq': _freq == 'ONCE' ? null : _freq, 'interval': _freq == 'ONCE' ? 1 : int.parse(RegExp(r'\d+$').stringMatch(_rhythm)!),
          'byWeekday': _freq == 'WEEKLY' ? (_days.toList()..sort()) : const <int>[], 'byMonthDay': _freq == 'MONTHLY' ? _day.day : null,
          'startsOn': isoDate(_day), 'endsOn': _freq == 'ONCE' || _endsOn == null ? null : isoDate(_endsOn!),
          'windowStart': _from, 'windowEnd': _to, 'durationMinutes': _duration,
        }, id: e?.id), onError: (x) => setState(() => _error = x.message));
    if (!ok || !mounted) return;
    if (e != null) return context.pop(saved);
    context.pushReplacement('/life/help/${saved!.id}');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final helpers = ref.watch(helpersProvider).value ?? const <HelperPerson>[];
    const order = [1, 2, 3, 4, 5, 6, 0];
    final plan = _e?.planTitle ?? widget.draft.planTitle;
    return Scaffold(
      appBar: AppBar(title: BarTitle(_e == null ? 'Prévoir une aide' : 'Modifier l’aide')),
      bottomNavigationBar: BottomActionBar(children: [PrimaryAction(key: const Key('help-save'), icon: Icons.check_rounded, label: 'Enregistrer', busy: busy, onPressed: _save)]),
      body: UnsavedGuard(
        value: () => '$_mode|${_title.text}|${_note.text}|$_rhythm|$_day|$_endsOn|$_days|$_from|$_to|$_duration|$_helperId',
        child: ListView(padding: const EdgeInsets.all(Space.m), children: [
          SegmentChoice<String>(options: const [('ASKED', 'À demander'), ('NOTED', 'Déjà convenue')], selected: _mode, onChanged: (v) => _set(() => _mode = v)),
          const SizedBox(height: Space.s),
          Text(_mode == 'ASKED' ? 'Enregistrer ne prévient personne. Vous choisirez ensuite à qui demander.' : 'Une simple note pour vous : personne n’est contacté.', style: TextStyle(color: p.muted)),
          if (plan != null && _freq == 'ONCE') Padding(padding: const EdgeInsets.only(top: Space.s), child: Text('Pour votre sortie « $plan », qui reste privée.')),
          const SizedBox(height: Space.m),
          if (_mode == 'NOTED') ...[
            DropdownButtonFormField<String>(
              key: ValueKey('helper-${helpers.length}'),
              isExpanded: true,
              initialValue: helpers.any((h) => h.id == _helperId) ? _helperId : null,
              decoration: const InputDecoration(labelText: 'Avec qui'),
              items: [for (final h in helpers) DropdownMenuItem(value: h.id, child: Text(h.name))],
              onChanged: (v) => _set(() => _helperId = v),
            ),
            Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(onPressed: () => context.push('/life/helpers'), icon: const Icon(Icons.person_add_rounded), label: const Text('Ajouter une personne'))),
          ],
          TextField(controller: _title, enabled: !busy, maxLength: 120, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Tâche', helperText: 'Facultatif. Lue par la personne à qui vous demandez.', helperMaxLines: 8)),
          const SizedBox(height: Space.s),
          DropdownButtonFormField<String>(
            key: const Key('help-rhythm'),
            isExpanded: true,
            initialValue: _rhythm,
            decoration: const InputDecoration(labelText: 'Fréquence'),
            items: [for (final (v, label) in _choices) DropdownMenuItem(value: v, child: Text(label))],
            onChanged: (v) => _set(() {
              _rhythm = v ?? _rhythm;
              if (_freq == 'WEEKLY' && _days.isEmpty) _days.add(_day.weekday % 7);
            }),
          ),
          if (_freq == 'WEEKLY') ...[
            const SizedBox(height: Space.s),
            Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
              for (final d in order) FilterChip(
                label: Text(weekdayShort[d], semanticsLabel: weekdayLong[d]), tooltip: weekdayLong[d], selected: _days.contains(d), showCheckmark: false,
                labelStyle: TextStyle(color: _days.contains(d) ? p.onPrimary : p.onSurface), selectedColor: p.primary,
                onSelected: (on) => _set(() => on ? _days.add(d) : _days.remove(d)),
              ),
            ]),
          ],
          const SizedBox(height: Space.s),
          OutlinedButton.icon(key: const Key('help-day'), onPressed: () => _pickDay(end: false), icon: const Icon(Icons.event_rounded), label: Text('${_freq == 'ONCE' ? 'Le' : 'À partir du'} ${dayLabel(_day)}')),
          if (_freq != 'ONCE') ...[
            const SizedBox(height: Space.s),
            OutlinedButton.icon(onPressed: () => _pickDay(end: true), icon: const Icon(Icons.event_available_rounded), label: Text(_endsOn == null ? 'Sans date de fin' : 'Jusqu’au ${dayLabel(_endsOn!)}')),
            if (_endsOn != null) TextButton(onPressed: () => _set(() => _endsOn = null), child: const Text('Retirer la date de fin')),
          ],
          const SectionHeader('Horaire possible'),
          Row(children: [
            Expanded(child: TimeButton(label: 'De', value: _from, onChanged: (v) => _set(() => _from = v))),
            const SizedBox(width: Space.s),
            Expanded(child: TimeButton(label: 'À', value: _to, onChanged: (v) => _set(() => _to = v))),
          ]),
          if (_min(_to) <= _min(_from)) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('Jusqu’au lendemain, $_to.', style: TextStyle(color: p.muted))),
          const SizedBox(height: Space.m),
          StepperField(label: 'Durée de l’aide', value: _duration, min: 15, max: 12 * 60, step: 15, format: minutesLabel, onChanged: (v) => _set(() => _duration = v)),
          if (_span > _duration) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('La personne choisira son heure d’arrivée dans cette plage.', style: TextStyle(color: p.muted))),
          const SizedBox(height: Space.m),
          TextField(controller: _note, enabled: !busy, maxLength: 500, minLines: 1, maxLines: 4, decoration: const InputDecoration(labelText: 'Note pour vous', helperText: 'Facultatif. Jamais partagée.', helperMaxLines: 8)),
          if (_error != null) InlineError(_error!),
        ]),
      ),
    );
  }
}
