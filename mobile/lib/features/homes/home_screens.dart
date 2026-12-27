import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/homes.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../core/api/trips.dart' show dayKey, dayTitle;
import '../../core/offline/private_files.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../equipment/equipment_screens.dart' show leaveTo;
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../rooms/lodging_screens.dart' show roomLook;
import '../say/reach_screen.dart' show shareTextProvider;
import 'home_photos.dart';
import 'home_sheets.dart';
import 'home_store.dart';

/// Icône, couleur et phrase d'un verdict : jamais la couleur seule.
(IconData, Color, String) homeLook(String verdict, Palette p) => switch (verdict) {
      'blocked' => (Icons.block_rounded, p.danger, 'Un indispensable manque'),
      'to_check' => (Icons.help_rounded, p.declared, 'À vérifier'),
      _ => (Icons.check_circle_rounded, p.verified, 'Vos indispensables sont respectés'),
    };

/// Icône, couleur et mot d'une ligne. Les mêmes que pour une chambre, plus ce que seule l'annonce dit.
(IconData, Color, String) rowLook(String state, Palette p) => switch (state) {
      'ad' => (Icons.campaign_rounded, p.declared, 'À vérifier'),
      'none' => (Icons.remove_rounded, p.muted, 'Sans objet'),
      _ => roomLook(state, p),
    };

Widget lookLine((IconData, Color, String) look, String text, {String? why}) => Builder(
      builder: (context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(look.$1, size: 20, color: look.$2),
        const SizedBox(width: Space.s),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, style: TextStyle(color: look.$2, fontWeight: FontWeight.w700)),
            if (why != null) Text(why, style: TextStyle(color: context.palette.muted)),
          ]),
        ),
      ]),
    );

/// Raisons d'une exclusion. Les travaux envisagés sont cités, sans jamais lever le point.
List<Widget> reasonLines(BuildContext context, List<HomeReason> blocked) => [
      for (final r in blocked)
        Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r.label} : ${r.why}', style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600)),
            if (r.works.isNotEmpty) Text('Travaux envisagés : ${r.works.join(', ')}. Le point reste bloquant tant qu’ils ne sont pas faits.'),
          ]),
        ),
    ];

/// Carnet privé : les logements envisagés, du plus compatible au moins compatible.
class HomesScreen extends ConsumerWidget {
  const HomesScreen({super.key});

  Future<void> _filter(BuildContext context, WidgetRef ref, int? now) async {
    final v = await showAppSheet<(int?,)>(context, title: 'Montant mensuel maximal', form: true, builder: (_) => AmountSheet(cents: now));
    if (v != null) ref.read(homeFilterProvider.notifier).set(v.$1);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette, max = ref.watch(homeFilterProvider);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes logements')),
      bottomNavigationBar: BottomActionBar(children: [PrimaryAction(key: const Key('home-new'), label: 'Ajouter un logement', icon: Icons.add_rounded, onPressed: () => context.push('/homes/new'))]),
      body: AsyncView<HomeList>(
        value: ref.watch(homesProvider),
        onRetry: () => ref.invalidate(homesProvider),
        builder: (l) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          Text('Un carnet privé pour comparer. Rien n’est envoyé au bailleur.', style: TextStyle(color: p.muted)),
          if (l.savedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: Text('Sans réseau : copie du ${_savedText(l.savedAt!)}.${max == null ? '' : ' Le filtre n’est pas appliqué.'}', key: const Key('homes-saved'), style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          const SizedBox(height: Space.s),
          GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
            child: Column(children: [
              AnswerRow(key: const Key('home-criteria'), icon: Icons.checklist_rounded, label: 'Mes critères', value: criteriaText(l.search), onTap: () => context.push('/homes/search')),
              const Divider(height: 1),
              AnswerRow(key: const Key('home-filter'), icon: Icons.filter_alt_rounded, label: 'Filtrer par montant mensuel', value: max == null ? 'Tous les montants' : 'Jusqu’à ${eurosText(max)}', onTap: () => _filter(context, ref, max)),
            ]),
          ),
          if (max != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(liveRegion: true, child: Text(l.savedAt != null ? 'Tous vos logements sont affichés.' : l.hidden == 0 ? 'Aucun logement masqué.' : '${plural(l.hidden, 'logement masqué', 'logements masqués')} : au-dessus de ${eurosText(max)} par mois.')),
                TextButton(key: const Key('home-filter-off'), onPressed: () => ref.read(homeFilterProvider.notifier).set(null), child: const Text('Tout afficher')),
              ]),
            ),
          const SizedBox(height: Space.m),
          if (l.items.isEmpty && l.hidden == 0) const EmptyState(icon: Icons.home_work_rounded, title: 'Aucun logement pour l’instant', body: 'Collez une annonce ou notez l’essentiel. L’app compare ensuite chaque logement à vos indispensables.'),
          for (final h in l.items) _HomeCard(h),
        ]),
      ),
    );
  }
}

