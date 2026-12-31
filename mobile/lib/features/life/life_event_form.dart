import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/needs_consent.dart';
import 'item_export.dart';
import 'life_providers.dart';
import 'life_screen.dart' show confirmPrescribed;
import 'life_widgets.dart';

/// Ouvre le formulaire. Vrai si quelque chose a été enregistré ou supprimé.
Future<bool?> showEventForm(BuildContext context, {required DateTime day, AgendaItem? existing, CopilotDraft? draft}) => showAppSheet<bool>(
      context,
      form: true,
      title: existing == null ? 'Nouvel élément' : 'Modifier',
      builder: (_) => LifeEventForm(day: day, existing: existing, draft: draft),
    );

/// Ajout / modification d'un élément du planning : aide humaine, préparation, rappels, soin prescrit.
class LifeEventForm extends ConsumerStatefulWidget {
  final DateTime day;
  final AgendaItem? existing;
  /// Proposition du Copilot : pré-remplit le formulaire, sans rien enregistrer.
  final CopilotDraft? draft;
  const LifeEventForm({super.key, required this.day, this.existing, this.draft});
  @override
  ConsumerState<LifeEventForm> createState() => _LifeEventFormState();
}

class _LifeEventFormState extends ConsumerState<LifeEventForm> {
  late final _title = TextEditingController(text: widget.existing?.title ?? widget.draft?.title ?? '');
  late final _location = TextEditingController(text: widget.existing?.location ?? widget.draft?.location ?? '');
  late String _category = widget.existing?.category ?? widget.draft?.category ?? 'PERSONAL';
  // Les horaires proposés passent avant ceux de l'élément : c'est tout l'objet d'un déplacement préparé.
  late final DateTime? _from = widget.draft?.startAt ?? widget.existing?.startAt;
  late final DateTime? _to = widget.draft?.endAt ?? widget.existing?.endAt;
  late DateTime _date = _from ?? widget.day;
  late TimeOfDay _start = _from != null ? TimeOfDay.fromDateTime(_from) : const TimeOfDay(hour: 10, minute: 0);
  late TimeOfDay _end = _to != null ? TimeOfDay.fromDateTime(_to) : const TimeOfDay(hour: 11, minute: 0);
  late bool _fixed = widget.existing?.isFixed ?? false;
  late bool _prescribed = widget.existing?.prescribed ?? false;
  late String? _helperId = widget.existing?.helperId;
  late int _prep = widget.existing?.prepMinutes ?? 0;
  /// null = réglage par défaut du serveur (nouvel élément)
  late List<int>? _reminders = widget.existing?.reminderMinutes;
  bool _busy = false;
  String? _error;

  DateTime _at(TimeOfDay t) => DateTime(_date.year, _date.month, _date.day, t.hour, t.minute);
  bool get _autoFixed => _category == 'CARE' || _category == 'HUMAN_AID' || _prescribed;

