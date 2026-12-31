import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/models.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Ce que l'on sait vraiment du plan, en quatre groupes. Icône, texte et couleur disent la même chose.
class FindingsView extends StatelessWidget {
  final List<PlanFinding> findings;
  const FindingsView({super.key, required this.findings});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Ce qui peut empêcher la sortie d'abord ; ce qui est sûr en dernier.
    final groups = [
      ('obstacle', 'Obstacles', 'Peut empêcher la sortie', Icons.block_rounded, p.danger),
      ('missing', 'Informations manquantes', 'À demander avant de partir', Icons.help_rounded, p.declared),
      ('uncertain', 'Incertain', 'Déclaré, ancien ou estimé : pas vérifié', Icons.pending_rounded, p.primary),
      ('verified', 'Vérifié', 'Contrôlé, ou tiré de votre planning', Icons.check_circle_rounded, p.verified),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Ce que l’on sait'),
      for (final (state, title, hint, icon, color) in groups)
        if (findings.any((f) => f.state == state))
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: _Group(title: title, hint: hint, icon: icon, color: color, items: findings.where((f) => f.state == state).toList(), open: state == 'obstacle' || state == 'missing'),
          ),
    ]);
  }
}

class _Group extends StatelessWidget {
  final String title;
  final String hint;
  final IconData icon;
  final Color color;
  final List<PlanFinding> items;
  final bool open;
  const _Group({required this.title, required this.hint, required this.icon, required this.color, required this.items, required this.open});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    return GlassCard(
      padding: EdgeInsets.zero,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey('constats-$title'),
          initiallyExpanded: open,
          leading: Icon(icon, color: color),
          tilePadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 4),
          childrenPadding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: Text(title, style: t.titleMedium?.copyWith(color: color)),
          subtitle: Text('${plural(items.length, 'point')} · $hint', style: TextStyle(color: p.muted)),
          children: [for (final f in items) _Line(f)],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  final PlanFinding f;
  const _Line(this.f);
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final a = f.action;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        MergeSemantics(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(f.essential ? '${f.topic} (indispensable)' : f.topic, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(f.text),
            if (f.source != null) Text(f.source!, style: TextStyle(color: p.muted, fontSize: 13)),
          ]),
        ),
        if (a != null)
          TextButton.icon(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: Space.xs)),
            onPressed: () => a.phone != null ? launchUrl(Uri(scheme: 'tel', path: a.phone!.replaceAll(' ', ''))) : _open(context, a.route!),
            icon: Icon(a.phone != null ? Icons.phone_rounded : Icons.chevron_right_rounded),
            // Le sujet distingue deux boutons « Appeler le lieu » à l'oreille.
            label: Text(a.phone != null ? '${a.label} · ${a.phone}' : a.label, semanticsLabel: '${a.label}, pour : ${f.topic}'),
          ),
      ]),
    );
  }

  /// Le planning est un onglet : on y va, au lieu d'empiler un écran.
  void _open(BuildContext context, String route) => route == '/calendar' ? context.go(route) : context.push(route);
}