String _savedText(DateTime d) => '${dayTitle(dayKey(d))} à ${d.hour} h ${'${d.minute}'.padLeft(2, '0')}';

String criteriaText(HomeSearch s) {
  final must = s.criteria.where((c) => c.level == 'must').length + s.destinations.where((d) => d.must).length + (s.budgetMust ? 1 : 0);
  return must == 0 ? 'Aucun indispensable choisi' : plural(must, 'indispensable');
}

class _HomeCard extends ConsumerWidget {
  final HomeBrief h;
  const _HomeCard(this.h);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette, look = homeLook(h.verdict, p), visit = ref.watch(visitStateProvider(h.id)).value;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        key: Key('home-${h.id}'),
        onTap: () => context.push('/homes/${h.id}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(h.name, style: Theme.of(context).textTheme.titleMedium),
          if (h.status != 'open') Text(h.status == 'taken' ? 'Déjà loué' : 'Mis de côté', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text([h.monthlyText, ?h.floorText, ?h.area].join(', ')),
          if (h.priceUnknown) Text('Montant incomplet : gardé dans la liste, à demander.', style: TextStyle(color: p.declared)),
          const SizedBox(height: Space.xs),
          lookLine(look, look.$3),
          ...reasonLines(context, h.blocked),
          if (h.toCheck.isNotEmpty) Text('À vérifier : ${h.toCheck.join(', ')}.'),
          if (h.less.isNotEmpty) Text('Moins bien : ${h.less.join(', ')}.', style: TextStyle(color: p.muted)),
          Text(visit == null ? (h.visited == null ? 'Pas encore visité' : 'Visité le ${h.visited}') : visit ? 'Visite à enregistrer' : 'Visite commencée', style: TextStyle(color: p.muted)),
        ]),
      ),
    );
  }
}

/// Un logement : prix, disponibilité, trajets, accès au bâtiment, pièces, travaux, questions.
class HomeDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const HomeDetailScreen({super.key, required this.id});
  @override
  ConsumerState<HomeDetailScreen> createState() => _HomeDetailScreenState();
}

class _HomeDetailScreenState extends ConsumerState<HomeDetailScreen> {
  final _message = TextEditingController();
  String? _filled;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _do(Home h, Json change, [String? done]) async {
    final e = await saveHome(ref, context, h, change);
    if (!mounted) return;
    e == null ? (done == null ? null : showDone(context, done)) : showMessage(context, e);
  }

