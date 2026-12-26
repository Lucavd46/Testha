import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/account_screens.dart';

String _hm(String iso) => DateFormat('HH:mm', 'fr_FR').format(DateTime.parse(iso).toLocal());

/// Trajet du plan : « calculé » (horaires publiés du réseau) ou « estimation forfaitaire ».
/// Un trajet calculé n'est jamais présenté comme accessible sans source qui le déclare.
class TravelCard extends StatelessWidget {
  final Map<String, dynamic> travel;
  final DateTime? returnDeadline;
  const TravelCard({super.key, required this.travel, this.returnDeadline});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final calculated = travel['method'] == 'calculated';
    final alts = (travel['alternatives'] as List? ?? []).cast<Map>();
    final obstacles = (travel['obstacles'] as List? ?? []).cast<Map>();
    return GlassCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(calculated ? Icons.route_rounded : Icons.timelapse_rounded, color: p.primary),
          const SizedBox(width: Space.s),
          Expanded(child: Text(calculated ? 'Trajet calculé (horaires ${(travel['source'] as Map?)?['network'] ?? 'STAN'})' : 'Durée de trajet estimée', style: t.titleMedium)),
        ]),
        const SizedBox(height: Space.xs),
        if (!calculated) ...[
          Text('Estimation forfaitaire : ${_duration((travel['minutes'] as num).toInt())}. ${travel['reason'] ?? ''}'),
          if ('${travel['reason']}'.contains('Déplacements'))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => context.push('/profile/mobility'), child: const Text('Choisir mon arrêt de départ')),
            ),
        ] else ...[
          if (travel['source'] is Map) _TimetablePeriod(source: travel['source'] as Map),
          if (travel['homeStop'] is Map) Text('Depuis l’arrêt ${(travel['homeStop'] as Map)['name']}', style: TextStyle(color: p.muted)),
          _JourneyView(title: 'Aller', journey: travel['outbound'] as Map?),
          _JourneyView(title: 'Retour', journey: travel['inbound'] as Map?, missingReason: travel['inboundReason'] as String?),
          if (returnDeadline != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Text('Heure limite de retour : ${DateFormat('HH:mm', 'fr_FR').format(returnDeadline!.toLocal())}'),
            ),
          for (final a in (travel['assumptions'] as List? ?? [])) Text('• $a', style: TextStyle(color: p.muted, fontSize: 13)),
        ],
        if (obstacles.isNotEmpty) ...[
          const SizedBox(height: Space.s),
          Text('Obstacles signalés à proximité', style: t.titleSmall?.copyWith(color: p.danger)),
          for (final o in obstacles) Text('• ${obstacleKindLabels[o['kind']] ?? o['kind']}${o['description'] != null ? ' : ${o['description']}' : ''}'),
        ],
        if (alts.isNotEmpty) ...[
          const SizedBox(height: Space.s),
          Text('En cas d’imprévu', style: t.titleSmall),
          for (final a in alts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.phone_rounded, color: p.primary),
              title: Text('${a['name']}'),
              subtitle: Text('${a['phone']}'),
              onTap: () => launchUrl(Uri(scheme: 'tel', path: '${a['phone']}'.replaceAll(' ', ''))),
            ),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => showObstacleSheet(context),
            icon: const Icon(Icons.report_gmailerrorred_rounded),
            label: const Text('Signaler un obstacle'),
          ),
        ),
      ]),
    );
  }
}

String _duration(int m) => m < 90 ? '$m min' : '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${(m % 60).toString().padLeft(2, '0')}'}';

/// Période couverte par les horaires, jugée au jour où l'on regarde : un plan enregistré peut avoir vieilli.
class _TimetablePeriod extends StatelessWidget {
  final Map source;
  const _TimetablePeriod({required this.source});
  static DateTime? _date(Object? v) => v is String && v.length == 8 ? DateTime.tryParse(v) : null;
  @override
  Widget build(BuildContext context) {
    final from = _date(source['validFrom']), to = _date(source['validTo']);
    if (from == null || to == null) return const SizedBox.shrink();
    final p = context.palette;
    final f = DateFormat('dd/MM/yyyy', 'fr_FR');
    final now = DateTime.now();
    final left = to.difference(DateTime(now.year, now.month, now.day)).inHours / 24;
    final (IconData icon, Color color, String text) = left < 0
        ? (Icons.event_busy_rounded, p.danger, 'Horaires périmés depuis le ${f.format(to)} : ne vous y fiez plus. Refaites un plan pour des heures à jour.')
        : left <= 14
            ? (Icons.update_rounded, p.declared, 'Horaires valables jusqu’au ${f.format(to)} : ils expirent bientôt, revérifiez-les avant de partir.')
            : (Icons.event_available_rounded, p.muted, 'Horaires théoriques valables du ${f.format(from)} au ${f.format(to)}');
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: Space.xs),
        Expanded(child: Text(text, style: TextStyle(color: color))),
      ]),
    );
  }
}

