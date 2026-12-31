import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/outing_session.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show clock, minutesText, DoorTimeline;
import 'outing_controller.dart';
import 'outing_screen.dart';

/// « J'ai un imprévu » : un choix, puis des propositions à comparer. Rien ne change avant « Choisir ».
class OutingProblemScreen extends ConsumerStatefulWidget {
  final bool goHome;
  const OutingProblemScreen({super.key, this.goHome = false});
  @override
  ConsumerState<OutingProblemScreen> createState() => _OutingProblemScreenState();
}

class _OutingProblemScreenState extends ConsumerState<OutingProblemScreen> {
  Map<String, dynamic>? _ask;
  Replan? _answer;
  Object? _error;
  bool _busy = false;
  String? _applying;

  @override
  void initState() {
    super.initState();
    if (widget.goHome) WidgetsBinding.instance.addPostFrameCallback((_) => _run({'issue': 'early_end'}));
  }

  Future<void> _run(Map<String, dynamic> ask) async {
    setState(() {
      _ask = ask;
      _busy = true;
      _error = null;
    });
    try {
      final s = (await ref.read(outingProvider.future)).session;
      if (s == null) throw ApiException(409, 'ended', 'Aucune sortie en cours');
      final r = await ref.read(repositoryProvider).replanOuting(s.id, {...ask, 'version': s.version});
      if (mounted) setState(() => _answer = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delay() async {
    final m = await showAppSheet<int>(context, title: 'Combien de retard ?', builder: (_) => const _DelaySheet());
    if (m != null) await _run({'issue': 'delay', 'minutes': m});
  }

  Future<void> _elevator(OutingSession s) async {
    final id = await showActionSheet<String>(context, title: 'Quel ascenseur ?', actions: [for (final e in s.elevators) (Icons.elevator_rounded, e.name, null, e.id)]);
    if (id != null) await _run({'issue': 'elevator', 'stopId': id});
  }

  Future<void> _taxi() async {
    final r = await showAppSheet<({int minutes, num? cost})>(context, title: 'Taxi ou autre trajet', form: true, builder: (_) => const _RoadSheet());
    if (r != null) await _run({..._ask!, 'tripMinutes': r.minutes, 'costEuros': r.cost});
  }

  Future<void> _choose(OutingProposal p) async {
    if (_applying != null) return;
    setState(() => _applying = p.id);
    try {
      await ref.read(outingProvider.notifier).apply(p.id, _answer!.version);
      if (!mounted) return;
      showMessage(context, 'Nouveau déroulé choisi. L’ancien reste disponible plus bas.');
      context.pop();
    } catch (e) {
      final err = ApiException.from(e);
      if (!mounted) return;
      showMessage(context, err.message);
      // Départ passé ou déroulé changé : on recalcule, on ne force rien.
      if (err.code == 'stale_proposal' || err.code == 'outdated') {
        await ref.read(outingProvider.notifier).reload();
        await _run(_ask!);
      }
    } finally {
      if (mounted) setState(() => _applying = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(outingProvider);
    return Scaffold(
      appBar: AppBar(title: BarTitle(widget.goHome ? 'Rentrer maintenant' : 'J’ai un imprévu')),
      body: AsyncView<OutingView>(
        value: v,
        onRetry: () => ref.read(outingProvider.notifier).reload(),
        builder: (view) {
          final s = view.session;
          if (s == null || s.finished) return const Center(child: Text('Aucune étape à recalculer.'));
          return ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
            if (!widget.goHome && _ask == null) ..._choices(s),
            if (_busy) const Padding(padding: EdgeInsets.all(Space.l), child: Center(child: CircularProgressIndicator(semanticsLabel: 'Calcul de la suite'))),
            if (_error != null) ErrorPanel.from(_error!, onRetry: () => _run(_ask!)),
            if (_answer != null && !_busy && _error == null) ..._result(_answer!),
          ]);
        },
      ),
    );
  }

  List<Widget> _choices(OutingSession s) {
    final inbound = s.current!.way == 'inbound';
    Widget tile(String key, IconData icon, String label, VoidCallback go) => Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            padding: EdgeInsets.zero,
            child: ListTile(key: Key('issue-$key'), minTileHeight: context.u.primaryTap + 8, leading: Icon(icon, color: context.palette.primary), title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)), trailing: const Icon(Icons.chevron_right_rounded), onTap: go),
          ),
        );
    return [
      const Text('Seules les étapes à venir sont recalculées. Rien ne change avant votre choix.'),
      const SizedBox(height: Space.m),
      tile('delay', Icons.schedule_rounded, 'J’ai du retard', _delay),
      if (s.steps.skip(s.step).any((x) => x.kind == 'ride')) tile('missed_bus', Icons.directions_bus_rounded, 'J’ai manqué mon bus', () => _run({'issue': 'missed_bus'})),
      if (s.elevators.isNotEmpty) tile('elevator', Icons.elevator_rounded, 'Un ascenseur ne marche pas', () => _elevator(s)),
      tile('companion', Icons.person_off_rounded, 'Mon accompagnant·e n’est pas là', () => _run({'issue': 'companion'})),
      if (!inbound) tile('early_end', Icons.home_rounded, 'Je veux rentrer plus tôt', () => _run({'issue': 'early_end'})),
    ];
  }

  List<Widget> _result(Replan r) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    Widget lines(String title, List<String> items) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SectionHeader(title),
          for (final i in items) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• $i')),
        ]);
    return [
      Text(r.what, style: t.titleLarge),
      GlassCard(
        child: MergeSemantics(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Déroulé actuel', style: t.titleMedium),
            Text(returnLine(r.beforeHome, r.beforeMargin, null)),
          ]),
        ),
      ),
      const SizedBox(height: Space.s),
      if (r.stillHome) const Text('Vous n’êtes pas encore parti·e : terminez la sortie depuis l’écran précédent.'),
      if (r.proposals.isEmpty && !r.stillHome) Text('Aucune solution connue pour la suite', key: const Key('no-solution'), style: t.titleMedium),
      for (final x in r.proposals) _card(x, r),
      if (r.excluded.isNotEmpty) lines('Écarté', r.excluded),
      if (r.unknowns.isNotEmpty) lines('Ce que l’app ne sait pas', r.unknowns),
      lines('Ce que vous pouvez faire', r.manual),
      const SizedBox(height: Space.s),
      if (!r.stillHome)
        OutlinedButton.icon(key: const Key('add-road'), onPressed: _taxi, icon: const Icon(Icons.local_taxi_rounded), label: const Text('Noter la durée et le prix d’un taxi')),
      if (r.contacts.isNotEmpty) ...[const SectionHeader('Numéros enregistrés'), for (final c in r.contacts) ContactButton(c)],
      const SizedBox(height: Space.s),
      TextButton(onPressed: () => context.pop(), child: const Text('Garder le déroulé actuel')),
      if (r.at != null) Text('Calculé à ${clock(r.at!)}.', style: TextStyle(color: p.muted)),
    ];
  }

  Widget _card(OutingProposal x, Replan r) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final late = x.state == 'late';
    final d = x.deltaMinutes;
    Widget row(IconData icon, String text, {Color? color}) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, size: 20, color: color ?? p.muted), const SizedBox(width: Space.s), Expanded(child: Text(text, style: TextStyle(color: color)))]),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: GlassCard(
        key: Key('proposal-${x.mode}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text(x.title, style: t.titleLarge)),
          row(late ? Icons.warning_rounded : Icons.home_rounded, returnLine(x.home, x.marginMinutes, null), color: late ? p.danger : null),
          if (d != null) row(Icons.compare_arrows_rounded, d == 0 ? 'Même heure de retour' : '${minutesText(d.abs())} plus ${d > 0 ? 'tard' : 'tôt'} que prévu'),
          row(Icons.euro_rounded, x.costText),
          for (final a in x.accessibility) row(Icons.accessible_rounded, a),
          for (final c in x.toConfirm) row(Icons.help_rounded, c, color: p.declared),
          for (final a in x.redo) row(Icons.task_alt_rounded, 'À faire : $a'),
          MoreContent(always: true, about: 'les étapes', children: [DoorTimeline.steps(x.steps)]),
          const SizedBox(height: Space.s),
          PrimaryAction(key: Key('choose-${x.mode}'), label: 'Choisir ce déroulé', busy: _applying == x.id, onPressed: _applying != null ? null : () => _choose(x)),
        ]),
      ),
    );
  }
}

