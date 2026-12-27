import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/homes.dart';
import '../../core/api/repository.dart';
import '../../core/api/trips.dart' show dayKey;
import '../../core/offline/private_files.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../equipment/equipment_screens.dart' show leaveTo;
import '../life/life_providers.dart' show isOfflineError;
import '../profile/needs_consent.dart';
import 'home_photos.dart';
import 'home_store.dart';

/// Visite : une question à la fois, sans réseau. Tout est gardé à chaque changement ;
/// l'app fermée au milieu d'un nombre rouvre la même question, avec ce nombre.
class HomeVisitScreen extends ConsumerWidget {
  final String id;
  const HomeVisitScreen({super.key, required this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(listingProvider(id));
    if (v.value case final h?) return _Visit(key: ValueKey(h.id), home: h);
    return Scaffold(appBar: AppBar(title: const BarTitle('Visite')), body: AsyncView<Home>(value: v, onRetry: () => ref.invalidate(listingProvider(id)), builder: (_) => const SizedBox.shrink()));
  }
}

class _Visit extends ConsumerStatefulWidget {
  final Home home;
  const _Visit({super.key, required this.home});
  @override
  ConsumerState<_Visit> createState() => _VisitState();
}

class _VisitState extends ConsumerState<_Visit> with WidgetsBindingObserver {
  late final PrivateFiles _files = ref.read(privateFilesProvider);
  /// Session du début : après une déconnexion, plus rien n'est écrit.
  late final int _session = _files.session;
  final _typed = TextEditingController(), _note = TextEditingController();
  final _scroll = ScrollController();
  VisitDraft? _d;
  bool _ready = false, _all = false, _busy = false;
  String? _error;
  Timer? _later;
  Future<void> _writing = Future.value();

