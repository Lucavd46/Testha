import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/field_reports.dart' show OutingTemplate;
import '../../core/api/outing_check.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// « 00 h 24 » : lu correctement par un lecteur d'écran, et sans confusion avec une durée.
String clock(DateTime d) => DateFormat("HH 'h' mm", 'fr_FR').format(d);
String clockText(String hm) => hm.replaceFirst(':', ' h ');
String minutesText(int m) => m < 60 ? '$m min' : '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${'${m % 60}'.padLeft(2, '0')}'}';

/// « Vérifier ma sortie » : aller et retour porte à porte. Rien n'est enregistré avant « Garder ».
class OutingCheckScreen extends ConsumerStatefulWidget {
  final OutingSubject subject;
  /// Sortie refaite ou modèle : préférences reprises, jour à choisir, tout le reste recalculé.
  final OutingTemplate? from;
  /// Hypothèses déjà données ailleurs (« J'ai 2 heures ») : reprises telles quelles, modifiables ici.
  final OutingStart? start;
  const OutingCheckScreen({super.key, required this.subject, this.from, this.start});
  @override
  ConsumerState<OutingCheckScreen> createState() => _OutingCheckScreenState();
}

class _OutingCheckScreenState extends ConsumerState<OutingCheckScreen> {
  /// Réponses de la personne ; seules celles qu'elle a données partent au serveur.
  late DoorSettings _door = {...?widget.from?.door, ...?widget.start?.door};
  /// Réglages d'avant la modification prévisualisée.
  DoorSettings? _before;
  String? _preview;
  late DateTime _day;
  TimeOfDay _time = const TimeOfDay(hour: 19, minute: 30);
  bool _timeChanged = false;
  OutingCheck? _check;
  String? _error;
  bool _busy = false;
  bool _saving = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    // Samedi qui vient : proposé, visible et modifiable avant tout calcul.
    _day = DateTime(now.year, now.month, now.day + ((DateTime.saturday - now.weekday) % 7 == 0 ? 7 : (DateTime.saturday - now.weekday) % 7));
    final s = widget.subject;
    final day = DateTime.tryParse(s.date ?? ''), at = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(s.time ?? '');
    final chosen = day != null && at != null;
    if (chosen) {
      _day = day;
      _time = TimeOfDay(hour: int.parse(at[1]!), minute: int.parse(at[2]!));
    }
    final kept = widget.from?.startTime?.split(':').map(int.parse).toList();
    if (kept != null) _time = TimeOfDay(hour: kept[0], minute: kept[1]);
    if ((!s.needsTime || chosen) && !s.isEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  bool get _sendTime => widget.subject.needsTime || _timeChanged;
  Json get _body => {
        ...widget.subject.toJson(),
        if (_sendTime) 'date': DateFormat('yyyy-MM-dd').format(_day),
        if (_sendTime) 'startTime': _hm(_time),
        'transport': ?(widget.start?.transport ?? widget.from?.transport),
        'door': _door,
      };

  Future<void> _run() async {
    final mine = ++_request;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref.read(repositoryProvider).checkOuting(_body);
      if (!mounted || mine != _request) return;
      setState(() {
        _check = r;
        final at = r.startTime.split(':').map(int.parse).toList();
        _day = DateTime.parse(r.date);
        _time = TimeOfDay(hour: at[0], minute: at[1]);
      });
    } catch (e) {
      if (!mounted || mine != _request) return;
      // Les réponses restent à l'écran ; l'ancien résultat, lui, ne correspond plus.
      setState(() {
        _error = ApiException.from(e).message;
        _check = null;
      });
    } finally {
      if (mounted && mine == _request) setState(() => _busy = false);
    }
  }

  void _set(String key, Object? value) {
    _door = {..._door, key: value};
    _before = null;
    _preview = null;
    // Avant la première vérification, on laisse remplir ; ensuite, le résultat suit chaque réponse.
    if (_check != null || !widget.subject.needsTime) {
      _run();
    } else {
      setState(() {});
    }
  }

  void _try(DoorChange c) {
    _before ??= Map.of(_door);
    _preview = c.label;
    // La modification part des réglages appliqués par le serveur : on n'envoie que ce qu'elle change vraiment.
    final now = _check!.settings;
    _door = {..._door, for (final e in c.door.entries) if (now[e.key] != e.value) e.key: e.value};
    _run();
  }

