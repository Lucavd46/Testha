import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../core/api/spontaneous.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/account_screens.dart' show pickStop;
import 'outing_check_screen.dart' show AnswerRow, DurationField, MinutesSheet, clock, clockText, minutesText;

const _fields = {
  'prepMinutes': DurationField('prepMinutes', Icons.checkroom_rounded, 'Me préparer', 'Habillage, matériel, départ. Pour cette fois seulement.', 300),
  'homeToStopMinutes': DurationField('homeToStopMinutes', Icons.directions_walk_rounded, 'Du départ à l’arrêt', 'Votre temps habituel, sans donner d’adresse.', 120),
  'tripMinutes': DurationField('tripMinutes', Icons.east_rounded, 'Aller', 'De porte à porte, installation dans le véhicule comprise.', 360),
  'waitMinutes': DurationField('waitMinutes', Icons.hourglass_empty_rounded, 'Attente et installation', 'File, contrôle, ascenseur, placement.', 180),
  'minStayMinutes': DurationField('minStayMinutes', Icons.celebration_rounded, 'Au moins sur place', 'En dessous, la sortie n’en vaut pas la peine pour vous.', 480),
  'tripBackMinutes': DurationField('tripBackMinutes', Icons.west_rounded, 'Retour', 'S’il ne dure pas comme l’aller.', 360),
  'stopToHomeMinutes': DurationField('stopToHomeMinutes', Icons.night_shelter_rounded, 'De l’arrêt au retour', 'De l’arrêt jusqu’à chez vous.', 120),
  'marginMinutes': DurationField('marginMinutes', Icons.shield_rounded, 'Marge avant la fin', 'Temps d’avance souhaité en rentrant.', 180),
};
/// « Je ne sais pas » n'a de sens que pour un trajet.
const _mayBeUnknown = {'tripMinutes', 'tripBackMinutes', 'homeToStopMinutes', 'stopToHomeMinutes'};

/// « J'ai 2 heures » : ce qui reste vraiment sur place, et ce qui y tient. Rien n'est enregistré.
class SpontaneousScreen extends ConsumerStatefulWidget {
  final int? minutes;
  const SpontaneousScreen({super.key, this.minutes});
  @override
  ConsumerState<SpontaneousScreen> createState() => _SpontaneousScreenState();
}

class _SpontaneousScreenState extends ConsumerState<SpontaneousScreen> {
  late Json _answers = {'minutes': (widget.minutes ?? 120).clamp(30, 720)};
  /// Réponses d'avant le dernier changement, pour y revenir.
  Json? _before;
  String? _effect;
  String? _departStop, _backStop;
  Spontaneous? _r;
  ApiException? _error;
  bool _busy = false;
  int _request = 0;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run({String? changed}) async {
    if (!mounted) return;
    final mine = ++_request;
    final old = _r;
    setState(() {
      _busy = true;
      _error = null;
      _effect = null;
    });
    try {
      final r = await ref.read(repositoryProvider).spontaneous(_answers);
      if (!mounted || mine != _request) return;
      setState(() {
        _r = r;
        if (changed != null && old != null) _effect = _compare(changed, old, r);
      });
    } catch (e) {
      if (!mounted || mine != _request) return;
      setState(() {
        _error = ApiException.from(e);
        _r = null;
      });
    } finally {
      if (mounted && mine == _request) setState(() => _busy = false);
    }
  }

  /// Ce que le changement a vraiment donné, d'après les deux réponses du serveur.
  static String _compare(String changed, Spontaneous a, Spontaneous b) {
    final was = {for (final o in a.options) o.key}, now = {for (final o in b.options) o.key};
    final won = [for (final o in b.options) if (!was.contains(o.key)) o.title], lost = [for (final o in a.options) if (!now.contains(o.key)) o.title];
    return [
      '$changed.',
      if (won.isNotEmpty) 'En plus : ${won.join(', ')}.',
      if (lost.isNotEmpty) 'En moins : ${lost.join(', ')}.',
      if (won.isEmpty && lost.isEmpty) 'Les sorties proposées ne changent pas.',
    ].join(' ');
  }

  void _change(String what, Json change) {
    _before = Map.of(_answers);
    _answers = {..._answers, ...change};
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _run(changed: what);
  }

