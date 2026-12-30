import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/outing_check.dart';
import '../../core/api/outing_intent.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../assistant/voice_input.dart';
import 'outing_check_screen.dart' show AnswerRow, clockText;

const _examples = ['Concert samedi avec deux amis, rentré avant minuit', 'Restaurant demain à 19 h 30', 'Musée samedi à 14 h'];

/// « Préparer une sortie », écrans 1 à 3 : l'envie, ce qui a été compris, trois choix au plus.
/// Rien n'est enregistré ici : la sortie n'existe qu'après « Garder », sur l'écran de vérification.
class PrepareScreen extends ConsumerStatefulWidget {
  final String? initial;
  const PrepareScreen({super.key, this.initial});
  @override
  ConsumerState<PrepareScreen> createState() => _PrepareScreenState();
}

enum _Step { wish, understood, choices }

class _PrepareScreenState extends ConsumerState<PrepareScreen> {
  late final _wish = TextEditingController(text: widget.initial ?? '');
  final _scroll = ScrollController();
  var _step = _Step.wish;
  /// Corrections faites à l'écran 2 : seules celles-ci partent, le reste vient de la phrase.
  Map<String, Object?> _fix = {};
  OutingIntent? _answer;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_wish.text.trim().length >= 3) WidgetsBinding.instance.addPostFrameCallback((_) => _understand());
  }

  @override
  void dispose() {
    _wish.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _go(_Step s) {
    setState(() {
      _step = s;
      _error = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _understand({Map<String, Object?>? fix}) async {
    if (_busy) return;
    final text = _wish.text.trim();
    if (text.length < 3) return setState(() => _error = 'Dites ou écrivez votre envie en quelques mots.');
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final wanted = fix ?? const {};
    try {
      final r = await ref.read(repositoryProvider).outingIntent({'text': text, ...wanted});
      if (!mounted) return;
      _fix = {...wanted};
      _answer = r;
      _go(_Step.understood);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change(String key, Object? value) => _understand(fix: {..._fix, key: value});

  static String _hm(TimeOfDay t) => '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
  static TimeOfDay _time(String hm) => TimeOfDay(hour: int.parse(hm.substring(0, 2)), minute: int.parse(hm.substring(3, 5)));

  Future<void> _pickKind() async {
    final v = await showActionSheet<String>(context, title: 'Quelle sortie ?', actions: [for (final k in _answer!.kinds) (Icons.local_activity_outlined, _capital(k.label), null, k.id)]);
    if (v != null && mounted) await _change('kind', v);
  }

  Future<void> _pickDay() async {
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day), said = DateTime.parse(_answer!.understood.date);
    final d = await showDatePicker(context: context, initialDate: said.isBefore(today) ? today : said, firstDate: today, lastDate: today.add(const Duration(days: 365)), helpText: 'Jour de la sortie');
    if (d != null && mounted) await _change('date', DateFormat('yyyy-MM-dd').format(d));
  }

  Future<void> _pickStart() async {
    final t = await showTimePicker(context: context, initialTime: _time(_answer!.understood.startTime), helpText: 'Heure de début');
    if (t != null && mounted) await _change('startTime', _hm(t));
  }

  Future<void> _pickReturn() async {
    final now = _answer!.understood.returnBy;
    final choice = await showActionSheet<String>(context, title: 'Rentrer au plus tard', actions: [
      (Icons.schedule_rounded, 'Choisir une heure', null, 'pick'),
      (Icons.block_rounded, 'Pas d’heure limite', null, 'none'),
    ]);
    if (!mounted || choice == null) return;
    if (choice == 'none') return _change('returnBy', null);
    final t = await showTimePicker(context: context, initialTime: _time(now ?? '23:30'), helpText: 'Chez vous au plus tard');
    if (t != null && mounted) await _change('returnBy', _hm(t));
  }

  Future<void> _pickBudget() async {
    final v = await showActionSheet<int>(context, title: 'Budget de la sortie', actions: [
      for (final e in const [15, 30, 45, 60, 100]) (Icons.euro_rounded, '$e € au plus', null, e * 100),
      (Icons.block_rounded, 'Pas de budget fixé', null, 0),
    ]);
    if (v != null && mounted) await _change('budgetCents', v == 0 ? null : v);
  }

  void _choose(OutingChoice c) {
    final u = _answer!.understood;
    context.push(c.checkRoute(u.date), extra: OutingStart(door: {'returnBy': ?u.returnBy}));
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _step == _Step.wish,
        onPopInvokedWithResult: (did, _) {
          if (!did) _go(_Step.values[_step.index - 1]);
        },
        child: Scaffold(
          appBar: AppBar(title: const BarTitle('Préparer une sortie')),
          bottomNavigationBar: switch (_step) {
            _Step.wish => BottomActionBar(children: [
                PrimaryAction(key: const Key('wish-next'), label: _busy ? 'Un instant…' : 'Continuer', icon: Icons.arrow_forward_rounded, busy: _busy, onPressed: _understand),
              ]),
            _Step.understood when _answer!.choices.isNotEmpty || _answer!.later.isNotEmpty => BottomActionBar(children: [
                PrimaryAction(key: const Key('understood-next'), label: 'C’est bien ça', icon: Icons.check_rounded, busy: _busy, onPressed: () => _go(_Step.choices)),
              ]),
            _ => null,
          },
          body: ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            // Annoncé à chaque étape : TalkBack sait que l'écran a changé.
            Semantics(
              container: true,
              liveRegion: true,
              header: true,
              child: Text(switch (_step) { _Step.wish => 'De quoi avez-vous envie ?', _Step.understood => 'Voilà ce que j’ai compris', _Step.choices => 'Choisissez, puis vérifions' }, style: Theme.of(context).textTheme.headlineMedium),
            ),
            const SizedBox(height: Space.s),
            if (_busy) const LinearProgressIndicator(semanticsLabel: 'Recherche en cours'),
            if (_error != null) Semantics(liveRegion: true, child: Text(_error!, key: const Key('prepare-error'), style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w700))),
            ...switch (_step) { _Step.wish => _wishStep(), _Step.understood => _understoodStep(), _Step.choices => _choicesStep() },
          ]),
        ),
      );

  List<Widget> _wishStep() => [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: TextField(
              key: const Key('wish'),
              controller: _wish,
              minLines: 2,
              maxLines: 6,
              maxLength: 500,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _understand(),
              decoration: const InputDecoration(labelText: 'Votre envie', counterText: ''),
            ),
          ),
          const SizedBox(width: Space.s),
          VoiceInputButton(onText: (t) => setState(() => _wish.text = t)),
        ]),
        const SizedBox(height: Space.s),
        const Text('Quoi, quel jour, avec qui, et l’heure de votre retour.'),
        const SizedBox(height: Space.m),
        Text('Par exemple', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: Space.s),
        Wrap(spacing: Space.s, runSpacing: Space.s, children: [for (final e in _examples) SuggestionChip(label: e, onTap: () => setState(() => _wish.text = e))]),
        const SizedBox(height: Space.m),
        Text('La bêta connaît Nancy seulement. Votre phrase n’est pas gardée.', style: TextStyle(color: context.palette.muted)),
      ];

  List<Widget> _understoodStep() {
    final a = _answer!, u = a.understood;
    String mark(String key, String v) => u.assumed.contains(key) ? '$v (supposé)' : v;
    return [
      // En premier : ce qui n'a pas été compris change la confiance à donner aux lignes.
      if (a.message != null) ...[
        Semantics(liveRegion: true, child: Text(a.message!, key: const Key('prepare-message'), style: const TextStyle(fontWeight: FontWeight.w700))),
        const SizedBox(height: Space.s),
      ],
      Text('Touchez une ligne pour la corriger.', style: Theme.of(context).textTheme.bodyLarge),
      const SizedBox(height: Space.s),
      GlassCard(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Column(children: [
          AnswerRow(key: const Key('fix-kind'), icon: Icons.local_activity_outlined, label: 'Sortie', value: u.activity == null ? 'À choisir' : _capital(u.activity!), onTap: _busy ? null : _pickKind),
          AnswerRow(key: const Key('fix-date'), icon: Icons.event_rounded, label: 'Jour', value: mark('date', _capital(u.dateLabel)), onTap: _busy ? null : _pickDay),
          AnswerRow(key: const Key('fix-start'), icon: Icons.schedule_rounded, label: 'Début', value: mark('startTime', clockText(u.startTime)), onTap: _busy ? null : _pickStart),
          AnswerRow(key: const Key('fix-return'), icon: Icons.home_rounded, label: 'Chez vous au plus tard', value: u.returnBy == null ? 'Pas d’heure limite' : mark('returnBy', clockText(u.returnBy!)), onTap: _busy ? null : _pickReturn),
          AnswerRow(key: const Key('fix-budget'), icon: Icons.euro_rounded, label: 'Budget', value: u.budgetCents == null ? 'Non précisé' : '${(u.budgetCents! / 100).toStringAsFixed(u.budgetCents! % 100 == 0 ? 0 : 2).replaceAll('.', ',')} € au plus', onTap: _busy ? null : _pickBudget),
        ]),
      ),
      const SizedBox(height: Space.m),
      Text([if (u.city != null) 'Ville : ${u.city}.', if (u.companions != null) 'Vous sortez ${u.companions}.'].join(' ')),
      if (!a.needsDeclared) ...[
        const SizedBox(height: Space.s),
        const Text('Vos besoins ne sont pas renseignés. Je regarde l’entrée sans marche et les toilettes adaptées.', style: TextStyle(fontWeight: FontWeight.w700)),
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => context.push('/profile/needs'), child: const Text('Renseigner mes besoins'))),
      ],
      TextButton(onPressed: () => _go(_Step.wish), child: const Text('Redire mon envie')),
    ];
  }

  List<Widget> _choicesStep() {
    final a = _answer!, p = context.palette;
    return [
      Text('Le point le plus fragile de chaque lieu est écrit en premier.', style: Theme.of(context).textTheme.bodyLarge),
      for (final c in a.choices) Padding(padding: const EdgeInsets.only(top: Space.m), child: _ChoiceCard(c, onChoose: () => _choose(c))),
      if (a.later.isNotEmpty) ...[
        const SectionHeader('Prochaines dates publiées'),
        GlassCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final e in a.later)
              ListTile(
                key: Key('later-${e.id}'),
                minTileHeight: 56,
                title: Text(e.title),
                subtitle: Text('${_capital(e.dateLabel)}, ${clockText(e.startTime)} · ${e.venue}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/events/${e.id}'),
              ),
          ]),
        ),
      ],
      const SizedBox(height: Space.m),
      Text(a.note, style: TextStyle(color: p.muted)),
      TextButton(onPressed: () => _go(_Step.understood), child: const Text('Corriger ma demande')),
    ];
  }
}