  void _undo() {
    _door = _before!;
    _before = null;
    _preview = null;
    _run();
  }

  Future<void> _keep(OutingProposal p) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final plan = await ref.read(repositoryProvider).saveOuting({..._body, 'proposalId': p.id});
      ref.invalidate(plansProvider);
      ref.invalidate(homeProvider);
      ref.invalidate(planProvider(plan.id));
      if (!mounted) return;
      showDone(context, 'Brouillon enregistré. Relisez-le avant de le valider.');
      // Venu du plan lui-même : on y revient, au lieu d'en empiler une copie.
      if (plan.id == widget.subject.planId && context.canPop()) {
        context.pop();
      } else {
        context.pushReplacement('/plans/${plan.id}');
      }
    } catch (e) {
      final err = ApiException.from(e);
      if (!mounted) return;
      showMessage(context, err.message);
      if (err.code == 'proposal_gone' || err.code == 'plan_changed') await _run();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _day.isBefore(now) ? now : _day, firstDate: now, lastDate: now.add(const Duration(days: 365)), helpText: 'Jour de la sortie');
    if (d != null) _when(day: d);
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time, helpText: 'Heure de début');
    if (t != null) _when(time: t);
  }

  void _when({DateTime? day, TimeOfDay? time}) {
    setState(() {
      _day = day ?? _day;
      _time = time ?? _time;
      _timeChanged = true;
    });
    if (_check != null) _run();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final c = _check;
    if (widget.subject.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const BarTitle('Vérifier ma sortie')),
        body: ErrorPanel(message: 'Choisissez d’abord un lieu, un événement ou un plan.', onRetry: () => context.go('/explore')),
      );
    }
    final fixed = c?.fixedTime ?? !widget.subject.needsTime;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Vérifier ma sortie')),
      bottomNavigationBar: c != null
          ? null
          : BottomActionBar(children: [
              PrimaryAction(key: const Key('run-check'), icon: Icons.fact_check_rounded, label: _error == null ? 'Vérifier l’aller et le retour' : 'Réessayer', busy: _busy, onPressed: _run),
            ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl),
        children: [
          if (c != null) ...[
            Semantics(header: true, child: Text(c.title, style: t.headlineSmall)),
            Text([if (c.placeName != c.title) c.placeName, c.city].where((x) => x.isNotEmpty).join(', '), style: TextStyle(color: p.muted)),
            if (c.isDemo) const Padding(padding: EdgeInsets.only(top: Space.xs), child: Align(alignment: Alignment.centerLeft, child: DemoBadge())),
          ] else
            Text('Aller, retour et temps jusqu’à chez vous. Rien n’est enregistré tant que vous ne gardez pas une proposition.', style: t.bodyLarge?.copyWith(color: p.muted)),
          if (widget.from != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: Text('Vos choix de « ${widget.from!.name} » sont repris. Choisissez le jour : horaires, accès et prix sont vérifiés de nouveau.', key: const Key('reused-from'), style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          if (widget.start != null) const Padding(padding: EdgeInsets.only(top: Space.s), child: Text('Votre temps et vos durées sont repris. Vous pouvez tout changer ici.', key: Key('reused-start'), style: TextStyle(fontWeight: FontWeight.w600))),
          const SizedBox(height: Space.m),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.m),
              child: Semantics(liveRegion: true, child: Text(_error!, key: const Key('check-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
            ),
          if (_busy) const Padding(padding: EdgeInsets.only(bottom: Space.m), child: LinearProgressIndicator(semanticsLabel: 'Calcul en cours')),
          if (_preview != null && c != null) _previewCard(p),
          if (c != null) ..._result(c, p, t),
          SectionHeader(c == null ? 'Quand ?' : 'Vos réponses'),
          GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (!fixed) ...[
                AnswerRow(icon: Icons.event_rounded, label: 'Jour', value: DateFormat('EEEE d MMMM', 'fr_FR').format(_day), onTap: _pickDay),
                AnswerRow(icon: Icons.schedule_rounded, label: 'Début', value: clockText(_hm(_time)), onTap: _pickTime),
              ],
              _time2('leaveAt', Icons.logout_rounded, 'Heure de sortie du lieu', c?.assumedLeaveAt == null ? 'Je ne sais pas' : '${clockText(c!.assumedLeaveAt!)} (supposée)'),
              _time2('returnBy', Icons.home_rounded, 'Être chez moi avant', 'Pas d’heure limite', extra: c?.returnByFromProfile == true ? ' (votre profil)' : ''),
            ]),
          ),
          if (c?.marginApplied == true) Padding(padding: const EdgeInsets.only(top: Space.s), child: Text('Votre marge personnelle de ${c!.settings['comfortMinutes']} min est comptée avant votre heure limite.', key: const Key('margin-applied'), style: TextStyle(color: p.muted))),
          if (c?.reused == true) Padding(padding: const EdgeInsets.only(top: Space.s), child: Text('Vos durées sont reprises de votre dernière sortie gardée. Changez-les si besoin.', style: TextStyle(color: p.muted))),
          const SizedBox(height: Space.s),
          MoreContent(always: true, about: 'temps jusqu’à l’arrêt, marges', children: [
            GlassCard(
              padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final f in _durations) _duration(f, c),
                _time2('arriveBy', Icons.flag_rounded, 'Arriver sur place avant', 'Pas d’heure précise'),
              ]),
            ),
          ]),
          if (c != null) ...[const SizedBox(height: Space.m), Text(c.note, style: TextStyle(color: p.muted))],
        ],
      ),
    );
  }

  Widget _previewCard(Palette p) => Padding(
        padding: const EdgeInsets.only(bottom: Space.m),
        child: GlassCard(
          key: const Key('preview'),
          tint: p.primary.withValues(alpha: 0.10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(liveRegion: true, child: Text('Aperçu : ${_preview!.replaceFirst('Voir ', '')}', style: const TextStyle(fontWeight: FontWeight.w700))),
            const Text('Rien n’est enregistré.'),
            TextButton.icon(onPressed: _busy ? null : _undo, icon: const Icon(Icons.undo_rounded), label: const Text('Revenir à ma demande')),
          ]),
        ),
      );

  List<Widget> _result(OutingCheck c, Palette p, TextTheme t) => [
        for (final q in c.questions.where((q) => q.field != 'leaveAt' || c.questions.length == 1))
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: OutlinedButton.icon(
              key: Key('question-${q.field}'),
              style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap), alignment: Alignment.centerLeft),
              onPressed: _busy ? null : () => _answer(q.field, q.route, c),
              icon: const Icon(Icons.help_rounded),
              label: Text(q.text),
            ),
          ),
        if (c.headline != null || c.access.isNotEmpty) ...[
          GlassCard(
            key: const Key('access'),
            tint: p.declared.withValues(alpha: 0.10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.accessible_rounded, color: p.declared),
                const SizedBox(width: Space.s),
                Expanded(child: Semantics(header: true, child: Text('Accès au lieu : à confirmer', style: t.titleMedium?.copyWith(color: p.declared)))),
              ]),
              if (c.headline != null) Text(c.headline!),
              for (final a in c.access) ...[
                Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('${a.topic} : ${a.text}${a.source == null ? '' : ' ${a.source}.'}')),
                if (a.phone != null)
                  TextButton.icon(onPressed: () => launchUrl(Uri(scheme: 'tel', path: a.phone!.replaceAll(' ', ''))), icon: const Icon(Icons.phone_rounded), label: Text('${a.action} · ${a.phone}', semanticsLabel: '${a.action}, pour : ${a.topic}')),
              ],
            ]),
          ),
          const SizedBox(height: Space.m),
        ],
        if (c.noTransit != null) Padding(padding: const EdgeInsets.only(bottom: Space.m), child: Text('Transports en commun : ${c.noTransit}', key: const Key('no-transit'))),
        for (final x in c.proposals)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.m),
            child: _ProposalCard(x, busy: _busy || _saving, onTry: _try, onKeep: () => _keep(x)),
          ),
      ];

  Future<void> _answer(String field, String? route, OutingCheck c) async {
    if (route != null) {
      await context.push(route);
      if (mounted) _run();
    } else if (field == 'leaveAt') {
      await _askTime(field, 'Heure de sortie du lieu', 'Je ne sais pas');
    } else {
      await _askMinutes(_durations.firstWhere((f) => f.key == field), c);
    }
  }

  Object? _value(String key) => _door.containsKey(key) ? _door[key] : _check?.settings[key];

  Widget _time2(String key, IconData icon, String label, String none, {String extra = ''}) {
    final v = _value(key) as String?;
    return AnswerRow(key: Key('answer-$key'), icon: icon, label: label, value: v == null ? none : '${clockText(v)}${_door.containsKey(key) ? '' : extra}', onTap: _busy ? null : () => _askTime(key, label, none.contains('supposée') ? 'Je ne sais pas' : none));
  }

  Widget _duration(DurationField f, OutingCheck? c) {
    final v = _value(f.key) as int?;
    return AnswerRow(
      key: Key('answer-${f.key}'),
      icon: f.icon,
      label: f.label,
      value: v == null && f.key == 'tripBackMinutes' && !_door.containsKey(f.key) && c?.settings.containsKey(f.key) != true ? 'Comme l’aller' : v == null ? (f.key == 'settleMinutes' ? 'Non précisé : ${c?.defaultSettle ?? 30} min comptées' : f.none) : (v == 0 ? 'Aucun (0 min)' : minutesText(v)),
      onTap: _busy ? null : () => _askMinutes(f, c),
    );
  }

  Future<void> _askTime(String key, String label, String none) async {
    final v = _value(key) as String?;
    final choice = await showActionSheet<String>(context, title: label, actions: [
      (Icons.schedule_rounded, v == null ? 'Choisir une heure' : 'Changer l’heure (${clockText(v)})', null, 'pick'),
      (Icons.block_rounded, none, null, 'none'),
    ]);
    if (!mounted || choice == null) return;
    if (choice == 'none') return _set(key, null);
    final start = (v ?? _check?.assumedLeaveAt ?? '23:00').split(':').map(int.parse).toList();
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: start[0], minute: start[1]), helpText: label);
    if (t != null) _set(key, _hm(t));
  }

  Future<void> _askMinutes(DurationField f, OutingCheck? c) async {
    final r = await showAppSheet<({int? minutes})>(context, title: f.label, builder: (_) => MinutesSheet(f, _value(f.key) as int?));
    if (r != null && mounted) _set(f.key, r.minutes);
  }

  static String _hm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class DurationField {
  final String key, label, hint, none;
  final IconData icon;
  final int max;
  const DurationField(this.key, this.icon, this.label, this.hint, this.max, {this.none = 'Je ne sais pas'});
}