  void _undo() {
    _answers = _before!;
    _before = null;
    _run();
  }

  Future<void> _askMinutes(String field, {int? value}) async {
    final f = _fields[field]!;
    final r = await showAppSheet<({int? minutes})>(context, title: f.label, builder: (_) => MinutesSheet(f, value, optional: _mayBeUnknown.contains(field)));
    if (r == null || !mounted) return;
    // Le serveur refuse moins de 5 min sur place : ce n'est plus une sortie.
    final v = field == 'minStayMinutes' && r.minutes != null && r.minutes! < 5 ? 5 : r.minutes;
    _change('${f.label} : ${v == null ? 'inconnu' : minutesText(v)}', {field: v});
  }

  Future<void> _askStart() async {
    final c = await showActionSheet<String>(context, title: 'Mon temps commence', actions: [(Icons.bolt_rounded, 'Maintenant', null, 'now'), (Icons.schedule_rounded, 'Choisir une heure', 'Aujourd’hui', 'pick')]);
    if (!mounted || c == null) return;
    if (c == 'now') return _change('Départ maintenant', {'startAt': null});
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.now(), helpText: 'Mon temps commence à');
    if (t == null || !mounted) return;
    final hm = '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
    _change('À partir de ${clockText(hm)}', {'startAt': hm});
  }

  Future<void> _askTransport() async {
    final m = await showActionSheet<String>(context, title: 'Je me déplace', actions: [for (final e in transportLabels.entries) (Icons.chevron_right_rounded, e.value, null, e.key)]);
    // Une durée donnée pour un taxi ne vaut pas pour un bus.
    if (m == null || !mounted) return;
    final before = Map.of(_answers);
    _answers = {..._answers}..remove('tripMinutes')..remove('tripBackMinutes');
    _change(transportLabels[m]!, {'transport': m});
    _before = before;
  }

  /// Un arrêt, un simple nom, ou l'habitude : jamais une position GPS.
  Future<void> _askPoint({required bool back}) async {
    final c = await showActionSheet<String>(context, title: back ? 'Où rentrer ?' : 'D’où partir ?', actions: [
      (Icons.home_rounded, back ? 'Au point de départ' : 'De chez moi', null, 'home'),
      (Icons.directions_bus_rounded, 'Choisir un arrêt', 'Pour un trajet en transports calculé', 'stop'),
      (Icons.edit_rounded, 'Écrire un nom', 'Chez une amie, au travail… Aucune adresse demandée', 'name'),
    ]);
    if (!mounted || c == null) return;
    final stop = back ? 'returnStopId' : 'departStopId', name = back ? 'returnLabel' : 'departLabel', leg = back ? 'tripBackMinutes' : 'tripMinutes';
    Json clean(Json add) {
      _answers = {..._answers}..remove(stop)..remove(name)..remove(leg)..remove(back ? 'stopToHomeMinutes' : 'homeToStopMinutes');
      return {if (back) 'returnElsewhere': true, ...add};
    }

    final before = Map.of(_answers);
    if (c == 'home') {
      _change(back ? 'Retour au point de départ' : 'Départ de chez vous', clean({if (back) 'returnElsewhere': false}));
    } else if (c == 'stop') {
      final s = await pickStop(context, ref);
      if (s == null || !mounted) return;
      back ? _backStop = s.name : _departStop = s.name;
      _change('${back ? 'Retour' : 'Départ'} : ${s.name}', clean({stop: s.id}));
    } else {
      final n = await showAppSheet<String>(context, title: back ? 'Nom du point de retour' : 'Nom du point de départ', form: true, builder: (_) => const _NameForm());
      if (n == null || !mounted) return;
      _change('${back ? 'Retour' : 'Départ'} : $n', clean({name: n}));
    }
    _before = before;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = _r;
    final span = _answers['minutes'] as int;
    return Scaffold(
      appBar: AppBar(title: BarTitle('J’ai ${spanText(span)}'), actions: [
        IconButton(
          key: const Key('time-settings'), tooltip: 'Budget et raccourci', icon: const Icon(Icons.tune_rounded),
          onPressed: () async {
            await context.push('/ideas/settings');
            if (mounted) _run();
          },
        ),
      ]),
      body: ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        if (_busy) const Padding(padding: EdgeInsets.only(bottom: Space.m), child: LinearProgressIndicator(semanticsLabel: 'Calcul en cours')),
        if (_error != null) ..._failure(p),
        if (_effect != null)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.m),
            child: GlassCard(
              key: const Key('effect'),
              tint: p.primary.withValues(alpha: 0.10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(liveRegion: true, child: Text(_effect!, style: const TextStyle(fontWeight: FontWeight.w700))),
                if (_before != null) TextButton.icon(key: const Key('undo'), onPressed: _busy ? null : _undo, icon: const Icon(Icons.undo_rounded), label: const Text('Annuler ce changement')),
              ]),
            ),
          ),
        if (r != null) ..._window(r, p),
        if (r != null) ..._results(r, p),
        ..._hypotheses(r, p),
        if (r != null) ...[const SizedBox(height: Space.m), Text(r.note, style: TextStyle(color: p.muted))],
      ]),
    );
  }

  List<Widget> _failure(Palette p) => [
        Semantics(liveRegion: true, child: Text(_error!.message, key: const Key('time-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
        const SizedBox(height: Space.s),
        if (_error!.code == 'city_needed')
          PrimaryAction(label: 'Indiquer ma ville', icon: Icons.location_city_rounded, onPressed: () async {
            await context.push('/onboarding');
            if (mounted) _run();
          })
        else if (_before != null)
          OutlinedButton.icon(onPressed: _undo, icon: const Icon(Icons.undo_rounded), label: const Text('Annuler le dernier changement'))
        else
          OutlinedButton.icon(onPressed: _run, icon: const Icon(Icons.refresh_rounded), label: const Text('Réessayer')),
        const SizedBox(height: Space.m),
      ];

  List<Widget> _window(Spontaneous r, Palette p) {
    final t = Theme.of(context).textTheme;
    final stay = r.onSiteMinutes;
    final blocked = r.questions.any((q) => q.blocking);
    final calculated = !blocked && r.assumptions.any((a) => a.source == 'calculated');
    return [
      GlassCard(
        key: const Key('window'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('De ${clock(r.from)} à ${clock(r.to)}', style: TextStyle(color: p.muted)),
              Semantics(
                header: true,
                child: Text(
                  stay != null && stay > 0 ? '${minutesText(stay)} sur place' : stay != null ? 'Pas de temps sur place' : blocked ? 'Il manque une durée' : calculated ? 'Temps sur place selon le lieu' : 'Temps sur place inconnu',
                  style: t.headlineSmall,
                ),
              ),
              if (stay != null && stay > 0) ...[
                Text('Repartir à ${clock(r.leaveBy!)} au plus tard.', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('Retour prévu à ${clock(r.homeBy!)}.'),
              ] else if (stay != null)
                const Text('Les trajets et la préparation prennent déjà tout le temps.')
              else if (!blocked && !calculated)
                const Text('Le retour est inconnu : aucune heure de départ n’est inventée.'),
              for (final n in r.notices) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text(n)),
            ]),
          ),
          for (final q in r.questions)
            Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: OutlinedButton.icon(
                key: Key('ask-${q.field}'),
                style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap), alignment: Alignment.centerLeft),
                onPressed: _busy ? null : () => _askMinutes(q.field),
                icon: const Icon(Icons.help_rounded), label: Text(q.text),
              ),
            ),
        ]),
      ),
      const SizedBox(height: Space.m),
    ];
  }

  List<Widget> _results(Spontaneous r, Palette p) {
    final t = Theme.of(context).textTheme;
    if (r.questions.any((q) => q.blocking)) return const [];
    final none = r.options.isEmpty && r.toCheck.isEmpty;
    return [
      if (r.demo)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: GlassCard(
            tint: p.declared.withValues(alpha: 0.10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Exemples fictifs, pour essayer. Ces lieux n’existent pas.', style: TextStyle(fontWeight: FontWeight.w700)),
              TextButton.icon(onPressed: () => _dataset('real'), icon: const Icon(Icons.undo_rounded), label: const Text('Revenir aux vraies sorties')),
            ]),
          ),
        ),
      if (r.options.isNotEmpty || none)
        Semantics(
          header: true, liveRegion: true,
          child: Text(none ? 'Aucune sortie ne tient dans ce temps' : '${plural(r.options.length, 'sortie tient', 'sorties tiennent')} dans ce temps', key: const Key('time-count'), style: t.titleLarge),
        ),
      const SizedBox(height: Space.s),
      for (final o in r.options) _OptionCard(o),
      if (r.toCheck.isNotEmpty) ...[
        Semantics(header: true, child: Text('À vérifier d’abord', key: const Key('to-check'), style: t.titleLarge)),
        Text('Le retour n’est pas connu : ces sorties ne sont pas comptées comme possibles.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        for (final o in r.toCheck) _OptionCard(o),
      ],
      if (none && r.excluded.isEmpty) Text(r.demo ? 'Aucun exemple pour ce moment.' : 'Aucun lieu ni événement connu d’UNLIMITED à ${r.city} pour ce moment.'),
      if (r.unlocks.isNotEmpty) ...[
        const SectionHeader('Changer une seule chose'),
        for (final u in r.unlocks)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: OutlinedButton(
              key: Key('unlock-${u.field}'),
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s), minimumSize: Size.fromHeight(context.u.primaryTap), alignment: Alignment.centerLeft),
              onPressed: _busy ? null : () => _change(u.label, u.change),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(u.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('Débloque ${u.titles.join(', ')}${u.count > u.titles.length ? ' et ${u.count - u.titles.length} de plus' : ''}'),
              ]),
            ),
          ),
      ],
      if (r.excluded.isNotEmpty)
        MoreContent(always: true, about: plural(r.excluded.length, 'sortie écartée', 'sorties écartées'), children: [
          for (final x in r.excluded)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(x.title, style: const TextStyle(fontWeight: FontWeight.w700)), Text(x.text, style: TextStyle(color: p.muted))])),
            ),
        ]),
      if (none && !r.demo && r.demoAvailable) TextButton.icon(key: const Key('time-demo'), onPressed: () => _dataset('demo'), icon: const Icon(Icons.science_rounded), label: const Text('Voir des exemples fictifs')),
    ];
  }

  void _dataset(String d) {
    _before = null;
    _answers = {..._answers, 'dataset': d};
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _run();
  }

  List<Widget> _hypotheses(Spontaneous? r, Palette p) {
    final span = _answers['minutes'] as int;
    final start = _answers['startAt'] as String?;
    String value(TimeAssumption a) => a.source == 'calculated' ? 'Horaires publiés, selon le lieu' : a.minutes == null ? 'Inconnu' : minutesText(a.minutes!);
    String from(TimeAssumption a) => switch (a.source) { 'profile' => ' (votre profil)', 'last' => ' (dernière sortie gardée)', 'same' => ' (comme l’aller)', 'default' => ' (supposé)', _ => '' };
    return [
      const SectionHeader('Mon temps et mes durées'),
      GlassCard(child: StepperField(label: 'Temps libre', value: span, min: 30, max: 720, step: 15, format: spanText, onChanged: (v) => _change('Temps libre : ${spanText(v)}', {'minutes': v}))),
      const SizedBox(height: Space.s),
      GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AnswerRow(key: const Key('row-start'), icon: Icons.schedule_rounded, label: 'Mon temps commence', value: start == null ? 'Maintenant' : 'À ${clockText(start)}', onTap: _busy ? null : _askStart),
          if (r != null) ...[
            AnswerRow(key: const Key('row-transport'), icon: Icons.commute_rounded, label: 'Je me déplace', value: transportLabels[r.transport] ?? r.transport, onTap: _busy ? null : _askTransport),
            AnswerRow(key: const Key('row-depart'), icon: Icons.logout_rounded, label: 'Point de départ', value: r.departLabel ?? (r.usualDepart ? 'Chez moi${r.departStop == null ? '' : ', arrêt ${r.departStop}'}' : r.departStop ?? _departStop ?? 'Arrêt choisi'), onTap: _busy ? null : () => _askPoint(back: false)),
            AnswerRow(key: const Key('row-back'), icon: Icons.home_rounded, label: 'Point de retour', value: r.sameBack ? 'Au point de départ' : (r.backLabel ?? r.backStop ?? _backStop ?? 'Ailleurs'), onTap: _busy ? null : () => _askPoint(back: true)),
            for (final a in r.assumptions)
              AnswerRow(key: Key('row-${a.field}'), icon: _fields[a.field]!.icon, label: a.label, value: '${value(a)}${from(a)}', onTap: _busy || a.source == 'calculated' ? null : () => _askMinutes(a.field, value: a.minutes)),
          ],
        ]),
      ),
      if (r != null)
        SwitchListTile(
          key: const Key('time-companion'), contentPadding: EdgeInsets.zero,
          title: const Text('Avec un·e accompagnant·e'), subtitle: const Text('Son prix compte dans le budget. Personne n’est prévenu.'),
          value: r.withCompanion, onChanged: _busy ? null : (v) => _change(v ? 'Avec accompagnant·e' : 'Sans accompagnant·e', {'withCompanion': v}),
        ),
    ];
  }
}

