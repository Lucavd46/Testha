import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/field_reports.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../explore/report_screen.dart';
import '../profile/account_screens.dart' show showObstacleSheet;
import '../together/widgets.dart' show ActionTile;

final reviewContextProvider = FutureProvider.autoDispose.family<ReviewContext, String>((ref, id) => ref.watch(repositoryProvider).reviewContext(id));
final reviewsProvider = FutureProvider.autoDispose<List<OutingReview>>((ref) => ref.watch(repositoryProvider).outingReviews());
final reviewSettingsProvider = FutureProvider.autoDispose<ReviewSettings>((ref) => ref.watch(repositoryProvider).reviewSettings());

const workedLabels = {'place': 'Le lieu', 'access': 'L’accès', 'toilet': 'Les toilettes', 'transport': 'Le trajet', 'company': 'La compagnie', 'timing': 'Les horaires'};
const reviewObstacleLabels = {'none': 'Aucun', 'access': 'L’accès', 'toilet': 'Les toilettes', 'transport': 'Le trajet', 'crowd': 'La foule', 'fatigue': 'La fatigue', 'other': 'Autre chose'};
const _extra = [0, 5, 10, 15, 20, 30, 45, 60];
String extraLabel(int m) => m == 0 ? 'Comme prévu' : '$m min de plus';
String reviewDay(String day) => DateFormat('EEEE d MMMM', 'fr_FR').format(DateTime.parse(day));

/// Bilan facultatif : trois réponses, un appui chacune. Tout est privé.
class OutingReviewScreen extends ConsumerWidget {
  final String planId;
  const OutingReviewScreen({super.key, required this.planId});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const BarTitle('Bilan de sortie')),
        body: AsyncView<ReviewContext>(
          value: ref.watch(reviewContextProvider(planId)),
          onRetry: () => ref.invalidate(reviewContextProvider(planId)),
          loadingLabel: 'Chargement du bilan',
          builder: (c) => _Form(c),
        ),
      );
}

class _Form extends ConsumerStatefulWidget {
  final ReviewContext c;
  const _Form(this.c);
  @override
  ConsumerState<_Form> createState() => _FormState();
}

