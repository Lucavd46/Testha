import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'chat_pane.dart' show newTogetherClientId;
import 'widgets.dart';

/// Valeurs proposées à l'ouverture du formulaire, par exemple depuis un sondage. Tout reste modifiable.
class OutingDraft {
  final String? title;
  final String? location;
  final DateTime? startAt;
  final TogetherPlace? place;
  /// Date connue sans heure : l'heure reste à choisir.
  final bool dateOnly;
  const OutingDraft({this.title, this.location, this.startAt, this.place, this.dateOnly = false});
}

/// Recherche d'une fiche de lieu. Données réelles et fictives ne sont jamais mélangées.
Future<TogetherPlace?> pickTogetherPlace(BuildContext context) =>
    Navigator.of(context).push<TogetherPlace>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _PlacePicker()));

class _PlacePicker extends ConsumerStatefulWidget {
  const _PlacePicker();
  @override
  ConsumerState<_PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends ConsumerState<_PlacePicker> {
  final _q = TextEditingController();
  bool _demo = false;
  late final Live<List<PlaceSummary>> _results = Live(() async =>
      (await ref.read(repositoryProvider).placesPage(PlaceQuery(q: _q.text.trim(), dataset: _demo ? 'demo' : 'real'), limit: 20)).items);

  @override
  void initState() {
    super.initState();
    _results.reload();
  }

  @override
  void dispose() {
    _q.dispose();
    _results.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Choisir un lieu')),
    body: LiveView<List<PlaceSummary>>(live: _results, loadingLabel: 'Recherche des lieux', builder: (context, items) => ListView(padding: const EdgeInsets.all(Space.m), children: [
      const Text('Le groupe verra le niveau d’accessibilité connu du lieu. La comparaison avec vos besoins reste visible par vous seul·e.'),
      const SizedBox(height: Space.m),
      TextField(controller: _q, textInputAction: TextInputAction.search, onSubmitted: (_) => _results.reload(),
        decoration: const InputDecoration(labelText: 'Nom du lieu ou ville')),
      const SizedBox(height: Space.s),
      FilledButton.icon(onPressed: _results.reload, icon: const Icon(Icons.search_rounded), label: const Text('Rechercher')),
      SwitchListTile(
        contentPadding: EdgeInsets.zero, title: const Text('Lieux fictifs de démonstration'), value: _demo,
        onChanged: (v) { setState(() => _demo = v); _results.reload(); },
      ),
      if (items.isEmpty) const EmptyState(icon: Icons.search_off_rounded, title: 'Aucun lieu trouvé', body: 'Vous pouvez aussi écrire le nom du lieu sans fiche : son accessibilité restera inconnue.'),
      for (final place in items) Padding(
        padding: const EdgeInsets.only(bottom: Space.s),
        child: PlaceCard(place: place, onTap: () => Navigator.pop(context,
          TogetherPlace(id: place.id, name: place.name, city: place.city, isDemo: place.isDemo, accessLevel: place.accessLevel))),
      ),
    ])),
  );
}

/// Résumé d'une fiche liée : « inconnu » est affiché tel quel, jamais présumé accessible.
class PlaceBrief extends StatelessWidget {
  final TogetherPlace? place;
  const PlaceBrief(this.place, {super.key});
  @override
  Widget build(BuildContext context) => Wrap(spacing: Space.s, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
    AccessBadge(level: place?.accessLevel ?? 'unknown', compact: true),
    if (place?.isDemo ?? false) const DemoBadge(),
  ]);
}

/// Date puis heure, avec deux sélecteurs système accessibles.
Future<DateTime?> pickTogetherDateTime(BuildContext context, {DateTime? initial}) async {
  final date = await pickTogetherDay(context, initial);
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: initial == null ? const TimeOfDay(hour: 19, minute: 0) : TimeOfDay.fromDateTime(initial), helpText: 'Heure de la sortie');
  return time == null ? null : DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

Future<DateTime?> pickTogetherDay(BuildContext context, DateTime? initial) {
  final now = DateTime.now();
  return showDatePicker(
    context: context, initialDate: initial == null || initial.isBefore(now) ? now : initial, firstDate: DateTime(now.year, now.month, now.day),
    lastDate: now.add(const Duration(days: 366)), helpText: 'Date de la sortie',
  );
}

class TogetherOutingFormScreen extends ConsumerStatefulWidget {
  final String connectionId;
  final bool group;
  final OutingDraft draft;
  const TogetherOutingFormScreen({super.key, required this.connectionId, this.group = false, this.draft = const OutingDraft()});
  @override
  ConsumerState<TogetherOutingFormScreen> createState() => _TogetherOutingFormState();
}