  Home get _h => widget.home;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    final d = await readVisit(_files, _h.id);
    if (!mounted) return;
    setState(() {
      _d = d;
      _ready = true;
      _fill();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _keep();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_later?.isActive ?? false) _keep();
    _later?.cancel();
    _typed.dispose();
    _note.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Écrit tout de suite. L'une après l'autre : une ancienne version ne passe pas devant la plus récente.
  Future<void> _keep() {
    _later?.cancel();
    final d = _d;
    if (d == null) return _writing;
    final now = VisitDraft.fromJson(d.toJson());
    return _writing = _writing.then((_) => keepVisit(_files, _h.id, now, session: _session)).catchError((Object _) {
      if (mounted) setState(() => _error = 'Cette réponse n’a pas pu être gardée sur le téléphone : il manque peut-être de la place.');
    });
  }

  /// Chiffrer à chaque lettre ralentirait la saisie : une demi-seconde après la dernière.
  void _changed() {
    _later?.cancel();
    _later = Timer(const Duration(milliseconds: 400), _keep);
  }

  HomeRow? get _row => _d == null || _d!.index >= _d!.keys.length ? null : _h.row(_d!.keys[_d!.index]);
  void _fill() {
    final d = _d;
    if (d == null || d.index >= d.keys.length) return;
    final a = d.of(d.keys[d.index]);
    _typed.text = a.typed;
    _note.text = a.note;
  }

  List<String> _keys(bool all) {
    final seen = {for (final f in _h.facts) if (!f.aside && !f.old && (f.source == 'measured' || f.source == 'seen')) f.key};
    return [for (final r in _h.rows) if (r.level != 'ignored' && r.state != 'none' && (all || !seen.contains(r.key))) r.key];
  }

  void _start(List<String> keys) {
    setState(() {
      _d = VisitDraft(on: dayKey(DateTime.now()), keys: keys);
      _fill();
    });
    _keep().then((_) {
      if (mounted) ref.invalidate(visitStateProvider(_h.id));
    });
  }

  void _go(int index) {
    final wrong = _impossible();
    if (wrong != null && index > _d!.index) return setState(() => _error = wrong);
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _d!.index = index;
      // Rouverte pour une correction : elle ne part plus toute seule.
      _d!.finished = false;
      _fill();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _keep();
  }

  /// Une unité oubliée se voit sur place, pas une fois rentré·e.
  String? _impossible() {
    final r = _row;
    if (r == null || !r.measure) return null;
    final a = _d!.of(r.key);
    if (a.typed.trim().isEmpty) return null;
    final n = a.measure;
    if (n == null) return 'Écrivez un nombre, ou laissez vide.';
    final mm = a.unit == 'cm' ? n * 10 : n, range = r.range;
    return range != null && (mm < range.$1 || mm > range.$2) ? '${a.typed} ${a.unit} : cette mesure semble impossible. Vérifiez le nombre et l’unité.' : null;
  }

  Future<void> _finish() async {
    final d = _d!;
    setState(() {
      _busy = true;
      _error = null;
    });
    d.finished = true;
    await _keep();
    try {
      if (!mounted) return;
      if (!await ensureNeedsConsent(context, ref)) {
        if (mounted) setState(() => _error = 'Rien n’est enregistré sans votre accord. Votre visite reste sur ce téléphone.');
        return;
      }
      await sendVisit(ref.read(repositoryProvider), _files, _h, d);
      if (!mounted) return;
      refreshHomes(ref, _h.id);
      ref.invalidate(visitStateProvider(_h.id));
      showDone(context, d.done == 0 ? 'Visite terminée sans réponse' : 'Visite enregistrée');
      leaveTo(context, '/homes/${_h.id}');
    } catch (e) {
      final err = ApiException.from(e);
      if (!mounted) return;
      ref.invalidate(visitStateProvider(_h.id));
      // Mesure refusée : revenir à la question concernée.
      final at = d.keys.indexOf('${err.details['key']}');
      setState(() {
        _error = isOfflineError(err) ? 'Pas de réseau. Votre visite est gardée sur ce téléphone et partira quand vous rouvrirez ce logement.' : err.message;
        if (at >= 0) {
          d.index = at;
          d.finished = false;
          _fill();
        }
      });
      if (at >= 0) unawaited(_keep());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _drop() async {
    if (!await confirmAction(context, title: 'Abandonner cette visite ?', body: 'Les réponses de cette visite seront effacées. Les photos restent.', action: 'Abandonner', cancel: 'Continuer') || !mounted) return;
    _later?.cancel();
    await _writing;
    await dropVisit(_files, _h.id);
    if (!mounted) return;
    setState(() => _d = null);
    ref.invalidate(visitStateProvider(_h.id));
    leaveTo(context, '/homes/${_h.id}');
  }

  @override
  Widget build(BuildContext context) {
    final d = _d, p = context.palette;
    final error = _error == null ? null : Semantics(liveRegion: true, child: Text(_error!, key: const Key('visit-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w600)));
    final missing = _keys(false), all = _keys(true);
    return Scaffold(
      appBar: AppBar(title: BarTitle('Visite : ${_h.name}'), actions: [
        if (d != null) IconButton(key: const Key('visit-drop'), tooltip: 'Abandonner cette visite', onPressed: _busy ? null : _drop, icon: const Icon(Icons.delete_outline_rounded)),
      ]),
      bottomNavigationBar: !_ready
          ? null
          : d == null
              ? BottomActionBar(children: [PrimaryAction(key: const Key('visit-start'), label: 'Commencer', icon: Icons.directions_walk_rounded, onPressed: () => _start(_all || missing.isEmpty ? all : missing))])
              : d.index >= d.keys.length
                  ? BottomActionBar(children: [?error, PrimaryAction(key: const Key('visit-save'), label: 'Enregistrer la visite', icon: Icons.check_rounded, busy: _busy, onPressed: _finish)])
                  : BottomActionBar(children: [
                      ?error,
                      PrimaryAction(key: const Key('visit-next'), label: d.of(d.keys[d.index]).empty ? 'Passer' : 'Continuer', icon: Icons.arrow_forward_rounded, onPressed: () => _go(d.index + 1)),
                      if (d.index > 0) OutlinedButton(key: const Key('visit-back'), onPressed: () => _go(d.index - 1), child: const Text('Question précédente')),
                    ]),
      body: !_ready
          ? const SizedBox.shrink()
          : ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: d == null ? _intro(missing.length, all.length) : d.index >= d.keys.length ? _summary(d) : _question(d)),
    );
  }

  List<Widget> _intro(int missing, int all) => [
        const Text('Une question à la fois, dans l’ordre de la visite : la rue, l’entrée, l’ascenseur, puis le logement. Vous pouvez passer une question.'),
        const SizedBox(height: Space.s),
        const Text('Tout est gardé sur ce téléphone, même sans réseau. Fermez l’app quand vous voulez : vous reprendrez à la même question.'),
        const SizedBox(height: Space.m),
        if (missing == 0)
          Text('Vous avez déjà répondu à tout. Les ${plural(all, 'question')} seront reposées.')
        else if (missing < all)
          SegmentChoice<bool>(options: [(false, 'Ce qui manque ($missing)'), (true, 'Tout ($all)')], selected: _all, onChanged: (v) => setState(() => _all = v))
        else
          Text(plural(all, 'question'), style: const TextStyle(fontWeight: FontWeight.w700)),
      ];

  List<Widget> _question(VisitDraft d) {
    final p = context.palette, r = _row, key = d.keys[d.index], a = d.of(key);
    final photos = (ref.watch(homePhotosProvider(_h.id)).value ?? const []).where((x) => x.key == key).length;
    return [
      Text('Question ${d.index + 1} sur ${d.keys.length}', key: const Key('visit-step'), style: TextStyle(color: p.muted)),
      const SizedBox(height: Space.xs),
      if (r == null)
        const Text('Ce critère a été retiré depuis. Passez à la suite : ce que vous aviez noté reste dans vos notes.')
      else ...[
        Semantics(header: true, liveRegion: true, child: Text(r.label, style: Theme.of(context).textTheme.headlineSmall)),
        if (r.level == 'must') Text('Indispensable', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700)),
        if (r.wantText != null) Text('Votre repère : ${r.wantText!.toLowerCase()}'),
        for (final f in _h.facts.where((f) => f.key == key && !f.aside)) Text('Déjà noté : ${f.text} (${f.sourceText.toLowerCase()})', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.m),
        if (r.measure) ...[
          TextField(
            key: const Key('visit-measure'), controller: _typed, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: Theme.of(context).textTheme.headlineSmall,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')), LengthLimitingTextInputFormatter(7)],
            decoration: InputDecoration(labelText: 'Mesure, en ${a.unit}'),
            onChanged: (v) {
              setState(() => a.typed = v);
              _changed();
            },
          ),
          const SizedBox(height: Space.s),
          SegmentChoice<String>(options: const [('cm', 'Centimètres'), ('mm', 'Millimètres')], selected: a.unit, onChanged: (u) {
            setState(() => a.unit = u);
            _keep();
          }),
        ] else
          for (final (v, name) in const [('yes', 'Oui'), ('no', 'Non')])
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: _Choice(key: Key('visit-$v'), label: name, on: a.choice == v, onTap: () {
                setState(() => a.choice = a.choice == v ? null : v);
                _keep();
              }),
            ),
        const SizedBox(height: Space.m),
        TextField(
          key: const Key('visit-note'), controller: _note, maxLength: 600, minLines: 1, maxLines: 6,
          decoration: const InputDecoration(labelText: 'Note privée', helperText: 'Facultative. Elle ne part jamais avec les questions au bailleur.', helperMaxLines: 8),
          onChanged: (v) {
            setState(() => a.note = v);
            _changed();
          },
        ),
        OutlinedButton.icon(key: const Key('visit-photo'), onPressed: () async {
          await _keep();
          if (mounted) await pickHomePhoto(context, ref, _h.id, key: key);
        }, icon: const Icon(Icons.add_photo_alternate_rounded), label: Text(photos == 0 ? 'Ajouter une photo' : 'Ajouter une photo ($photos)')),
      ],
    ];
  }

  List<Widget> _summary(VisitDraft d) {
    final p = context.palette;
    return [
      Semantics(header: true, liveRegion: true, child: Text('${plural(d.done, 'réponse')} sur ${d.keys.length}', style: Theme.of(context).textTheme.headlineSmall)),
      const Text('Relisez, corrigez si besoin, puis enregistrez.'),
      const SizedBox(height: Space.s),
      for (final (i, k) in d.keys.indexed)
        ListRow(
          key: Key('sum-$k'),
          onTap: _busy ? null : () => _go(i),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_h.row(k)?.label ?? 'Point retiré', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(_said(d.of(k)), style: TextStyle(color: d.of(k).empty ? p.muted : null)),
              ]),
            ),
            Icon(Icons.edit_rounded, size: 20, color: p.muted),
          ]),
        ),
    ];
  }

  static String _said(VisitAnswer a) => a.empty
      ? 'Sans réponse'
      : [if (a.choice != null) a.choice == 'yes' ? 'Oui' : 'Non' else if (a.typed.trim().isNotEmpty) '${a.typed} ${a.unit}', if (a.note.trim().isNotEmpty) a.note.trim()].join('. ');
}

/// Réponse en grand : toute la largeur, un appui, un deuxième pour l'enlever.
class _Choice extends StatelessWidget {
  final String label;
  final bool on;
  final VoidCallback onTap;
  const _Choice({super.key, required this.label, required this.on, required this.onTap});
  @override
  Widget build(BuildContext context) => Semantics(
        selected: on,
        child: SizedBox(
          width: double.infinity,
          child: on
              ? FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64)), onPressed: onTap, icon: const Icon(Icons.check_circle_rounded), label: Text(label))
              : OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(64)), onPressed: onTap, child: Text(label)),
        ),
      );
}