class _FormState extends ConsumerState<_Form> {
  late final Set<String> _worked = {...?widget.c.review?.worked};
  late String? _obstacle = widget.c.review?.obstacle;
  late int? _minutes = widget.c.review?.extraMinutes;
  late final _note = TextEditingController(text: widget.c.review?.note);
  bool _busy = false;
  String? _state;
  bool _failed = false;
  /// Une réponse touchée pendant l'envoi repart après : la dernière gagne toujours.
  bool _again = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) {
      _again = true;
      return;
    }
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      do {
        _again = false;
        await ref.read(repositoryProvider).saveOutingReview(widget.c.planId, {
          'worked': _worked.toList(), 'obstacle': _obstacle, 'extraMinutes': _minutes, 'note': _note.text.trim().isEmpty ? null : _note.text.trim(),
        });
      } while (_again && mounted);
      if (!mounted) return;
      ref.invalidate(homeProvider);
      ref.invalidate(reviewsProvider);
      ref.invalidate(reviewSettingsProvider);
      setState(() => _state = 'Gardé. Vous seul·e pouvez le lire.');
    } catch (e) {
      if (mounted) {
        setState(() {
          _failed = true;
          _state = 'Pas encore gardé. ${ApiException.from(e).message}';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _set(VoidCallback change) {
    setState(change);
    _save();
  }

  Future<void> _delete() async {
    if (!await confirmAction(context, title: 'Effacer ce bilan ?', body: 'Vos réponses disparaissent. La marge calculée n’en tient plus compte.', action: 'Effacer')) return;
    try {
      await ref.read(repositoryProvider).deleteOutingReview(widget.c.planId);
      if (!mounted) return;
      ref.invalidate(reviewsProvider);
      ref.invalidate(reviewSettingsProvider);
      showDone(context, 'Bilan effacé.');
      context.canPop() ? context.pop() : context.go('/home');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  Future<void> _report() async {
    final c = widget.c;
    // Un seul sujet possible : pas de question à choix unique.
    final where = c.stops.isEmpty ? 'place' : await showActionSheet<String>(context, title: 'Signaler à propos de quoi ?', actions: [
      if (c.placeId != null) (Icons.place_rounded, c.place, 'Entrée, ascenseur, toilettes, travaux', 'place'),
      for (final s in c.stops) (Icons.directions_bus_rounded, s.name, 'Arrêt de votre trajet', s.id),
    ]);
    if (where == null || !mounted) return;
    if (where == 'place') {
      await context.push(reportRoute(c.placeId!, c.place, day: c.day));
    } else {
      await showObstacleSheet(context, stop: c.stops.firstWhere((s) => s.id == where));
    }
  }

  Widget _question(String title, List<Widget> chips) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader(title),
        Wrap(spacing: Space.s, runSpacing: Space.s, children: chips),
      ]);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = widget.c;
    final measured = _minutes == null ? c.measuredMinutes : null;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
      Semantics(header: true, child: Text(c.place, style: Theme.of(context).textTheme.headlineSmall)),
      Text(reviewDay(c.day), style: TextStyle(color: p.muted)),
      const SizedBox(height: Space.s),
      const Text('Trois réponses au plus, toutes facultatives. Rien n’est publié ni montré à vos groupes.'),
      _question('Qu’est-ce qui a bien marché ?', [
        for (final e in workedLabels.entries)
          FilterChip(key: Key('worked-${e.key}'), label: Text(e.value, semanticsLabel: 'A bien marché : ${e.value}'), selected: _worked.contains(e.key), onSelected: (v) => _set(() => v ? _worked.add(e.key) : _worked.remove(e.key))),
      ]),
      _question('Un obstacle ?', [
        for (final e in reviewObstacleLabels.entries)
          ChoiceChip(key: Key('obstacle-${e.key}'), label: Text(e.value, semanticsLabel: 'Obstacle : ${e.value}'), selected: _obstacle == e.key, onSelected: (v) => _set(() => _obstacle = v ? e.key : null)),
      ]),
      _question('Le trajet a-t-il pris plus de temps ?', [
        if (measured != null && !_extra.contains(measured))
          ActionChip(key: const Key('extra-measured'), avatar: const Icon(Icons.timer_rounded), label: Text('Oui, $measured min'), onPressed: () => _set(() => _minutes = measured)),
        if (_minutes != null && !_extra.contains(_minutes)) ChoiceChip(label: Text(extraLabel(_minutes!)), selected: true, onSelected: (_) => _set(() => _minutes = null)),
        for (final m in _extra) ChoiceChip(key: Key('extra-$m'), label: Text(extraLabel(m)), selected: _minutes == m, onSelected: (v) => _set(() => _minutes = v ? m : null)),
      ]),
      if (measured != null) Padding(padding: const EdgeInsets.only(top: Space.s), child: Text('Mesuré à votre arrivée, avec votre accord : $measured min après l’heure prévue. À vous de confirmer.', style: TextStyle(color: p.muted))),
      const SizedBox(height: Space.m),
      TextField(
        key: const Key('review-note'), controller: _note, minLines: 1, maxLines: 4, maxLength: 1000,
        decoration: const InputDecoration(labelText: 'Note pour moi'),
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      ),
      OutlinedButton.icon(key: const Key('save-note'), onPressed: _busy ? null : _save, icon: const Icon(Icons.save_rounded), label: Text(_failed ? 'Réessayer' : 'Garder ma note')),
      if (_state != null)
        Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: Semantics(liveRegion: true, child: Row(key: const Key('review-state'), crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(_failed ? Icons.error_rounded : Icons.lock_rounded, color: _failed ? p.danger : p.verified),
            const SizedBox(width: Space.s),
            Expanded(child: Text(_state!)),
          ])),
        ),
      const SectionHeader('Et ensuite ?'),
      if (c.placeId != null || c.stops.isNotEmpty) ...[
        ActionTile(key: const Key('report-info'), icon: Icons.campaign_rounded, title: 'Signaler une information', subtitle: 'Pour aider les autres. Vous relisez tout avant de publier.', onTap: _report),
        const SizedBox(height: Space.s),
      ],
      if (c.placeId != null) ...[
        ActionTile(key: const Key('redo-outing'), icon: Icons.replay_rounded, title: 'Refaire cette sortie', subtitle: 'Vos choix sont repris, le reste est vérifié de nouveau', onTap: () => context.push('/plans/${c.planId}/refaire')),
        const SizedBox(height: Space.s),
      ],
      ActionTile(key: const Key('my-reviews'), icon: Icons.timer_rounded, title: 'Mes bilans et ma marge', subtitle: 'Prévoir un peu plus de temps, si vous le voulez', onTap: () => context.push('/bilans')),
      if (c.review != null || _state != null) TextButton.icon(key: const Key('delete-review'), onPressed: _busy ? null : _delete, icon: const Icon(Icons.delete_outline_rounded), label: const Text('Effacer ce bilan')),
    ]);
  }
}

/// Proposé sur l'accueil pendant une semaine, avec deux façons de dire non.
class ReviewHomeCard extends ConsumerStatefulWidget {
  final ({String planId, String place, String day}) review;
  const ReviewHomeCard({super.key, required this.review});
  @override
  ConsumerState<ReviewHomeCard> createState() => _ReviewHomeCardState();
}

