import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/ideas.dart';
import '../../core/api/models.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../core/api/spontaneous.dart' show spanText;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../explore/explore_map.dart';
import '../profile/account_screens.dart' show pickStop;
import 'idea_forms.dart';
import 'outing_check_screen.dart' show clock, clockText, minutesText;

/// Les deux entrées, dans l'accueil et dans Explorer.
class IdeasEntry extends ConsumerWidget {
  const IdeasEntry({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(ideaSettingsProvider);
    // Réglage pas encore lu ou illisible : la durée habituelle, jamais un bouton qui disparaît.
    final quick = s.hasValue ? s.value!.quickMinutes : 120;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (window, icon, label) in [if (quick != null) ('time', Icons.timer_rounded, 'J’ai ${spanText(quick)}'), ('now', Icons.bolt_rounded, 'J’ai du temps maintenant'), ('weekend', Icons.weekend_rounded, 'Des idées ce week-end')])
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: OutlinedButton.icon(
              key: Key('ideas-$window'),
              style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap), alignment: Alignment.centerLeft),
              onPressed: () => context.push(window == 'time' ? '/ideas/time?minutes=$quick' : '/ideas?window=$window'),
              icon: Icon(icon),
              label: Text(label),
            ),
          ),
      ]);
  }
}

/// Au plus trois sorties qui tiennent dans la journée. Rien n'est réservé, enregistré ni ajouté au planning.
class IdeasScreen extends ConsumerStatefulWidget {
  final String window;
  const IdeasScreen({super.key, required this.window});
  @override
  ConsumerState<IdeasScreen> createState() => _IdeasScreenState();
}

enum _View { cards, compare }

