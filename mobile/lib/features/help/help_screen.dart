import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_widgets.dart' show minutesLabel;
import '../together/widgets.dart';

/// État d'une date, toujours écrit : l'icône et la couleur ne suffisent pas.
String slotStateText(HelpSlot s) => switch (s.state) {
      'COVERED' => 'Avec ${s.who}',
      'PROPOSED' => 'À couvrir : un autre horaire vous est proposé',
      'PENDING' => s.gap == 'MOVED' ? 'À couvrir : nouvel horaire à confirmer' : 'À couvrir : réponse attendue',
      'SKIPPED' => 'Annulé ce jour-là',
      _ => switch (s.gap) {
          'QUIT' => 'À couvrir : la personne ne peut pas venir',
          'ABSENT' => 'À couvrir : absence déclarée',
          'MOVED' => 'À couvrir : nouvel horaire à confirmer',
          _ => 'À couvrir : personne pour le moment',
        },
    };
(IconData, Color) slotLook(BuildContext context, HelpSlot s) {
  final p = context.palette;
  return switch (s.state) {
    'COVERED' => (Icons.check_circle_rounded, p.verified),
    'SKIPPED' => (Icons.event_busy_rounded, p.muted),
    'PROPOSED' => (Icons.update_rounded, p.declared),
    'PENDING' => (Icons.hourglass_top_rounded, p.declared),
    _ => (Icons.person_search_rounded, p.declared),
  };
}
String slotTime(HelpSlot s) => s.flexible && !s.covered ? 'entre ${hm(s.from)} et ${hm(s.to)}' : 'de ${hm(s.startAt)} à ${hm(s.endAt)}';
String slotWhen(HelpSlot s) => '${dayLabel(s.startAt)}, ${slotTime(s)}';
String cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
String localDay(String date) => dayLabel(DateTime.parse(date));

String needRhythm(HelpNeed n) => n.recurrenceLabel == null
    ? cap(localDay(n.startsOn))
    : '${cap(n.recurrenceLabel!)}${n.endsOn == null ? '' : ', jusqu’au ${localDay(n.endsOn!)}'}';