const _durations = [
  DurationField('homeToStopMinutes', Icons.directions_walk_rounded, 'De chez moi à l’arrêt', 'Votre temps habituel, sans donner d’adresse.', 120),
  DurationField('stopToHomeMinutes', Icons.night_shelter_rounded, 'De l’arrêt à chez moi', 'Le soir, ce trajet peut être plus long que l’aller.', 120),
  DurationField('tripMinutes', Icons.local_taxi_rounded, 'Trajet en voiture ou taxi', 'De porte à porte, installation dans le véhicule comprise.', 1440),
  DurationField('tripBackMinutes', Icons.keyboard_return_rounded, 'Retour en voiture ou taxi', 'S’il ne dure pas comme l’aller.', 1440),
  DurationField('prepMinutes', Icons.checkroom_rounded, 'Me préparer', 'Pour cette sortie seulement.', 300, none: 'Durée du profil'),
  DurationField('settleMinutes', Icons.chair_rounded, 'Entrer et m’installer', 'Contrôle, ascenseur, placement.', 180, none: 'Non précisé'),
  DurationField('connectionMinutes', Icons.transfer_within_a_station_rounded, 'Marge avant chaque bus', 'Temps d’avance souhaité à l’arrêt et aux correspondances.', 60, none: 'Marge du profil'),
  DurationField('comfortMinutes', Icons.hourglass_bottom_rounded, 'Marge avant l’heure limite', 'Temps d’avance souhaité en rentrant chez vous.', 180, none: 'Aucune marge demandée'),
];