class _IdeasScreenState extends ConsumerState<IdeasScreen> {
  late String _window = widget.window == 'weekend' ? 'weekend' : 'now';
  /// Choix valables pour cette recherche seulement ; les réglages gardés sont ailleurs.
  Json _choices = {};
  String? _stopName;
  bool _demo = false;
  IdeasResult? _result;
  ApiException? _error;
  bool _busy = false;
  _View _view = _View.cards;
  int _request = 0;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    if (!mounted) return;
    final mine = ++_request;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref.read(repositoryProvider).searchIdeas({'window': _window, if (_demo) 'dataset': 'demo', ..._choices});
      if (!mounted || mine != _request) return;
      setState(() {
        _result = r;
        if (r.ideas.length < 2) _view = _View.cards;
      });
    } catch (e) {
      if (!mounted || mine != _request) return;
      setState(() {
        _error = ApiException.from(e);
        _result = null;
      });
    } finally {
      if (mounted && mine == _request) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Le bouton touché est en bas, ce qui change est en haut.
  void _top() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _choose(Json change) {
    _choices = {..._choices, ...change};
    _run();
  }

  Future<void> _act(Future<void> Function(Repository r) action, String done) async {
    try {
      await action(ref.read(repositoryProvider));
      if (!mounted) return;
      showDone(context, done);
      await _run();
    } catch (e) {
      final err = ApiException.from(e);
      if (!mounted) return;
      showMessage(context, err.message);
      if (err.code == 'needs_consent_required') context.push('/profile/needs');
    }
  }

  Future<void> _dismiss(String key, String title) async {
    final reason = await askDismissReason(context);
    if (reason != null) await _act((r) => r.dismissIdea(key, title, reason), 'Idée écartée. Vous pouvez la reprendre à tout moment.');
  }

  Future<void> _costs(Idea i) async {
    final costs = await askIdeaCosts(context, i);
    if (costs != null) await _act((r) => r.setIdeaCosts(i.key, i.title, costs), 'Prix enregistrés pour cette idée');
  }

  Future<void> _more(Idea i) async {
    final a = await showActionSheet<String>(context, title: i.title, actions: [
      (Icons.payments_rounded, 'Noter les prix', 'Billet, trajets, accompagnant·e, frais', 'costs'),
      if (i.cultureEventId != null || i.placeId != null) (i.favorite ? Icons.heart_broken_rounded : Icons.favorite_rounded, i.favorite ? 'Retirer des favoris' : 'Ajouter aux favoris', null, 'fav'),
      if (i.cultureEventId != null || i.placeId != null) (Icons.info_rounded, 'Voir la fiche', 'Accès, contact, sources', 'open'),
      i.dismissed ? (Icons.undo_rounded, 'Reprendre cette idée', null, 'restore') : (Icons.block_rounded, 'Écarter cette idée', 'Avec une raison que vous pourrez changer', 'dismiss'),
    ]);
    if (!mounted || a == null) return;
    switch (a) {
      case 'costs':
        await _costs(i);
      case 'fav':
        await _act((r) => i.cultureEventId != null ? r.setEventFavorite(i.cultureEventId!, !i.favorite) : r.setFavorite(i.placeId!, !i.favorite), i.favorite ? 'Retirée des favoris' : 'Ajoutée aux favoris');
      case 'open':
        context.push(i.cultureEventId != null ? '/events/${i.cultureEventId}' : '/places/${i.placeId}');
      case 'restore':
        await _act((r) => r.restoreIdea(i.key), 'Idée reprise');
      case 'dismiss':
        await _dismiss(i.key, i.title);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = _result;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Idées de sortie'), actions: [
        IconButton(
          key: const Key('ideas-settings'), tooltip: 'Budget et trajet', icon: const Icon(Icons.tune_rounded),
          onPressed: () async {
            await context.push('/ideas/settings');
            if (mounted) _run();
          },
        ),
      ]),
      body: ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        SegmentChoice<String>(
          options: const [('now', 'Maintenant'), ('weekend', 'Ce week-end')],
          selected: _window,
          onChanged: (v) {
            // Une heure de départ choisie pour aujourd'hui ne vaut pas pour samedi.
            _choices = {..._choices}..remove('departAt');
            setState(() => _window = v);
            _run();
          },
        ),
        const SizedBox(height: Space.m),
        if (_demo) ...[
          GlassCard(
            tint: p.declared.withValues(alpha: 0.10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Exemples fictifs, pour essayer. Ces lieux n’existent pas.', style: TextStyle(fontWeight: FontWeight.w700)),
              TextButton.icon(onPressed: () => _dataset(false), icon: const Icon(Icons.undo_rounded), label: const Text('Revenir aux vraies sorties')),
            ]),
          ),
          const SizedBox(height: Space.m),
        ],
        if (_busy) const Padding(padding: EdgeInsets.only(bottom: Space.m), child: LinearProgressIndicator(semanticsLabel: 'Recherche en cours')),
        if (_error != null) _failure(p),
        if (r != null) ..._found(r, p),
        ..._criteria(r, p),
        if (r != null) ...[const SizedBox(height: Space.m), Text(r.note, style: TextStyle(color: p.muted))],
      ]),
    );
  }

  void _dataset(bool demo) {
    setState(() => _demo = demo);
    _top();
    _run();
  }

  Widget _failure(Palette p) => Padding(
        padding: const EdgeInsets.only(bottom: Space.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(liveRegion: true, child: Text(_error!.message, key: const Key('ideas-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
          const SizedBox(height: Space.s),
          if (_error!.code == 'city_needed')
            PrimaryAction(label: 'Indiquer ma ville', icon: Icons.location_city_rounded, onPressed: () async {
              await context.push('/onboarding');
              if (mounted) _run();
            })
          else
            OutlinedButton.icon(onPressed: _run, icon: const Icon(Icons.refresh_rounded), label: const Text('Réessayer')),
        ]),
      );

  List<Widget> _found(IdeasResult r, Palette p) {
    final t = Theme.of(context).textTheme;
    final onMap = r.ideas.where((i) => i.lat != null && i.lon != null).toList();
    return [
      Semantics(
        liveRegion: true, header: true,
        child: Text(r.ideas.isEmpty ? 'Aucune sortie ne passe tous vos filtres' : '${plural(r.ideas.length, 'idée')} à ${r.city}', key: const Key('ideas-count'), style: t.titleLarge),
      ),
      if (r.untilTitle != null) Text('Avant « ${r.untilTitle} », à ${clock(r.untilAt!)}.', style: TextStyle(color: p.muted)),
      const SizedBox(height: Space.s),
      if (r.ideas.length > 1) ...[
        SegmentChoice<_View>(options: const [(_View.cards, 'Une par une'), (_View.compare, 'Comparer')], selected: _view, onChanged: (v) => setState(() => _view = v)),
        const SizedBox(height: Space.m),
      ],
      if (_view == _View.compare) IdeasComparison(r.ideas) else for (final i in r.ideas) Padding(padding: const EdgeInsets.only(bottom: Space.m), child: _IdeaCard(i, onCosts: () => _costs(i), onMore: () => _more(i))),
      if (r.ideas.isEmpty) ..._blocked(r, p),
      if (onMap.isNotEmpty) ...[
        OutlinedButton.icon(
          key: const Key('ideas-map'),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _IdeasMap(onMap))),
          icon: const Icon(Icons.map_rounded), label: const Text('Voir sur la carte'),
        ),
        const SizedBox(height: Space.s),
      ],
      if (r.excluded.isNotEmpty)
        MoreContent(always: true, about: plural(r.excluded.length, 'sortie écartée', 'sorties écartées'), children: [
          for (final x in r.excluded)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(x.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                for (final why in x.reasons) Text(why, style: TextStyle(color: p.muted)),
              ])),
            ),
        ]),
    ];
  }

  /// Aucun résultat : chaque filtre dit ce qu'il écarte ; la personne choisit celui à assouplir.
  List<Widget> _blocked(IdeasResult r, Palette p) => [
        if (r.blockers.isEmpty) ...[
          Text(r.demo ? 'Aucun exemple pour ce moment.' : 'Aucun lieu ni événement connu d’UNLIMITED à ${r.city} pour ce moment.'),
          const SizedBox(height: Space.s),
        ] else
          Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Text('Voici ce qui bloque. Rien n’est changé sans vous.', style: TextStyle(color: p.muted))),
        for (final b in r.blockers)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: GlassCard(
              key: Key('blocker-${b.filter}'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(b.label, style: Theme.of(context).textTheme.titleMedium),
                  Text('${plural(b.count, 'sortie écartée', 'sorties écartées')}${b.aloneCount == 0 && b.relax != null ? '. Un autre filtre bloque aussi : ce changement seul ne suffira pas' : ''}.'),
                  if (b.fixedText != null) Text(b.fixedText!, style: TextStyle(color: p.muted)),
                ])),
                if (b.relax != null) ...[
                  const SizedBox(height: Space.s),
                  FilledButton.tonal(key: Key('relax-${b.filter}'), onPressed: _busy ? null : () {
                    _top();
                    _choose(b.relax!);
                  }, child: Text(b.relaxLabel!, textAlign: TextAlign.center)),
                ],
              ]),
            ),
          ),
        if (!_demo && r.demoAvailable) TextButton.icon(key: const Key('ideas-demo'), onPressed: () => _dataset(true), icon: const Icon(Icons.science_rounded), label: const Text('Voir des exemples fictifs')),
        const SizedBox(height: Space.s),
      ];

  // ── Critères de cette recherche ──
  List<Widget> _criteria(IdeasResult? r, Palette p) {
    final depart = _choices['departAt'] as String?;
    final back = _choices.containsKey('returnBy') ? _choices['returnBy'] as String? : r?.returnBy;
    final budget = r?.budgetCents, trip = r?.maxTripMinutes;
    Widget row(String key, IconData icon, String label, String value, Future<void> Function() onTap) => ListRow(
          key: Key('criteria-$key'),
          onTap: _busy ? null : onTap,
          child: Row(children: [
            Icon(icon, color: p.primary),
            const SizedBox(width: Space.m),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: TextStyle(color: p.muted)), Text(value, style: const TextStyle(fontWeight: FontWeight.w700))])),
            Icon(Icons.edit_rounded, size: 20, color: p.muted),
          ]),
        );
    return [
      const SectionHeader('Pour cette recherche'),
      GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_window == 'now') row('depart', Icons.logout_rounded, 'Je peux partir', depart == null ? 'Dès maintenant' : 'À ${clockText(depart)}', () => _time('departAt', 'Je peux partir', 'Dès maintenant')),
          row('stop', Icons.directions_bus_rounded, 'Arrêt de départ', _stopName ?? r?.departStop ?? 'Aucun arrêt choisi', () async {
            final s = await pickStop(context, ref);
            if (s == null || !mounted) return;
            _stopName = s.name;
            _choose({'departStopId': s.id});
          }),
          row('return', Icons.home_rounded, 'Être chez moi avant', back == null ? 'Pas d’heure limite' : clockText(back), () => _time('returnBy', 'Être chez moi avant', 'Pas d’heure limite')),
          row('budget', Icons.payments_rounded, 'Budget et trajet acceptés', [budget == null ? 'Pas de plafond' : euros(budget), trip == null ? 'toute durée' : '$trip min au plus'].join(', '), () async {
            _choices = {..._choices}..remove('budgetCents')..remove('maxTripMinutes');
            await context.push('/ideas/settings');
            if (mounted) _run();
          }),
        ]),
      ),
      SwitchListTile(
        key: const Key('ideas-companion'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Avec un·e accompagnant·e'),
        subtitle: const Text('Son prix compte, et vos aides déclarées sont regardées. Personne n’est prévenu.'),
        value: _choices['withCompanion'] as bool? ?? r?.withCompanion ?? false,
        onChanged: _busy ? null : (v) => _choose({'withCompanion': v}),
      ),
      ListRow(
        onTap: () async {
          await context.push('/ideas/dismissed');
          if (mounted) _run();
        },
        child: Row(children: [Icon(Icons.block_rounded, color: p.primary), const SizedBox(width: Space.m), const Expanded(child: Text('Mes idées écartées')), const Icon(Icons.chevron_right_rounded)]),
      ),
      if (_choices.isNotEmpty) TextButton.icon(key: const Key('ideas-reset'), onPressed: _busy ? null : () {
        _choices = {};
        _stopName = null;
        _top();
        _run();
      }, icon: const Icon(Icons.undo_rounded), label: const Text('Revenir à mes réglages')),
    ];
  }

  Future<void> _time(String key, String label, String none) async {
    final v = _choices[key] as String?;
    final c = await showActionSheet<String>(context, title: label, actions: [
      (Icons.schedule_rounded, 'Choisir une heure', null, 'pick'),
      (Icons.block_rounded, none, null, 'none'),
    ]);
    if (!mounted || c == null) return;
    if (c == 'none') return _choose({key: null});
    final now = TimeOfDay.now();
    final at = v?.split(':').map(int.parse).toList();
    final t = await showTimePicker(context: context, initialTime: at == null ? now : TimeOfDay(hour: at[0], minute: at[1]), helpText: label);
    if (t != null) _choose({key: '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}'});
  }
}

