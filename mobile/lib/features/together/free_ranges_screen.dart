import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart';
import '../life/life_screen.dart' show isoDate;
import '../life/life_widgets.dart' show TimeButton, minutesLabel;
import 'consult_screens.dart' show periodText;
import 'widgets.dart';

const _presets = [('Matin', '09:00', '12:00'), ('Après-midi', '14:00', '18:00'), ('Soirée', '19:00', '23:00'), ('Soirée et nuit', '20:00', '02:00')];

/// Mes heures libres, à la main ou d'après mon planning. Rien n'est envoyé avant l'aperçu.
class FreeRangesScreen extends ConsumerStatefulWidget {
  final String groupId, consultId;
  const FreeRangesScreen({super.key, required this.groupId, required this.consultId});
  @override
  ConsumerState<FreeRangesScreen> createState() => _FreeRangesState();
}

class _FreeRangesState extends ConsumerState<FreeRangesScreen> with BusyAction {
  late final Live<Consult> _live = Live(() => ref.read(repositoryProvider).consult(widget.groupId, widget.consultId));
  final _ranges = <FreeRange>[];
  int? _travel;
  String? _validFrom, _validTo, _error, _note;
  String _dayFrom = '09:00', _dayTo = '23:00';
  bool _ready = false, _reading = false;

  @override
  void initState() {
    super.initState();
    _live.reload().then((_) {
      final c = _live.data;
      if (!mounted || c == null || _ready) return;
      setState(() {
        _ready = true;
        _ranges.addAll(c.mine?.ranges ?? const []);
        _travel = c.mine?.travelMin;
        _validFrom = c.mine?.validFrom ?? c.fromDay;
        _validTo = c.mine?.validTo ?? c.toDay;
      });
    });
  }

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  void _set(VoidCallback change) => setState(() {
        change();
        _error = null;
      });

  /// Jours où ma réponse s'applique, sans ceux déjà passés.
  List<DateTime> _days(Consult c) {
    final today = isoDate(DateTime.now());
    return [for (final d in c.days) if (isoDate(d).compareTo(_validFrom ?? c.fromDay) >= 0 && isoDate(d).compareTo(_validTo ?? c.toDay) <= 0 && isoDate(d).compareTo(today) >= 0) d];
  }

  void _add(FreeRange r) => _set(() {
        if (!_ranges.contains(r)) _ranges.add(r);
        _ranges.sort();
      });

  Future<void> _fill(Consult c) async {
    final choice = await showAppSheet<({(String, String, String) hours, int days})>(context, title: 'Plusieurs jours', builder: (ctx) => const _FillForm());
    if (choice == null || !mounted) return;
    final (_, from, to) = choice.hours;
    _set(() {
      for (final d in _days(c)) {
        final weekend = d.weekday >= DateTime.saturday;
        if (choice.days == 1 && weekend || choice.days == 2 && !weekend) continue;
        final r = FreeRange(isoDate(d), from, to);
        if (!_ranges.contains(r)) _ranges.add(r);
      }
      _ranges.sort();
    });
  }