/// Choix d'une durée en un appui, ou à la minute près. « Je ne sais pas » et « 0 » sont deux réponses différentes.
class MinutesSheet extends StatefulWidget {
  final DurationField field;
  final int? value;
  /// Faux quand « je ne sais pas » n'est pas une réponse possible.
  final bool optional;
  const MinutesSheet(this.field, this.value, {super.key, this.optional = true});
  @override
  State<MinutesSheet> createState() => _MinutesSheetState();
}

class _MinutesSheetState extends State<MinutesSheet> {
  late int _v = widget.value ?? 10;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.field.hint, style: TextStyle(color: context.palette.muted)),
        const SizedBox(height: Space.m),
        Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          for (final m in const [0, 5, 10, 15, 20, 30, 45, 60])
            if (m <= widget.field.max) OutlinedButton(onPressed: () => Navigator.pop(context, (minutes: m)), child: Text(m == 0 ? 'Aucun (0 min)' : '$m min')),
        ]),
        const SizedBox(height: Space.m),
        StepperField(label: 'À la minute près', value: _v, min: 0, max: widget.field.max, format: minutesText, onChanged: (v) => setState(() => _v = v)),
        const SizedBox(height: Space.m),
        PrimaryAction(label: 'Utiliser ${minutesText(_v)}', onPressed: () => Navigator.pop(context, (minutes: _v))),
        if (widget.optional) ...[const SizedBox(height: Space.s), OutlinedButton(onPressed: () => Navigator.pop(context, (minutes: null)), child: Text(widget.field.none))],
      ]);
}