String _day(Idea i) {
  final d = i.startsAt;
  final n = DateTime.now();
  final today = d.year == n.year && d.month == n.month && d.day == n.day;
  return '${today ? 'Aujourd’hui' : toBeginningOfSentenceCase(DateFormat('EEEE d MMMM', 'fr_FR').format(d))} à ${clock(d)}';
}

String _leave(Idea i) => i.leaveHome != null ? 'Partir de chez vous à ${clock(i.leaveHome!)}' : i.leaveStop != null ? 'Départ de l’arrêt à ${clock(i.leaveStop!)}' : 'Heure de départ inconnue';
String _back(Idea i) => i.home != null ? 'Chez vous à ${clock(i.home!)}' : i.backAtStop != null ? 'De retour à l’arrêt à ${clock(i.backAtStop!)}' : 'Heure de retour inconnue';

class _IdeaCard extends StatelessWidget {
  final Idea i;
  final VoidCallback onCosts, onMore;
  const _IdeaCard(this.i, {required this.onCosts, required this.onMore});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final (color, icon, label) = i.ok ? (p.verified, Icons.check_circle_rounded, 'Faisable') : (p.declared, Icons.pending_rounded, 'À vérifier');
    Widget line(IconData icon, String text, {Color? color}) => Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, size: 20, color: color ?? p.primary), const SizedBox(width: Space.s), Expanded(child: Text(text))]),
        );
    return GlassCard(
      key: Key('idea-${i.key}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        MergeSemantics(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(icon, color: color, size: 20), const SizedBox(width: Space.xs), Expanded(child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w700)))]),
            Semantics(header: true, child: Text(i.title, style: t.titleMedium)),
            if (i.venue != i.title) Text(i.venue, style: TextStyle(color: p.muted)),
            if (i.isDemo) const DemoBadge(),
            if (i.dismissed) Text('Vous l’aviez écartée.', style: TextStyle(color: p.muted)),
            line(Icons.event_rounded, _day(i)),
            line(Icons.logout_rounded, '${_leave(i)}${i.tripMinutes == null ? '' : ', ${minutesText(i.tripMinutes!)} de trajet'}'),
            line(Icons.home_rounded, _back(i)),
            line(Icons.payments_rounded, i.budget.text, color: i.budget.state == 'incomplete' ? p.declared : null),
            for (final r in i.reasons.where((r) => r != i.returnText)) line(Icons.thumb_up_alt_rounded, r),
          ]),
        ),
        if (i.toCheck.isNotEmpty) ...[
          const SizedBox(height: Space.s),
          Text('À vérifier', style: TextStyle(color: p.declared, fontWeight: FontWeight.w700)),
          for (final c in i.toCheck.where((c) => c != i.budget.text)) Padding(padding: const EdgeInsets.only(top: 2), child: Text(c)),
        ],
        if (i.budget.state == 'incomplete') Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: onCosts, icon: const Icon(Icons.edit_rounded), label: Text('Compléter les prix', semanticsLabel: 'Compléter les prix : ${i.title}'))),
        const SizedBox(height: Space.s),
        FilledButton.icon(
          onPressed: () => context.push(i.checkRoute),
          icon: const Icon(Icons.fact_check_rounded),
          label: Text('Vérifier l’aller et le retour', semanticsLabel: 'Vérifier l’aller et le retour : ${i.title}'),
        ),
        TextButton.icon(key: Key('more-${i.key}'), onPressed: onMore, icon: const Icon(Icons.more_horiz_rounded), label: Text('Prix, favori, écarter', semanticsLabel: 'Prix, favori, écarter : ${i.title}')),
      ]),
    );
  }
}