class _JourneyView extends StatelessWidget {
  final String title;
  final Map? journey;
  final String? missingReason;
  const _JourneyView({required this.title, required this.journey, this.missingReason});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final j = journey;
    if (j == null) {
      return Padding(
        padding: const EdgeInsets.only(top: Space.s),
        child: Text('$title : ${missingReason ?? 'aucun trajet trouvé dans les horaires publiés.'}', style: TextStyle(color: p.danger)),
      );
    }
    final (String accLabel, Color accColor) = switch (j['accessibility']) {
      'confirmed' => ('Accessibilité du trajet déclarée par la source', p.verified),
      'partially_declared' => ('Accessibilité partiellement déclarée', p.declared),
      _ => ('Accessibilité du trajet non confirmée', p.unknown),
    };
    final legs = (j['legs'] as List).cast<Map>();
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$title · ${_hm(j['departure'] as String)} → ${_hm(j['arrival'] as String)} · ${j['durationMinutes']} min'
            '${(j['transfers'] as num) > 0 ? ' · ${plural(j['transfers'] as num, 'correspondance')}' : ''}', style: Theme.of(context).textTheme.titleSmall),
        for (final l in legs)
          Padding(
            padding: const EdgeInsets.only(left: Space.s, top: 2),
            child: Text(switch (l['kind']) {
              'ride' => '${_hm(l['departure'] as String)} Ligne ${l['line']} (${l['headsign']}) : ${(l['from'] as Map)['name']} → ${(l['to'] as Map)['name']}, ${l['minutes']} min',
              'walk' => '${l['minutes']} min à pied ou en fauteuil (estimé) vers ${l['to']}',
              _ => 'Correspondance à ${l['at']} (${l['minutes']} min)',
            }),
          ),
        const SizedBox(height: 4),
        Semantics(
          label: accLabel,
          child: Row(children: [
            Icon(Icons.accessible_rounded, size: 18, color: accColor),
            const SizedBox(width: 4),
            Flexible(child: Text(accLabel, style: TextStyle(color: accColor, fontWeight: FontWeight.w700))),
          ]),
        ),
        for (final n in (j['accessibilityNotes'] as List? ?? []).take(2)) Text('• $n', style: TextStyle(color: p.muted, fontSize: 13)),
      ]),
    );
  }
}

/// Encadré de l'événement Freedom Night lié au plan (contacts et liens officiels uniquement).
class CultureEventCard extends StatelessWidget {
  final Map<String, dynamic> event;
  const CultureEventCard({super.key, required this.event});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Sortie : ${event['title']}', style: Theme.of(context).textTheme.titleMedium),
        if (event['accessibilityPublished'] != true)
          Text('Places PMR et accompagnateurs : non communiqués par la source. Contactez l’organisateur.', style: TextStyle(color: p.muted)),
        Wrap(spacing: Space.s, children: [
          if (event['phone'] != null)
            TextButton.icon(onPressed: () => launchUrl(Uri(scheme: 'tel', path: '${event['phone']}'.replaceAll(' ', ''))), icon: const Icon(Icons.phone_rounded), label: const Text('Appeler')),
          if (event['bookingUrl'] != null)
            TextButton.icon(onPressed: () => launchUrl(Uri.parse('${event['bookingUrl']}'), mode: LaunchMode.externalApplication), icon: const Icon(Icons.confirmation_number_rounded), label: const Text('Billetterie officielle')),
          if (event['website'] != null)
            TextButton.icon(onPressed: () => launchUrl(Uri.parse('${event['website']}'), mode: LaunchMode.externalApplication), icon: const Icon(Icons.open_in_new_rounded), label: const Text('Site officiel')),
          TextButton(onPressed: () => context.push('/events/${event['id']}'), child: const Text('Fiche de la sortie')),
        ]),
      ]),
    );
  }
}