  /// Le planning est lu par mon compte et comparé ici, sur l'appareil. Seules des heures entrent dans la liste, que je relis avant l'envoi.
  Future<void> _fromPlanning(Consult c) async {
    final days = _days(c);
    if (days.isEmpty || _reading) return;
    setState(() { _reading = true; _error = null; });
    final last = days.last;
    try {
      final agenda = await ref.read(agendaProvider((from: DateTime(days.first.year, days.first.month, days.first.day - 1), to: DateTime(last.year, last.month, last.day + 2))).future);
      if (!mounted) return;
      final found = freeFromBusy([for (final i in agenda.items) (start: wallIn(i.startAt, c.myTimeZone), end: wallIn(i.endAt, c.myTimeZone))], days, from: _dayFrom, to: _dayTo, minMinutes: c.durationMin, now: wallIn(DateTime.now(), c.myTimeZone));
      final to = _validTo ?? c.toDay;
      _set(() {
        _ranges..clear()..addAll(found.where((r) => r.date.compareTo(to) <= 0))..sort();
        _note = _ranges.isEmpty ? 'Votre planning ne laisse aucune plage de ${minutesLabel(c.durationMin)}.' : '${plural(_ranges.length, 'plage')} d’après votre planning${agenda.cachedAt == null ? '' : ' enregistré le ${togetherDate(agenda.cachedAt!)}'}. Relisez avant d’envoyer.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Planning illisible pour le moment : ${ApiException.from(e).message} Vous pouvez ajouter vos plages à la main.');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _validity(Consult c, {required bool end}) async {
    final first = DateTime.parse(c.fromDay), last = DateTime.parse(c.toDay);
    final d = await showDatePicker(context: context, initialDate: DateTime.parse((end ? _validTo : _validFrom)!), firstDate: end ? DateTime.parse(_validFrom!) : first, lastDate: end ? last : DateTime.parse(_validTo!), helpText: end ? 'Réponse valable jusqu’au' : 'Réponse valable à partir du');
    if (d == null || !mounted) return;
    _set(() {
      end ? _validTo = isoDate(d) : _validFrom = isoDate(d);
      _ranges.removeWhere((r) => r.date.compareTo(_validFrom!) < 0 || r.date.compareTo(_validTo!) > 0);
    });
  }

  Future<void> _preview(Consult c) async {
    final send = await showAppSheet<bool>(context, title: 'Avant d’envoyer', builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Enregistré pour comparer', style: TextStyle(fontWeight: FontWeight.w700)),
      for (final r in _ranges) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('${cap(dayLabel(DateTime.parse(r.date)))} : ${r.hours.toLowerCase()}')),
      Text(_travel == null ? 'Trajet : non précisé' : 'Trajet : ${minutesLabel(_travel!)} au plus, retirés avant et après'),
      if (_validFrom != c.fromDay || _validTo != c.toDay) Text('Réponse valable : ${periodText(_validFrom!, _validTo!).toLowerCase()}'),
      const SizedBox(height: Space.m),
      const Text('Ce que voit le groupe', style: TextStyle(fontWeight: FontWeight.w700)),
      const Text('Les créneaux communs et le nombre de personnes libres. Pas vos plages, ni votre trajet, ni vos événements. L’organisateur voit que vous avez répondu.'),
      const SizedBox(height: Space.s),
      const Text('Vos plages sont effacées quand la consultation se termine.'),
      const SizedBox(height: Space.m),
      PrimaryAction(key: const Key('send-ranges'), label: 'Envoyer ma réponse', onPressed: () => Navigator.pop(ctx, true)),
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Modifier')),
    ]));
    if (send != true || !mounted) return;
    final ok = await run((r) => r.answerConsult(widget.groupId, widget.consultId, {
      'ranges': [for (final x in _ranges) x.toJson()], 'travelMin': _travel, 'validFrom': _validFrom, 'validTo': _validTo,
    }), success: 'Réponse envoyée', onError: (e) => setState(() => _error = e.message));
    if (ok && mounted) context.canPop() ? context.pop() : context.go('/together/groups/${widget.groupId}/consults/${widget.consultId}');
  }