/// Comparaison en liste, critère par critère : lisible au lecteur d'écran et à 200 %, sans tableau à faire défiler.
class IdeasComparison extends StatelessWidget {
  final List<Idea> ideas;
  const IdeasComparison(this.ideas, {super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rows = <(String, String Function(Idea))>[
      ('Quand', _day),
      ('Départ', _leave),
      ('Retour', _back),
      ('Trajet aller', (i) => i.tripMinutes == null ? 'Durée inconnue' : minutesText(i.tripMinutes!)),
      ('Prix', (i) => i.budget.text),
      ('Ouverture', (i) => i.openingText),
      ('Reste à vérifier', (i) => i.toCheck.isEmpty ? 'Rien de signalé' : plural(i.toCheck.length, 'point')),
    ];
    return Column(key: const Key('comparison'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (label, value) in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: GlassCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text(label, style: Theme.of(context).textTheme.titleMedium)),
              for (final i in ideas)
                Padding(
                  padding: const EdgeInsets.only(top: Space.s),
                  child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(i.title, style: TextStyle(color: p.muted)), Text(value(i), style: const TextStyle(fontWeight: FontWeight.w600))])),
                ),
            ]),
          ),
        ),
    ]);
  }
}

/// Carte facultative : la liste dit déjà tout.
class _IdeasMap extends StatelessWidget {
  final List<Idea> ideas;
  const _IdeasMap(this.ideas);
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const BarTitle('Idées sur la carte')),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: ExploreMap(
              places: [for (final i in ideas) PlaceSummary.fromJson({'id': i.key, 'name': i.title, 'category': 'OTHER', 'address': i.venue, 'city': i.city, 'latitude': i.lat, 'longitude': i.lon, 'isDemo': i.isDemo, 'accessLevel': i.accessLevel})],
              onSelect: (s) => context.push(ideas.firstWhere((i) => i.key == s.id).checkRoute),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.35),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(Space.m), children: [
              for (final i in ideas) ListRow(onTap: () => context.push(i.checkRoute), child: Row(children: [Expanded(child: Text('${i.title}, ${_day(i)}')), const Icon(Icons.chevron_right_rounded)])),
            ]),
          ),
        ]),
      );
}