  Future<void> _save({bool confirm = false}) async {
    if (_busy) return;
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
      'isFixed': _fixed || _autoFixed,
      'prescribed': _category == 'CARE' && _prescribed,
      'helperId': _helperId,
      'prepMinutes': _prep,
      'reminderMinutes': ?_reminders,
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
      final repo = ref.read(repositoryProvider);
      widget.existing == null ? await repo.createEvent(body) : await repo.updateEvent(widget.existing!.id, body, confirmPrescribed: confirm);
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
    final ok = await confirmAction(context, title: 'Supprimer cet élément ?', body: '« ${widget.existing!.title} » et ses rappels disparaîtront du planning.', action: 'Supprimer');
    if (!ok || !mounted) return;
    final repo = ref.read(repositoryProvider);
    try {
      await repo.deleteEvent(widget.existing!.id);
    } catch (e) {
      final err = ApiException.from(e);
      if (err.code == 'prescribed_confirmation_required' && mounted && await confirmPrescribed(context, err.message)) {
        try {
          await repo.deleteEvent(widget.existing!.id, confirmPrescribed: true);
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
    return UnsavedGuard(
      value: () => '${_title.text}|${_location.text}|$_category|$_date|$_start|$_end|$_fixed|$_prescribed|$_helperId|$_prep|$_reminders',
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.draft != null) ...[
            const SizedBox(height: Space.xs),
            Text('Préparé par le Copilot. Rien n’est enregistré tant que vous n’avez pas touché Enregistrer.', style: TextStyle(color: context.palette.muted)),
          ],
          const SizedBox(height: Space.m),
          TextField(controller: _title, decoration: const InputDecoration(labelText: 'Titre')),
          const SizedBox(height: Space.m),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Catégorie'),
            items: [for (final e in eventCategoryLabels.entries) if (e.key != 'ROUTINE') DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          if (_category == 'CARE')
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _prescribed,
              onChanged: (v) => setState(() => _prescribed = v),
              title: const Text('Soin prescrit'),
              subtitle: const Text('Jamais déplacé par l’application ni par le Copilot. Le changer vous demandera confirmation.'),
            ),
          const SizedBox(height: Space.s),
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
          if (!_at(_end).isAfter(_at(_start)))
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Semantics(liveRegion: true, child: Text('La fin est le lendemain, ${dayLabel(DateTime(_date.year, _date.month, _date.day + 1))}.', style: TextStyle(color: context.palette.muted))),
            ),
          MoreContent(about: 'lieu, personne, rappels', children: [
          const SizedBox(height: Space.m),
          TextField(controller: _location, decoration: const InputDecoration(labelText: 'Lieu', helperText: 'Facultatif')),
          const SizedBox(height: Space.m),
          DropdownButtonFormField<String?>(
            isExpanded: true,
            initialValue: helpers.any((h) => h.id == _helperId) ? _helperId : null,
            decoration: const InputDecoration(labelText: 'Avec qui ?', helperText: 'Facultatif : aide humaine ou accompagnateur'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('Personne')),
              for (final h in helpers) DropdownMenuItem<String?>(value: h.id, child: Text('${h.name} · ${helperRoleLabels[h.role] ?? h.role}')),
            ],
            onChanged: (v) => setState(() => _helperId = v),
          ),
          const SizedBox(height: Space.m),
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: prepChoices.containsKey(_prep) ? _prep : 0,
            decoration: const InputDecoration(labelText: 'Préparation avant'),
            items: [for (final e in prepChoices.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _prep = v ?? 0),
          ),
          const SizedBox(height: Space.m),
          if (_reminders == null)
            OutlinedButton.icon(icon: const Icon(Icons.notifications_rounded), label: const Text('Choisir les rappels'), onPressed: () => setState(() => _reminders = [60]))
          else
            ReminderPicker(value: _reminders!, onChanged: (v) => setState(() => _reminders = v)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _autoFixed || _fixed,
            onChanged: _autoFixed ? null : (v) => setState(() => _fixed = v),
            title: const Text('Non déplaçable'),
            subtitle: Text(_autoFixed ? 'Les soins et l’aide humaine ne sont jamais déplacés par l’application.' : 'L’application ne proposera jamais de le décaler.'),
          ),
          ]),
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger))),
          const SizedBox(height: Space.s),
          FilledButton(onPressed: _busy ? null : () => _save(), child: const Text('Enregistrer')),
          if (widget.existing != null) ...[
            const SizedBox(height: Space.s),
            OutlinedButton.icon(
              key: const Key('item-export'),
              icon: const Icon(Icons.event_available_rounded),
              label: const Text('Copier dans un autre agenda'),
              onPressed: _busy ? null : () => showItemExport(context, id: widget.existing!.id, startAt: widget.existing!.startAt),
            ),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(
              icon: Icon(Icons.delete_outline_rounded, color: context.palette.danger),
              label: Text('Supprimer', style: TextStyle(color: context.palette.danger)),
              onPressed: _busy ? null : _delete,
            ),
          ],
      ]),
    );
  }
}