class AnswerRow extends StatelessWidget {
  final IconData icon;
  final String label, value;
  final VoidCallback? onTap;
  const AnswerRow({super.key, required this.icon, required this.label, required this.value, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListRow(
      onTap: onTap,
      child: Row(children: [
        Icon(icon, color: p.primary),
        const SizedBox(width: Space.m),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: p.muted)),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
        Icon(Icons.edit_rounded, size: 20, color: p.muted),
      ]),
    );
  }
}

class _ProposalCard extends StatelessWidget {
  final OutingProposal x;
  final bool busy;
  final ValueChanged<DoorChange> onTry;
  final VoidCallback onKeep;
  const _ProposalCard(this.x, {required this.busy, required this.onTry, required this.onKeep});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final (String label, Color color, IconData icon) = switch (x.verdict) {
      'ok' => ('Possible', p.verified, Icons.check_circle_rounded),
      'to_confirm' => ('À confirmer', p.declared, Icons.pending_rounded),
      _ => ('Ne convient pas', p.danger, Icons.block_rounded),
    };
    return GlassCard(
      key: Key('proposal-${x.mode}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        MergeSemantics(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, color: color),
              const SizedBox(width: Space.s),
              Expanded(child: Text(label, style: t.titleMedium?.copyWith(color: color))),
            ]),
            Semantics(header: true, child: Text(x.title, style: t.titleLarge)),
          ]),
        ),
        const SizedBox(height: Space.s),
        DoorFacts(x.door),
        for (final i in x.issues) ...[
          Padding(
            padding: const EdgeInsets.only(top: Space.s),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(switch (i.level) { 'blocking' => Icons.block_rounded, 'missing' => Icons.help_rounded, _ => Icons.warning_rounded }, size: 20, color: i.level == 'blocking' ? p.danger : p.declared),
              const SizedBox(width: Space.s),
              Expanded(child: Text(i.text)),
            ]),
          ),
          if (i.change != null) OutlinedButton.icon(onPressed: busy ? null : () => onTry(i.change!), icon: const Icon(Icons.visibility_rounded), label: Text(i.change!.label)),
        ],
        const SizedBox(height: Space.s),
        if (x.costKnown != null) Text(x.costKnown!),
        Text(x.costMissing, style: TextStyle(color: p.muted)),
        MoreContent(always: true, about: 'le trajet, étape par étape', children: [
          DoorTimeline(x.door),
          if (x.toConfirm.isNotEmpty) ...[
            const SizedBox(height: Space.s),
            Text('À vérifier avant de partir', style: t.titleSmall),
            for (final c in x.toConfirm) Padding(padding: const EdgeInsets.only(top: 2), child: Text('• $c')),
          ],
        ]),
        if (x.verdict != 'refused') FilledButton.tonal(onPressed: busy ? null : onKeep, child: Text('Garder cette proposition', semanticsLabel: 'Garder : ${x.title}')),
      ]),
    );
  }
}