  Widget _day(DateTime d) {
    final iso = isoDate(d), name = dayLabel(d);
    final mine = _ranges.where((r) => r.date == iso).toList();
    return Padding(padding: const EdgeInsets.only(bottom: Space.s), child: GlassCard(padding: const EdgeInsets.only(left: Space.m, top: Space.xs, bottom: Space.xs), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(cap(name), style: const TextStyle(fontWeight: FontWeight.w700))),
        IconButton(key: Key('add-$iso'), tooltip: 'Ajouter une plage, $name', onPressed: busy ? null : () async {
          final r = await showAppSheet<(String, String)>(context, title: cap(name), builder: (_) => const _HoursForm());
          if (r != null && mounted) _add(FreeRange(iso, r.$1, r.$2));
        }, icon: const Icon(Icons.add_rounded)),
      ]),
      for (final r in mine) Row(children: [
        Expanded(child: Text(r.hours)),
        IconButton(tooltip: 'Retirer ${r.hours.toLowerCase()}, $name', onPressed: busy ? null : () => _set(() => _ranges.remove(r)), icon: const Icon(Icons.close_rounded)),
      ]),
    ])));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes heures libres')),
      body: LiveView<Consult>(live: _live, loadingLabel: 'Chargement', builder: (context, c) {
        if (!c.canAnswer) return const Center(child: Padding(padding: EdgeInsets.all(Space.m), child: Text('Cette consultation n’attend plus de réponse.')));
        final days = _days(c);
        return ListView(padding: const EdgeInsets.all(Space.m), children: [
          Text('${c.title}, pendant ${minutesLabel(c.durationMin)}', style: Theme.of(context).textTheme.titleMedium),
          const Text('Indiquez seulement des heures. Rien ne part avant l’aperçu.'),
          const SectionHeader('Remplir plus vite'),
          OutlinedButton.icon(key: const Key('fill-days'), onPressed: busy ? null : () => _fill(c), icon: const Icon(Icons.date_range_rounded), label: const Text('Plusieurs jours à la fois')),
          const SizedBox(height: Space.s),
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('D’après mon planning UNLIMITED', style: TextStyle(fontWeight: FontWeight.w700)),
            Text('Calculé sur cet appareil. Le calendrier du téléphone n’est pas lu.', style: TextStyle(color: p.muted)),
            const SizedBox(height: Space.s),
            Wrap(spacing: Space.s, runSpacing: Space.s, children: [
              TimeButton(label: 'Entre', value: _dayFrom, onChanged: (v) => _set(() => _dayFrom = v)),
              TimeButton(label: 'et', value: _dayTo, onChanged: (v) => _set(() => _dayTo = v)),
            ]),
            const SizedBox(height: Space.s),
            FilledButton.tonalIcon(key: const Key('from-planning'), onPressed: busy || _reading || _dayFrom == _dayTo ? null : () => _fromPlanning(c), icon: const Icon(Icons.auto_awesome_rounded), label: Text(_reading ? 'Lecture…' : 'Trouver mes heures libres')),
            if (_ranges.isNotEmpty) Text('Remplace les plages ci-dessous.', style: TextStyle(color: p.muted)),
          ])),
          if (_note != null) Semantics(liveRegion: true, child: Padding(padding: const EdgeInsets.only(top: Space.s), child: Text(_note!, key: const Key('ranges-note'), style: const TextStyle(fontWeight: FontWeight.w600)))),
          if (_error != null) InlineError(_error!),
          const SectionHeader('Mes plages'),
          for (final d in days) _day(d),
          const SectionHeader('Trajet le plus long'),
          Text('Retiré avant et après vos plages. Le groupe ne le voit pas.', style: TextStyle(color: p.muted)),
          const SizedBox(height: Space.s),
          Wrap(spacing: Space.s, runSpacing: Space.s, children: [
            for (final m in {null, 15, 30, 45, 60, 90, _travel}) ChoiceChip(
              showCheckmark: false, selected: _travel == m, label: Text(m == null ? 'Je ne sais pas' : minutesLabel(m)), labelStyle: TextStyle(color: _travel == m ? p.onPrimary : p.onSurface),
              onSelected: busy ? null : (_) => _set(() => _travel = m),
            ),
          ]),
          const SectionHeader('Ma réponse vaut'),
          Text('En dehors de ces jours, elle reste attendue.', style: TextStyle(color: p.muted)),
          const SizedBox(height: Space.s),
          if (_validFrom != null) ...[
            OutlinedButton(key: const Key('valid-from'), onPressed: busy ? null : () => _validity(c, end: false), child: Text('Du ${dayLabel(DateTime.parse(_validFrom!))}')),
            const SizedBox(height: Space.s),
            OutlinedButton(key: const Key('valid-to'), onPressed: busy ? null : () => _validity(c, end: true), child: Text('Au ${dayLabel(DateTime.parse(_validTo!))}')),
          ],
        ]);
      }),
      bottomNavigationBar: ListenableBuilder(listenable: _live, builder: (context, _) => BottomAction(
        icon: Icons.visibility_rounded, label: busy ? 'Un instant…' : 'Voir l’aperçu', onPressed: busy || _ranges.isEmpty || _live.data?.canAnswer != true ? null : () => _preview(_live.data!),
      )),
    );
  }
}

/// Un moment tout prêt, ou deux heures au choix.
class _HoursForm extends StatefulWidget {
  const _HoursForm();
  @override
  State<_HoursForm> createState() => _HoursFormState();
}

class _HoursFormState extends State<_HoursForm> {
  String _from = '19:00', _to = '23:00';
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (name, from, to) in _presets) ListTile(
          contentPadding: EdgeInsets.zero, minTileHeight: kPrimaryTap, title: Text(name), subtitle: Text(FreeRange('', from, to).hours), onTap: () => Navigator.pop(context, (from, to)),
        ),
        const SectionHeader('Autres heures'),
        Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          TimeButton(key: const Key('range-from'), label: 'De', value: _from, onChanged: (v) => setState(() => _from = v)),
          TimeButton(key: const Key('range-to'), label: 'à', value: _to, onChanged: (v) => setState(() => _to = v)),
        ]),
        const SizedBox(height: Space.s),
        PrimaryAction(key: const Key('range-ok'), label: 'Ajouter ces heures', onPressed: _from == _to ? null : () => Navigator.pop(context, (_from, _to))),
      ]);
}

class _FillForm extends StatefulWidget {
  const _FillForm();
  @override
  State<_FillForm> createState() => _FillFormState();
}

class _FillFormState extends State<_FillForm> {
  int _days = 0;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: Space.s, runSpacing: Space.s, children: [
        for (final (i, l) in const ['Tous les jours', 'En semaine', 'Le week-end'].indexed) ChoiceChip(showCheckmark: false, selected: _days == i, label: Text(l), labelStyle: TextStyle(color: _days == i ? p.onPrimary : p.onSurface), onSelected: (_) => setState(() => _days = i)),
      ]),
      const SizedBox(height: Space.s),
      for (final x in _presets) ListTile(contentPadding: EdgeInsets.zero, minTileHeight: kPrimaryTap, title: Text('Ajouter : ${x.$1.toLowerCase()}'), subtitle: Text(FreeRange('', x.$2, x.$3).hours), onTap: () => Navigator.pop(context, (hours: x, days: _days))),
    ]);
  }
}
