import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../say/reach_screen.dart' show openMessagesProvider, shareTextProvider;
import 'outing_check_screen.dart' show clock;

/// Ce qui peut être partagé. Les points à vérifier (« toilettes adaptées ») disent un besoin. L'heure et l'arrivée chez soi disent quand le domicile est vide : décochées d'office.
enum SharePart {
  meeting('Lieu, jour et heure', true),
  unknowns('Ce qui reste à vérifier (peut révéler vos besoins)', false),
  exit('Mon départ limite du lieu', true),
  home('Mes heures de départ et de retour chez moi', false);

  const SharePart(this.label, this.initially);
  final String label;
  final bool initially;
}

/// Texte exact qui sera partagé. Jamais le handicap, le budget ni l'adresse du domicile ; un besoin seulement si la personne coche les points à vérifier.
String shareText(Plan plan, Set<SharePart> parts) {
  final place = plan.place, door = plan.door;
  final open = [for (final f in plan.findings) if (f.state != 'verified') f];
  return [
    if (plan.status == 'DRAFT') 'Projet de sortie, pas encore confirmé.',
    if (parts.contains(SharePart.meeting)) ...[
      place?.eventTitle ?? place?.name ?? plan.title,
      if (place != null) [if (place.eventTitle != null) place.name, if (place.address.isNotEmpty) place.address].join(', '),
      '${dayLabel(plan.date)} à ${clock(plan.date.toLocal())}',
      if (place?.isDemo ?? false) 'Exemple fictif.',
    ],
    if (parts.contains(SharePart.exit)) door?.latestExit == null ? 'Départ limite du lieu : inconnu.' : 'Je dois quitter le lieu au plus tard à ${clock(door!.latestExit!)}.',
    if (parts.contains(SharePart.home) && door != null) ...[
      if (door.leaveHome != null) 'Départ de chez moi : ${clock(door.leaveHome!)}.',
      if (door.home != null) 'Retour estimé chez moi : ${clock(door.home!)}.',
    ],
    if (parts.contains(SharePart.unknowns))
      if (open.isEmpty) 'L’accès au lieu reste à vérifier sur place.' else ...['Encore à vérifier :', for (final t in {for (final f in open) f.topic}) '- $t'],
  ].where((l) => l.isNotEmpty).join('\n');
}

/// Écran 7 : partager la sortie. Rien ne part d'ici : l'envoi se fait dans l'application de messages.
class ShareOutingScreen extends ConsumerStatefulWidget {
  final String planId;
  const ShareOutingScreen({super.key, required this.planId});
  @override
  ConsumerState<ShareOutingScreen> createState() => _ShareOutingScreenState();
}

class _ShareOutingScreenState extends ConsumerState<ShareOutingScreen> {
  final _parts = {for (final p in SharePart.values) if (p.initially) p};
  String? _message;

  Future<void> _open(String text) async {
    if (!await ref.read(openMessagesProvider)(null, text) && mounted) setState(() => _message = 'Aucune application de messages ne s’ouvre. Essayez « Partager autrement ».');
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(planProvider(widget.planId));
    final plan = value.value;
    final text = plan == null ? '' : shareText(plan, _parts);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Partager ma sortie')),
      bottomNavigationBar: plan == null
          ? null
          : BottomActionBar(children: [
              if (_message != null) Semantics(liveRegion: true, child: Text(_message!, style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w700))),
              PrimaryAction(key: const Key('share-messages'), label: 'Ouvrir Messages', icon: Icons.sms_rounded, onPressed: _parts.isEmpty ? null : () => _open(text)),
              TextButton(key: const Key('share-other'), onPressed: _parts.isEmpty ? null : () => ref.read(shareTextProvider)(text), child: const Text('Partager autrement')),
            ]),
      body: AsyncView<Plan>(
        value: value,
        onRetry: () => ref.invalidate(planProvider(widget.planId)),
        builder: (_) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          Semantics(header: true, child: Text('Choisissez ce que l’autre verra', style: Theme.of(context).textTheme.titleLarge)),
          for (final p in SharePart.values)
            CheckboxListTile(
              key: Key('share-${p.name}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(p.label),
              value: _parts.contains(p),
              onChanged: (v) => setState(() => v! ? _parts.add(p) : _parts.remove(p)),
            ),
          const SectionHeader('Texte exact'),
          GlassCard(child: Text(text.isEmpty ? 'Rien à partager.' : text, key: const Key('share-preview'))),
          const SizedBox(height: Space.m),
          const Text('Votre adresse et votre handicap ne sont jamais ajoutés. Une fois envoyé, ce message ne peut plus être repris.'),
          TextButton(onPressed: () => context.push('/pass'), child: const Text('Partager mes besoins avec mon Pass, que je peux couper')),
        ]),
      ),
    );
  }
}