class _TogetherOutingFormState extends ConsumerState<TogetherOutingFormScreen> {
  late final _title = TextEditingController(text: widget.draft.title ?? '');
  late final _place = TextEditingController(text: widget.draft.place?.name ?? widget.draft.location ?? '');
  late TogetherPlace? _linked = widget.draft.place;
  late DateTime? _date = widget.draft.startAt;
  late TimeOfDay? _time = widget.draft.startAt == null || widget.draft.dateOnly ? null : TimeOfDay.fromDateTime(widget.draft.startAt!);
  String? _clientId;
  String? _error;
  bool _busy = false;

  bool get _valid => _title.text.trim().length >= 3 && _place.text.trim().length >= 2 && _date != null && _time != null;
  void _changed() => setState(() { _clientId = null; _error = null; });

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final selected = await pickTogetherDay(context, _date);
    if (mounted && selected != null) {
      _date = selected;
      _changed();
    }
  }

  Future<void> _pickTime() async {
    final selected = await showTimePicker(context: context, initialTime: _time ?? TimeOfDay.now(), helpText: 'Heure de la sortie');
    if (mounted && selected != null) {
      _time = selected;
      _changed();
    }
  }

  Future<void> _pickPlace() async {
    final selected = await pickTogetherPlace(context);
    if (mounted && selected != null) {
      _linked = selected;
      _place.text = selected.name;
      _changed();
    }
  }

  Future<void> _submit() async {
    if (_busy || !_valid) return;
    final date = _date!;
    final time = _time!;
    final start = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (!start.isAfter(DateTime.now())) {
      setState(() => _error = 'Choisissez un jour et une heure à venir.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final key = _clientId ??= newTogetherClientId();
      final repo = ref.read(repositoryProvider);
      if (widget.group) {
        await repo.proposeTogetherGroupOuting(widget.connectionId, key, _title.text.trim(), _place.text.trim(), start, placeId: _linked?.id);
      } else {
        await repo.proposeTogetherOuting(widget.connectionId, key, _title.text.trim(), _place.text.trim(), start);
      }
      if (!mounted) return;
      if (context.canPop()) {
        context.pop(true);
      } else {
        context.go(widget.group ? '/together/groups/${widget.connectionId}' : '/together/thread/${widget.connectionId}');
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Nouvelle sortie')),
    body: ListView(padding: const EdgeInsets.all(Space.m), children: [
      Text(widget.group ? 'Les membres pourront répondre individuellement. Aucun billet ni trajet n’est réservé. Ce lieu sera visible par les membres actuels et futurs du groupe : indiquez uniquement un lieu public.' : 'Votre ami·e pourra accepter ou refuser. Aucun billet ni trajet n’est réservé. Choisissez un lieu public, sans adresse personnelle ni donnée médicale.'),
      const SizedBox(height: Space.m),
      TextField(controller: _title, enabled: !_busy, maxLength: 80, onChanged: (_) => _changed(), textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Activité', hintText: 'Ex. concert')),
      const SizedBox(height: Space.s),
      TextField(controller: _place, enabled: !_busy, maxLength: 120,
        // Modifier le nom détache la fiche : on n'affiche jamais l'accessibilité d'un autre lieu.
        onChanged: (_) { _linked = null; _changed(); },
        decoration: const InputDecoration(labelText: 'Lieu public')),
      if (widget.group) ...[
        if (_linked != null) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: PlaceBrief(_linked)),
        OutlinedButton.icon(onPressed: _busy ? null : _pickPlace, icon: const Icon(Icons.accessible_forward_rounded), label: Text(_linked == null ? 'Chercher un lieu et son accessibilité' : 'Changer de lieu')),
      ],
      const SectionHeader('Date et heure'),
      OutlinedButton(onPressed: _busy ? null : _pickDate, child: Text(_date == null ? 'Choisir la date' : 'Date : ${DateFormat('dd/MM/yyyy').format(_date!)}')),
      const SizedBox(height: Space.s),
      OutlinedButton(onPressed: _busy ? null : _pickTime, child: Text(_time == null ? 'Choisir l’heure' : 'Heure : ${_time!.format(context)}')),
      const SizedBox(height: Space.s),
      Text('Heure locale de votre téléphone.', style: TextStyle(color: context.palette.muted)),
      if (_error != null) InlineError(_error!),
      const SizedBox(height: Space.l),
      if (!_valid) Padding(
        padding: const EdgeInsets.only(bottom: Space.s),
        child: Semantics(liveRegion: true, child: Text('Il manque : ${[
          if (_title.text.trim().length < 3) 'l’activité',
          if (_place.text.trim().length < 2) 'le lieu',
          if (_date == null) 'la date',
          if (_time == null) 'l’heure',
        ].join(', ')}.', style: TextStyle(color: context.palette.muted))),
      ),
      FilledButton(onPressed: _busy || !_valid ? null : _submit, child: Text(_busy ? 'Envoi…' : 'Envoyer la proposition')),
    ]),
  );
}