class _DelaySheet extends StatefulWidget {
  const _DelaySheet();
  @override
  State<_DelaySheet> createState() => _DelaySheetState();
}

class _DelaySheetState extends State<_DelaySheet> {
  int _v = 45;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final m in const [5, 15, 30]) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: PrimaryAction(key: Key('delay-$m'), label: '$m min', onPressed: () => Navigator.pop(context, m))),
        const SizedBox(height: Space.s),
        StepperField(label: 'Autre durée', value: _v, min: 5, max: 240, step: 5, format: minutesText, onChanged: (v) => setState(() => _v = v)),
        const SizedBox(height: Space.s),
        OutlinedButton(onPressed: () => Navigator.pop(context, _v), child: Text('Utiliser ${minutesText(_v)}')),
      ]);
}

class _RoadSheet extends StatefulWidget {
  const _RoadSheet();
  @override
  State<_RoadSheet> createState() => _RoadSheetState();
}

class _RoadSheetState extends State<_RoadSheet> {
  int _minutes = 20;
  final _cost = TextEditingController();
  @override
  void dispose() {
    _cost.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Demandez au taxi la durée et le prix : l’app ne les connaît pas et ne réserve rien.'),
        const SizedBox(height: Space.m),
        StepperField(label: 'Durée du trajet', value: _minutes, min: 5, max: 240, step: 5, format: minutesText, onChanged: (v) => setState(() => _minutes = v)),
        const SizedBox(height: Space.m),
        TextField(
          key: const Key('road-cost'),
          controller: _cost,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))],
          decoration: const InputDecoration(labelText: 'Prix (facultatif)', suffixText: '€'),
        ),
        const SizedBox(height: Space.m),
        PrimaryAction(key: const Key('save-road'), label: 'Comparer', onPressed: () => Navigator.pop(context, (minutes: _minutes, cost: num.tryParse(_cost.text.replaceAll(',', '.'))))),
      ]);
}
