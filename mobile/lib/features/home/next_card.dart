import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/models.dart';
import '../../design/labels.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../together/widgets.dart' show HorizonButton, HorizonPanel;

/// Temps restant, dit comme on le dirait : « dans 25 min », « dans 3 h 20 », « demain », « dans 4 jours ».
String timeLeft(DateTime target, DateTime now) {
  final m = (target.difference(now).inSeconds / 60).ceil();
  if (m <= 1) return 'maintenant';
  if (m < 60) return 'dans $m min';
  final days = DateTime.utc(target.year, target.month, target.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  if (days == 0 || m < 6 * 60) return 'dans ${m ~/ 60} h${m % 60 == 0 ? '' : ' ${(m % 60).toString().padLeft(2, '0')}'}';
  return days == 1 ? 'demain' : 'dans ${plural(days, 'jour')}';
}

/// La seule carte forte de l'accueil : la prochaine chose qui compte, avec le temps qui reste.
class NextCard extends StatefulWidget {
  final NextUp? next;
  const NextCard({super.key, required this.next});
  @override
  State<NextCard> createState() => _NextCardState();
}

class _NextCardState extends State<NextCard> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    // Le temps restant se met à jour sans être relu à voix haute à chaque minute.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final n = widget.next;
    final now = DateTime.now();
    return HorizonPanel(
      builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text('Ensuite', style: t.titleMedium?.copyWith(color: ink, fontWeight: FontWeight.w800))),
        const SizedBox(height: Space.xs),
        if (n == null || !n.endAt.isAfter(now)) ...[
          Text('Rien de prévu pour l’instant', style: t.headlineSmall?.copyWith(color: ink)),
          const SizedBox(height: Space.xs),
          Text('Une envie, même petite ? On prépare la sortie avec vous, à votre rythme.', style: TextStyle(color: ink)),
          const SizedBox(height: Space.m),
          HorizonButton(icon: Icons.add_rounded, label: 'Préparer une sortie', onPressed: () => context.push('/planner')),
        ] else ...[
          // Le titre d'un plan finit par sa date, écrite juste dessous.
          Text(n.planId == null ? n.title : n.title.replaceFirst(RegExp(r' · [^·]*$'), ''), style: t.headlineSmall?.copyWith(color: ink)),
          const SizedBox(height: Space.xs),
          Text(
            !n.startAt.isAfter(now) ? 'En cours, jusqu’à ${hm(n.endAt)}' : '${dayLabel(n.startAt)} à ${hm(n.startAt)}, ${timeLeft(n.startAt, now)}',
            style: t.titleMedium?.copyWith(color: ink),
          ),
          if (n.departAt != null && n.departAt!.isAfter(now))
            Text(
              '${n.prepAt != null && n.prepAt!.isAfter(now) ? 'Se préparer dès ${hm(n.prepAt!)}, partir' : 'Partir'} à ${hm(n.departAt!)}',
              style: TextStyle(color: ink),
            ),
          // Le titre d'un plan cite souvent déjà le lieu.
          if (n.location != null && !n.title.contains(n.location!)) Text(n.location!, style: TextStyle(color: ink)),
          const SizedBox(height: Space.m),
          HorizonButton(
            icon: n.planId != null ? Icons.assignment_rounded : Icons.calendar_month_rounded,
            label: n.planId != null ? 'Ouvrir le plan' : 'Voir mon planning',
            onPressed: () => n.planId != null ? context.push(n.route) : context.go(n.route),
          ),
        ],
      ]),
    );
  }
}