String _capital(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// Un choix : le nom, puis le maillon le plus faible, puis le reste.
class _ChoiceCard extends StatelessWidget {
  final OutingChoice c;
  final VoidCallback onChoose;
  const _ChoiceCard(this.c, {required this.onChoose});

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final worst = c.facts.isEmpty ? 'unknown' : c.facts.first.level;
    final (IconData icon, Color color) = switch (worst) {
      'verified' => (Icons.check_circle_rounded, p.verified),
      'declared' => (Icons.info_rounded, p.declared),
      'unmet' => (Icons.block_rounded, p.danger),
      _ => (Icons.help_rounded, p.declared),
    };
    return GlassCard(
      key: Key('choice-${c.key}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(c.title, style: t.titleLarge)),
        if (c.isDemo) const Align(alignment: Alignment.centerLeft, child: DemoBadge()),
        const SizedBox(height: Space.s),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: Space.s),
          Expanded(child: Text(c.weakest, style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
        for (final f in c.facts.skip(1)) Padding(padding: const EdgeInsets.only(top: 4, left: 32), child: Text('${f.label} : ${switch (f.level) { 'verified' => 'vérifié', 'declared' => 'déclaré', 'unmet' => 'non, d’après la source', _ => 'inconnu' }}')),
        const SizedBox(height: Space.s),
        if (c.venue != c.title) Text(c.venue),
        if (c.address.isNotEmpty) Text(c.address, style: TextStyle(color: p.muted)),
        Text(c.published ? 'Début publié : ${clockText(c.startTime)}' : 'Heure souhaitée : ${clockText(c.startTime)}'),
        Text(c.price),
        if (c.warning != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(c.warning!, style: const TextStyle(fontWeight: FontWeight.w700))),
        const SizedBox(height: Space.m),
        FilledButton(key: Key('check-${c.key}'), onPressed: onChoose, child: const Text('Vérifier l’aller et le retour')),
        TextButton(onPressed: () => context.push(c.detailRoute), child: Text(c.placeId == null ? 'Voir l’événement' : 'Voir la fiche du lieu')),
      ]),
    );
  }
}