  Future<void> _more(Home h) async {
    final c = await showActionSheet<String>(context, title: h.name, actions: [
      (Icons.edit_rounded, 'Corriger prix, étage et date', null, 'edit'),
      if (h.status != 'taken') (Icons.lock_rounded, 'Noter comme déjà loué', null, 'taken'),
      if (h.status == 'open') (Icons.archive_rounded, 'Mettre de côté', 'La fiche reste, en bas de la liste', 'dropped'),
      if (h.status != 'open') (Icons.unarchive_rounded, 'Remettre dans la recherche', null, 'open'),
      (Icons.delete_rounded, 'Supprimer', 'La fiche, les notes et les photos', 'delete'),
    ]);
    if (c == null || !mounted) return;
    if (c == 'edit') {
      context.push('/homes/${h.id}/edit');
    } else if (c != 'delete') {
      await _do(h, {'op': 'status', 'status': c}, 'Fiche mise à jour');
    } else if (await confirmAction(context, title: 'Supprimer ce logement ?', body: 'La fiche, vos notes et les photos gardées sur ce téléphone seront effacées.', action: 'Supprimer') && mounted) {
      try {
        await ref.read(repositoryProvider).deleteHome(h.id);
        await forgetHome(ref.read(privateFilesProvider), h.id);
        if (!mounted) return;
        ref.invalidate(homesProvider);
        showDone(context, 'Logement supprimé');
        leaveTo(context, '/homes');
      } catch (e) {
        if (mounted) showMessage(context, ApiException.from(e).message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(listingProvider(widget.id)), h = v.value, visit = ref.watch(visitStateProvider(widget.id)).value;
    return Scaffold(
      appBar: AppBar(title: BarTitle(h?.name ?? 'Logement'), actions: [
        if (h != null) IconButton(key: const Key('home-more'), tooltip: 'Options du logement', icon: const Icon(Icons.more_vert_rounded), onPressed: () => _more(h)),
      ]),
      bottomNavigationBar: h == null
          ? null
          : BottomActionBar(children: [
              PrimaryAction(key: const Key('home-visit'), label: visit == null ? 'Commencer une visite' : visit ? 'Enregistrer la visite' : 'Reprendre la visite', icon: Icons.directions_walk_rounded, onPressed: () => context.push('/homes/${h.id}/visit')),
            ]),
      body: AsyncView<Home>(value: v, onRetry: () => ref.invalidate(listingProvider(widget.id)), builder: _body),
    );
  }

  Widget _body(Home h) {
    final p = context.palette, look = homeLook(h.verdict, p);
    if (_filled != h.message) {
      // Le texte suit les points restants, sans effacer une version que la personne a retouchée.
      final untouched = _message.text == (_filled ?? '');
      _filled = h.message;
      if (untouched) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _message.text = h.message ?? '';
        });
      }
    }
    final rows = h.rows.where((r) => r.level != 'ignored').toList(), ignored = h.rows.where((r) => r.level == 'ignored').toList();
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      if (h.savedAt != null) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Text('Sans réseau : copie du ${_savedText(h.savedAt!)}. Vous pouvez visiter, tout sera gardé sur ce téléphone.', style: const TextStyle(fontWeight: FontWeight.w600))),
      GlassCard(
        key: const Key('home-verdict'),
        tint: h.verdict == 'blocked' ? p.danger.withValues(alpha: 0.10) : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          lookLine(look, look.$3),
          ...reasonLines(context, h.blocked),
          if (h.toCheck.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('À vérifier : ${h.toCheck.join(', ')}.')),
          if (h.less.isNotEmpty) Text('Moins bien : ${h.less.join(', ')}.', style: TextStyle(color: p.muted)),
        ]),
      ),
      const SectionHeader('Prix et disponibilité'),
      GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: AnswerRow(
          key: const Key('home-info'), icon: Icons.euro_rounded, label: [h.availableText, ?h.floorText, ?h.area, if (h.depositText != null) 'dépôt de garantie ${h.depositText}'].join(', '), value: h.monthlyText,
          onTap: () => context.push('/homes/${h.id}/edit'),
        ),
      ),
      const SectionHeader('Trajets'),
      if (h.travels.isEmpty)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Ajoutez vos destinations dans vos critères : travail, proches, activités.'),
          TextButton(onPressed: () => context.push('/homes/search'), child: const Text('Choisir mes destinations')),
        ])
      else
        _card([for (final t in h.travels) _travel(h, t)]),
      const SectionHeader('Accès au bâtiment'),
      _card([for (final r in rows.where((r) => r.group == 'building')) _row(h, r)]),
      const SectionHeader('Dans le logement'),
      _card([for (final r in rows.where((r) => r.group == 'home')) _row(h, r)]),
      if (ignored.isNotEmpty) MoreContent(always: true, about: plural(ignored.length, 'critère ignoré', 'critères ignorés'), children: [_card([for (final r in ignored) _row(h, r)])]),
      const SectionHeader('Travaux envisagés'),
      if (h.works.isEmpty) const Text('Notez une rampe, une barre d’appui ou une porte à élargir. Un point bloquant le reste tant que les travaux ne sont pas faits.'),
      if (h.works.isNotEmpty) ...[
        _card([
          for (final w in h.works)
            AnswerRow(
              key: Key('work-${w.id}'), icon: Icons.construction_rounded, value: w.label,
              label: [w.costText ?? 'Prix inconnu', if (w.about != null) 'pour : ${w.about}', w.ask ? 'question au bailleur' : 'non demandé au bailleur'].join(', '),
              onTap: () => _work(h, w),
            ),
        ]),
        Text('Total : ${h.worksText}.', style: TextStyle(color: p.muted)),
      ],
      OutlinedButton.icon(key: const Key('work-add'), onPressed: () => _work(h, null), icon: const Icon(Icons.add_rounded), label: const Text('Ajouter des travaux')),
      const SectionHeader('Notes et photos privées'),
      _card([AnswerRow(key: const Key('home-notes'), icon: Icons.sticky_note_2_rounded, label: 'Mes notes', value: h.notes ?? 'Aucune note', onTap: () => _notes(h))]),
      const SizedBox(height: Space.s),
      HomePhotos(home: h),
      if (h.ad != null) MoreContent(always: true, about: 'l’annonce collée', children: [SelectableText(h.ad!)]),
      SectionHeader('Questions au bailleur (${h.questions})'),
      if (h.message == null)
        const Text('Plus rien à demander sur vos critères.')
      else ...[
        TextField(key: const Key('home-message'), controller: _message, minLines: 4, maxLines: null, decoration: const InputDecoration(labelText: 'Texte à relire', helperText: 'Il ne contient ni vos notes, ni vos repères, ni votre budget. L’app ne l’envoie pas.', helperMaxLines: 8)),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(
          key: const Key('home-share'),
          onPressed: () async {
            try {
              await ref.read(shareTextProvider)(_message.text);
            } catch (_) {
              if (mounted) showMessage(context, 'Le partage n’a pas pu s’ouvrir. Copiez le texte.');
            }
          },
          icon: const Icon(Icons.share_rounded), label: const Text('Partager ces questions'),
        ),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(
          key: const Key('home-copy'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: _message.text));
            if (mounted) showMessage(context, 'Texte copié. Rien n’a été envoyé.');
          },
          icon: const Icon(Icons.copy_rounded), label: const Text('Copier le texte'),
        ),
      ],
      const SizedBox(height: Space.m),
      Text(h.note, style: TextStyle(color: p.muted)),
    ]);
  }

  Widget _card(List<Widget> rows) => GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (n, r) in rows.indexed) ...[if (n > 0) const Divider(height: 1), r]]),
      );

  Widget _row(Home h, HomeRow r) {
    final p = context.palette, look = rowLook(r.state, p);
    return ListRow(
      key: Key('row-${r.key}'),
      onTap: () => showAppSheet<void>(context, title: r.label, form: true, builder: (_) => HomeRowSheet(homeId: h.id, rowKey: r.key)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.label, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (r.level == 'must' || r.wantText != null) Text([if (r.level == 'must') 'Indispensable', if (r.wantText != null) r.wantText!.toLowerCase()].join(', '), style: TextStyle(color: p.muted)),
            lookLine(look, r.state == 'unknown' || r.state == 'none' ? look.$3 : '${r.text}. ${look.$3}', why: r.why),
            if (r.remark != null) Text('Votre note : ${r.remark}'),
          ]),
        ),
        Icon(Icons.edit_rounded, size: 20, color: p.muted),
      ]),
    );
  }

  Widget _travel(Home h, HomeTravel t) => ListRow(
        key: Key('travel-${t.id}'),
        onTap: () => showAppSheet<void>(context, title: 'Trajet : ${t.label}', form: true, builder: (_) => TravelSheet(home: h, travel: t)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.label, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (t.must) Text('Indispensable', style: TextStyle(color: context.palette.muted)),
              lookLine(rowLook(t.state, context.palette), t.text, why: t.why ?? t.how),
            ]),
          ),
          Icon(Icons.edit_rounded, size: 20, color: context.palette.muted),
        ]),
      );

  Future<void> _work(Home h, HomeWork? w) => showAppSheet<void>(context, title: w == null ? 'Travaux envisagés' : 'Modifier ces travaux', form: true, builder: (_) => WorkSheet(home: h, work: w));
  Future<void> _notes(Home h) => showAppSheet<void>(context, title: 'Mes notes', form: true, builder: (_) => NotesSheet(home: h));
}
