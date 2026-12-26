import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../together/widgets.dart';
import 'widgets.dart';

/// Accueil de la modération : ce qui attend, le plus urgent d'abord, puis l'accès aux files.
/// Réservé aux comptes MODERATOR : le serveur refuse les autres en 403, et l'entrée est masquée dans le profil.
class ModerationScreen extends ConsumerStatefulWidget {
  const ModerationScreen({super.key});
  @override
  ConsumerState<ModerationScreen> createState() => _ModerationScreenState();
}

class _ModerationScreenState extends ConsumerState<ModerationScreen> {
  late final _live = Live<Map<String, dynamic>>(() => ref.read(repositoryProvider).moderationOverview());

  @override
  void initState() {
    super.initState();
    _live.reload();
  }

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  Future<void> _open(String path) async {
    await context.push(path);
    if (mounted) await _live.reload(quiet: true);
  }

  static int _n(Map q, String key) => (q[key] as num?)?.toInt() ?? 0;

  /// Une phrase par idée, la plus importante d'abord.
  static String _sentences(Map q, [List<String> more = const []]) => _n(q, 'count') == 0
      ? 'Rien à traiter.'
      : [...more, if (q['oldestAt'] != null) 'Attente la plus longue : ${waitingFor(q['oldestAt'])}.', if (more.isEmpty && q['oldestAt'] == null) '${_n(q, 'count')} à traiter.'].join('\n');

  static List<String> _mine(Map q) => [if (_n(q, 'claimedByMe') > 0) 'Vous vous occupez de ${_n(q, 'claimedByMe')} dossier${_n(q, 'claimedByMe') > 1 ? 's' : ''}.'];

  Widget _tile(String kind, IconData icon, String title, Map q, [List<String> more = const []]) =>
      ActionTile(icon: icon, title: title, subtitle: _sentences(q, more), count: _n(q, 'count'), messages: false, onTap: () => _open('/moderation/$kind'));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Modération'), actions: [
      IconButton(tooltip: 'Actualiser', onPressed: _live.reload, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: LiveView<Map<String, dynamic>>(live: _live, loadingLabel: 'Chargement de la modération', builder: (context, data) {
      final p = context.palette;
      final together = data['together'] as Map, appeals = data['appeals'] as Map;
      final urgent = _n(together, 'urgent'), others = _n(together, 'claimedByOthers'), mine = _n(together, 'claimedByMe');
      final forMe = _n(appeals, 'forMe'), active = _n(data, 'activeMeasures');
      return RefreshIndicator(onRefresh: () => _live.reload(quiet: true), child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        if ((data['team'] as Map)['needsMore'] == true) GlassCard(
          tint: p.declared.withValues(alpha: 0.10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.group_off_rounded, color: p.declared),
            const SizedBox(width: Space.s),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text('Il faut une deuxième personne', style: Theme.of(context).textTheme.titleMedium)),
              const Text('Une seule personne modère Together.'),
              const Text('Elle ne peut pas réexaminer ses propres décisions en toute indépendance.'),
            ])),
          ]),
        ),
        if (data['launch'] case final Map launch when launch['open'] != true) GlassCard(
          tint: p.declared.withValues(alpha: 0.10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(header: true, child: Text('Together est fermé aux membres', style: Theme.of(context).textTheme.titleMedium)),
            Text(launch['enabled'] != true ? 'L’ouverture n’est pas activée sur ce serveur.' : 'Il faut au moins deux comptes de modération.'),
            const Text('Les signalements et réexamens déjà reçus restent à traiter.'),
          ]),
        ),
        const SectionHeader('Together'),
        if (urgent > 0) ActionTile(
          icon: Icons.priority_high_rounded, title: 'À traiter d’abord',
          subtitle: urgent == 1 ? '1 signalement concerne un mineur.' : '$urgent signalements concernent un mineur.', onTap: () => _open('/moderation/together'),
        ),
        _tile('together', Icons.report_rounded, 'Signalements de membres', together, [
          if (mine > 0) 'Vous vous occupez de $mine signalement${mine > 1 ? 's' : ''}.',
          if (others > 0) '$others pris en charge par une autre personne.',
        ]),
        _tile('appeals', Icons.rate_review_rounded, 'Réexamens', appeals, [
          forMe == 0 ? 'Aucun ne peut être traité par vous.' : 'Vous pouvez en traiter $forMe.',
          ..._mine(appeals),
        ]),
        ActionTile(icon: Icons.gavel_rounded, title: 'Mesures en cours', subtitle: active == 0 ? 'Aucune mesure en cours.' : '$active en cours.\nVous pouvez en lever une avant la fin.', onTap: () => _open('/moderation/history?filter=active')),
        ActionTile(icon: Icons.history_rounded, title: 'Historique des décisions', subtitle: 'Mesures, classements, réexamens et levées depuis un an.', onTap: () => _open('/moderation/history')),
        const SectionHeader('Lieux et trajets'),
        _tile('contributions', Icons.edit_location_alt_rounded, 'Contributions', data['contributions'] as Map, _mine(data['contributions'] as Map)),
        _tile('reports', Icons.flag_rounded, 'Signalements de lieux', data['reports'] as Map, _mine(data['reports'] as Map)),
        _tile('obstacles', Icons.warning_amber_rounded, 'Obstacles', data['obstacles'] as Map, _mine(data['obstacles'] as Map)),
        if (data['texts'] case final Map texts) _tile('texts', Icons.rate_review_outlined, 'Textes à relire', texts, _mine(texts)),
      ]));
    }),
  );
}