class _OptionCard extends StatelessWidget {
  final TimeOption o;
  const _OptionCard(this.o);
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final known = o.onSiteMinutes != null;
    final (color, icon, label) = !known ? (p.declared, Icons.help_rounded, 'Retour inconnu') : o.ok ? (p.verified, Icons.check_circle_rounded, 'Faisable') : (p.declared, Icons.pending_rounded, 'Tient dans le temps, points à vérifier');
    Widget line(IconData icon, String text, {Color? color}) => Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, size: 20, color: color ?? p.primary), const SizedBox(width: Space.s), Expanded(child: Text(text))]),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: GlassCard(
        key: Key('option-${o.key}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [Icon(icon, color: color, size: 20), const SizedBox(width: Space.xs), Expanded(child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w700)))]),
              Semantics(header: true, child: Text(o.title, style: Theme.of(context).textTheme.titleMedium)),
              if (o.venue != o.title) Text(o.venue, style: TextStyle(color: p.muted)),
              if (o.isDemo) const DemoBadge(),
              if (known) line(Icons.timelapse_rounded, '${minutesText(o.onSiteMinutes!)} sur place, dès ${clock(o.startsAt)}') else line(Icons.timelapse_rounded, 'Sur place dès ${clock(o.startsAt)}, durée possible inconnue'),
              line(Icons.logout_rounded, o.leaveHome != null ? 'Partir à ${clock(o.leaveHome!)}' : o.leaveStop != null ? 'Départ de l’arrêt à ${clock(o.leaveStop!)}' : 'Heure de départ inconnue'),
              if (o.leaveBy != null) line(Icons.door_front_door_rounded, 'Repartir à ${clock(o.leaveBy!)} au plus tard'),
              line(Icons.home_rounded, o.home != null ? 'Retour prévu à ${clock(o.home!)}' : 'Heure de retour inconnue'),
              line(Icons.payments_rounded, o.budget.text, color: o.budget.state == 'incomplete' ? p.declared : null),
            ]),
          ),
          if (o.toCheck.where((c) => c != o.budget.text).isNotEmpty) ...[
            const SizedBox(height: Space.s),
            Text('À vérifier', style: TextStyle(color: p.declared, fontWeight: FontWeight.w700)),
            for (final c in o.toCheck.where((c) => c != o.budget.text)) Padding(padding: const EdgeInsets.only(top: 2), child: Text(c)),
          ],
          const SizedBox(height: Space.s),
          FilledButton.icon(
            onPressed: () => context.push(o.route, extra: o.start),
            icon: const Icon(Icons.fact_check_rounded),
            label: Text(known ? 'Préparer cette sortie' : 'Vérifier le retour', semanticsLabel: '${known ? 'Préparer cette sortie' : 'Vérifier le retour'} : ${o.title}'),
          ),
        ]),
      ),
    );
  }
}

class _NameForm extends StatefulWidget {
  const _NameForm();
  @override
  State<_NameForm> createState() => _NameFormState();
}

class _NameFormState extends State<_NameForm> {
  final _c = TextEditingController();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          key: const Key('point-name'), controller: _c, maxLength: 60, autofocus: true,
          decoration: const InputDecoration(labelText: 'Nom', helperText: 'Un nom suffit. L’adresse n’est pas demandée.', helperMaxLines: 8),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: Space.s),
        PrimaryAction(key: const Key('point-ok'), label: 'Utiliser ce nom', onPressed: _c.text.trim().isEmpty ? null : () => Navigator.pop(context, _c.text.trim())),
      ]);
}