/// Les quatre heures qui comptent, et la marge. Une heure inconnue est dite inconnue.
class DoorFacts extends StatelessWidget {
  final DoorToDoor d;
  const DoorFacts(this.d, {super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget row(String label, String value, {Color? color}) => MergeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: Space.s, children: [
              Text(label, style: TextStyle(color: p.muted)),
              Text(value, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
            ]),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.leaveHome != null) row(d.leaveFrom == null ? 'Partir de chez vous' : 'Partir (${d.leaveFrom})', clock(d.leaveHome!)) else if (d.leaveStop != null) row('Être à l’arrêt', '${clock(d.leaveStop!)} (temps depuis chez vous inconnu)') else row('Partir de chez vous', 'Heure inconnue'),
      row('Sortir du lieu', clock(d.leaveVenue)),
      if (d.latestExit != null) row('Dernière heure pour sortir', clock(d.latestExit!)),
      if (d.home != null)
        row(d.returnTo == null ? 'Arriver chez vous' : 'Arriver (${d.returnTo})', clock(d.home!), color: d.state == 'late' ? p.danger : null)
      else if (d.backAtStop != null)
        row('Revenir à l’arrêt', '${clock(d.backAtStop!)} (puis durée inconnue)')
      else
        row(d.returnTo == null ? 'Arriver chez vous' : 'Arriver (${d.returnTo})', 'Heure inconnue'),
      if (d.overrunMinutes != null)
        row('Dépassement', '${minutesText(d.overrunMinutes!)} après ${clock(d.deadline!)}', color: p.danger)
      else if (d.marginMinutes != null)
        row('Marge', '${minutesText(d.marginMinutes!)} avant ${clock(d.deadline!)}${d.missingMinutes == null ? '' : ', il manque ${minutesText(d.missingMinutes!)}'}', color: d.missingMinutes == null ? p.verified : p.declared),
    ]);
  }
}

IconData segmentIcon(String kind) => switch (kind) { 'ride' => Icons.directions_bus_rounded, 'wait' => Icons.hourglass_empty_rounded, 'activity' => Icons.celebration_rounded, 'settle' => Icons.chair_rounded, 'trip' => Icons.route_rounded, 'transfer' => Icons.transfer_within_a_station_rounded, _ => Icons.accessible_forward_rounded };

/// Chronologie datée : le jour est écrit dès qu'il change.
class DoorTimeline extends StatelessWidget {
  final List<DoorSegment> segments;
  /// Étape actuelle, pendant la sortie : dite aussi en toutes lettres.
  final int? current;
  DoorTimeline(DoorToDoor d, {super.key}) : segments = d.segments, current = null;
  const DoorTimeline.steps(this.segments, {super.key, this.current});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final rows = <Widget>[];
    int? day;
    String? way;
    for (final (i, s) in segments.indexed) {
      if (s.way != way) {
        way = s.way;
        rows.add(Padding(padding: const EdgeInsets.only(top: Space.s), child: Semantics(header: true, child: Text(switch (s.way) { 'outbound' => 'Aller', 'inbound' => 'Retour', _ => 'Sur place' }, style: t.titleSmall))));
      }
      if (s.from != null && s.from!.day != day) {
        day = s.from!.day;
        rows.add(_day(s.from!, p));
      }
      rows.add(MergeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(current != null && i < current! ? Icons.check_circle_rounded : segmentIcon(s.kind), size: 20, color: p.primary),
            const SizedBox(width: Space.s),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (i == current) Text('Étape actuelle', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700)),
                Text(s.from == null || s.to == null ? 'Durée inconnue' : '${clock(s.from!)} à ${clock(s.to!)} · ${minutesText(s.minutes!)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(s.label),
                Text(switch (s.basis) { 'published' => 'Horaires publiés', 'declared' => 'Donné par vous', 'default' => 'Valeur par défaut', 'estimated' => 'Estimation', _ => 'À préciser' }, style: TextStyle(color: p.muted, fontSize: 13)),
              ]),
            ),
          ]),
        ),
      ));
      if (s.to != null && s.to!.day != day) {
        day = s.to!.day;
        rows.add(_day(s.to!, p));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }

  Widget _day(DateTime d, Palette p) => Padding(padding: const EdgeInsets.only(top: 4), child: Text(DateFormat('EEEE d MMMM', 'fr_FR').format(d), style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)));
}