class _ReviewHomeCardState extends ConsumerState<ReviewHomeCard> {
  bool _busy = false;
  Future<void> _no(bool never) async {
    if (_busy) return;
    setState(() => _busy = true);
    final repo = ref.read(repositoryProvider);
    try {
      never ? await repo.saveReviewSettings(askReview: false) : await repo.skipOutingReview(widget.review.planId);
      ref.invalidate(homeProvider);
      if (mounted && never) showDone(context, 'Nous ne demanderons plus. Vous pouvez changer d’avis dans « Mes bilans ».');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => GlassCard(
        key: const Key('review-card'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text('Comment s’est passée votre sortie ?', style: Theme.of(context).textTheme.titleMedium)),
          Text('${widget.review.place}, ${reviewDay(widget.review.day)}. Pour vous seul·e.'),
          const SizedBox(height: Space.s),
          FilledButton.tonalIcon(key: const Key('open-review'), onPressed: _busy ? null : () => context.push('/plans/${widget.review.planId}/bilan'), icon: const Icon(Icons.rate_review_rounded), label: const Text('Faire le bilan')),
          Wrap(spacing: Space.s, children: [
            TextButton(key: const Key('skip-review'), onPressed: _busy ? null : () => _no(false), child: const Text('Pas cette fois')),
            TextButton(key: const Key('never-review'), onPressed: _busy ? null : () => _no(true), child: const Text('Ne plus demander')),
          ]),
        ]),
      );
}

/// Bilans gardés, et marge personnelle : jamais calculée sans accord, jamais appliquée sans appui.
class MyReviewsScreen extends ConsumerStatefulWidget {
  const MyReviewsScreen({super.key});
  @override
  ConsumerState<MyReviewsScreen> createState() => _MyReviewsScreenState();
}

class _MyReviewsScreenState extends ConsumerState<MyReviewsScreen> {
  bool _busy = false;
  Future<void> _do(Future<Object?> Function(Repository r) f, [String? done]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f(ref.read(repositoryProvider));
      if (mounted && done != null) showDone(context, done);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      ref.invalidate(reviewSettingsProvider);
      ref.invalidate(homeProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes bilans')),
      body: AsyncView<ReviewSettings>(
        value: ref.watch(reviewSettingsProvider),
        onRetry: () => ref.invalidate(reviewSettingsProvider),
        loadingLabel: 'Chargement de vos bilans',
        builder: (s) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
          SwitchListTile(
            key: const Key('ask-review'), contentPadding: EdgeInsets.zero, title: const Text('Proposer un bilan après une sortie'), subtitle: const Text('Sur l’accueil seulement, sans notification'),
            value: s.askReview, onChanged: _busy ? null : (v) => _do((r) => r.saveReviewSettings(askReview: v)),
          ),
          const SectionHeader('Ma marge de trajet'),
          SwitchListTile(
            key: const Key('margin-consent'), contentPadding: EdgeInsets.zero, title: const Text('Calculer une marge à partir de mes bilans'),
            subtitle: const Text('Utilise seulement vos réponses sur le temps de trajet, et l’écart en minutes à l’arrivée. Ni lieu, ni position.'),
            value: s.marginConsent, onChanged: _busy ? null : (v) => _do((r) => r.saveReviewSettings(marginConsent: v), v ? null : 'Accord retiré, marge effacée.'),
          ),
          if (s.marginConsent || s.marginMinutes != null)
            GlassCard(
              key: const Key('margin'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Semantics(liveRegion: true, child: Text(s.marginMinutes == null ? 'Aucune marge appliquée' : 'Marge appliquée : ${s.marginMinutes} min', style: Theme.of(context).textTheme.titleMedium)),
                Text(s.explanation),
                if (s.marginMinutes != null) Text('Ajoutée avant votre heure limite de retour dans « Vérifier ma sortie ». Vous pouvez la changer à chaque sortie.', style: TextStyle(color: p.muted)),
                if (s.suggestion != null) ...[
                  const SizedBox(height: Space.s),
                  FilledButton.icon(key: const Key('accept-margin'), onPressed: _busy ? null : () => _do((r) => r.acceptMargin(s.suggestion!), 'Marge de ${s.suggestion} min gardée.'), icon: const Icon(Icons.more_time_rounded), label: Text('Prévoir ${s.suggestion} min de marge')),
                ],
                TextButton.icon(key: const Key('reset-margin'), onPressed: _busy ? null : () => _do((r) => r.resetMargin(), 'Marge remise à zéro. Les anciens bilans ne comptent plus.'), icon: const Icon(Icons.restart_alt_rounded), label: const Text('Remettre à zéro')),
              ]),
            ),
          const SectionHeader('Bilans gardés'),
          AsyncView<List<OutingReview>>(
            value: ref.watch(reviewsProvider),
            onRetry: () => ref.invalidate(reviewsProvider),
            builder: (items) => items.isEmpty
                ? Text('Aucun bilan. Après une sortie validée, l’accueil vous le propose.', style: TextStyle(color: p.muted))
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final r in items)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.s),
                        child: ActionTile(
                          icon: Icons.rate_review_rounded, title: r.place,
                          subtitle: [reviewDay(r.day), if (r.extraMinutes != null) extraLabel(r.extraMinutes!), if (r.obstacle != null && r.obstacle != 'none') 'obstacle : ${reviewObstacleLabels[r.obstacle]!.toLowerCase()}'].join(', '),
                          onTap: () => context.push('/plans/${r.planId}/bilan'),
                        ),
                      ),
                  ]),
          ),
        ]),
      ),
    );
  }
}