/// Mes besoins d'aide : d'abord ce qui reste à couvrir, puis les besoins, puis les aides que j'apporte.
class HelpScreen extends ConsumerStatefulWidget {
  const HelpScreen({super.key});
  @override
  ConsumerState<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends ConsumerState<HelpScreen> {
  bool _allGaps = false;
  late final Live<(HelpOverview, List<ReceivedHelp>)> _live = Live(() async {
    final repo = ref.read(repositoryProvider);
    final mine = await repo.help();
    // Sans profil Together, ou accès fermé : personne ne peut rien me demander, le reste marche.
    final received = await repo.receivedHelp().catchError((Object e) => const <ReceivedHelp>[], test: (e) => const {403, 404}.contains(ApiException.from(e).status));
    return (mine, received);
  });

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

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Aide humaine'), actions: [IconButton(tooltip: 'Actualiser', onPressed: _live.reload, icon: const Icon(Icons.refresh_rounded))]),
      bottomNavigationBar: BottomActionBar(children: [PrimaryAction(key: const Key('help-new'), icon: Icons.add_rounded, label: 'Prévoir une aide', onPressed: () => _open('/life/help/new'))]),
      body: LiveView<(HelpOverview, List<ReceivedHelp>)>(live: _live, loadingLabel: 'Chargement des aides', builder: (context, d) {
        final (o, received) = d;
        final current = [for (final n in o.items) if (!n.past) n], past = [for (final n in o.items) if (n.past) n];
        final gaps = _allGaps ? o.gaps : o.gaps.take(4).toList();
        return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          if (o.items.isEmpty && received.isEmpty)
            const EmptyState(icon: Icons.handshake_rounded, title: 'Aucune aide prévue', body: 'Notez une aide déjà convenue, ou demandez à une personne de confiance. Rien n’est envoyé sans que vous ayez vu le message.'),
          if (o.gaps.isNotEmpty) ...[
            SectionHeader('Reste à couvrir (${o.gaps.length})'),
            for (final g in gaps) _SlotTile(g, title: g.title ?? 'Aide humaine', onTap: () => _open('/life/help/${g.needId}')),
            if (o.gaps.length > gaps.length) TextButton(onPressed: () => setState(() => _allGaps = true), child: Text('Voir les ${o.gaps.length} créneaux')),
          ] else if (current.isNotEmpty)
            GlassCard(tint: p.verified.withValues(alpha: 0.10), child: Row(children: [
              Icon(Icons.check_circle_rounded, color: p.verified),
              const SizedBox(width: Space.s),
              const Expanded(child: Text('Tout est couvert pour les cinq prochaines semaines.')),
            ])),
          if (o.overlaps.isNotEmpty) ...[
            SectionHeader(plural(o.overlaps.length, 'chevauchement')),
            for (final (a, b) in o.overlaps) Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(tint: p.declared.withValues(alpha: 0.10), child: Text('${cap(dayLabel(a.startAt))} : « ${a.title} » avec ${a.who} (${slotTime(a)}) et « ${b.title} » avec ${b.who} (${slotTime(b)}).')),
            ),
          ],
          if (current.isNotEmpty) const SectionHeader('Mes besoins'),
          for (final n in current) ActionTile(icon: n.freq == null ? Icons.event_rounded : Icons.repeat_rounded, title: n.label, subtitle: _summary(n), onTap: () => _open('/life/help/${n.id}')),
          if (received.isNotEmpty) const SectionHeader('Aider quelqu’un'),
          for (final r in received) ActionTile(
            icon: r.state == 'ACCEPTED' ? Icons.volunteer_activism_rounded : Icons.mark_email_unread_rounded,
            title: r.state == 'ACCEPTED' ? 'J’aide ${r.from}' : r.state == 'PENDING' ? '${r.from} vous demande une aide' : 'Demande de ${r.from}',
            subtitle: [r.task ?? 'Aide humaine', if (r.recurrenceLabel != null) r.recurrenceLabel! else slotWhen(r.slots.first), ?receivedStateText(r)].join('\n'),
            onTap: () => _open('/help/${r.id}'),
          ),
          if (past.isNotEmpty) ...[
            const SectionHeader('Passées'),
            for (final n in past) ActionTile(icon: Icons.history_rounded, title: n.label, subtitle: needRhythm(n), onTap: () => _open('/life/help/${n.id}')),
          ],
          const SizedBox(height: Space.m),
          Text('Vos notes, vos besoins et votre planning ne sont jamais montrés aux personnes qui vous aident.', style: TextStyle(color: p.muted)),
        ]);
      }),
    );
  }

  String _summary(HelpNeed n) {
    final open = n.slots.where((s) => !s.past && s.state != 'SKIPPED' && !s.covered).length;
    return '${needRhythm(n)}, ${minutesLabel(n.durationMinutes)}\n${open == 0 ? 'Couvert' : '${plural(open, 'date')} à couvrir'}';
  }
}

String? receivedStateText(ReceivedHelp r) => switch (r.state) {
      'PENDING' => 'Répondre avant : ${togetherDate(r.replyBy)}',
      'PROPOSED' => 'Votre horaire est proposé, réponse attendue',
      'EXPIRED' => 'Délai de réponse passé',
      'TAKEN' => 'Quelqu’un d’autre a accepté',
      _ => null,
    };

class _SlotTile extends StatelessWidget {
  final HelpSlot slot;
  final String title;
  final VoidCallback onTap;
  const _SlotTile(this.slot, {required this.title, required this.onTap});
  @override
  Widget build(BuildContext context) => ActionTile(icon: slotLook(context, slot).$1, title: '${cap(dayLabel(slot.startAt))} à ${hm(slot.startAt)}', subtitle: '$title\n${slotStateText(slot)}', onTap: onTap);
}
