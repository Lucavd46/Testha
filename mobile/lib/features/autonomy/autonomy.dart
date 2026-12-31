import '../../seuil.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../../core/settings/app_settings.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Mode autonomie maximale : raccourcis favoris, commande vocale de navigation, grandes zones tactiles.
/// Aucun geste complexe : tout se fait par un appui simple, au clavier, au contacteur ou à la voix.

typedef Shortcut = ({String label, IconData icon, String route});

const shortcutCatalog = <String, Shortcut>{
  'say': (label: 'Demander de l’aide', icon: Icons.front_hand_rounded, route: '/say'),
  'outing': (label: 'Sortie en cours', icon: Icons.directions_walk_rounded, route: '/outing'),
  'day': (label: 'Ma journée', icon: Icons.wb_sunny_rounded, route: '/assistant/briefing'),
  'planning': (label: 'Planning', icon: Icons.calendar_month_rounded, route: '/calendar'),
  'copilot': (label: 'Copilot', icon: Icons.auto_awesome_rounded, route: '/assistant'),
  'together': (label: 'Sortir à plusieurs', icon: Icons.diversity_1_rounded, route: '/together'),
  'explore': (label: 'Explorer', icon: Icons.explore_rounded, route: '/explore'),
  'events': (label: 'Concerts et sorties', icon: Icons.nightlife_rounded, route: '/events'),
  'planner': (label: 'Organiser une sortie', icon: Icons.route_rounded, route: '/planner'),
  'admin': (label: 'Mes démarches', icon: Icons.folder_shared_rounded, route: '/admin'),
  'homes': (label: 'Mes logements', icon: Icons.home_work_rounded, route: '/homes'),
  'pass': (label: 'Pass', icon: Icons.badge_rounded, route: '/pass'),
  'favorites': (label: 'Mes favoris', icon: Icons.favorite_rounded, route: '/favorites'),
};

const _tabs = ['/home', '/explore', '/assistant', '/calendar', '/profile'];

/// Ouvre une route : onglets principaux sans empiler, écrans secondaires empilés (retour possible).
void openRoute(BuildContext context, String route) => openRouteWith(GoRouter.of(context), route);

void openRouteWith(GoRouter router, String route) {
  if (_tabs.contains(Uri.parse(route).path)) {
    router.go(route);
  } else {
    router.push(route);
  }
}

String _norm(String s) => s.toLowerCase().normalize();

extension on String {
  String normalize() => replaceAll(RegExp('[àâä]'), 'a').replaceAll(RegExp('[éèêë]'), 'e').replaceAll(RegExp('[îï]'), 'i').replaceAll(RegExp('[ôö]'), 'o').replaceAll(RegExp('[ùûü]'), 'u').replaceAll('ç', 'c').replaceAll(RegExp(r"[’']"), ' ');
}

/// Commandes vocales de navigation. Renvoie une route, « back » pour revenir, ou null si rien n'est reconnu.
/// Les mots-clés sont simples et courts pour être prononcés facilement.
String? parseVoiceCommand(String said) {
  final t = ' ${_norm(said)} ';
  bool has(List<String> words) => words.any((w) => RegExp('(^|[^a-z])$w([^a-z]|\$)').hasMatch(t));
  if (has(['retour', 'reviens', 'revenir', 'precedent'])) return 'back';
  if (has(['aide', 'aidez-moi', 'phrases?'])) return '/say';
  if (has(['journee', 'resume', 'aujourd hui'])) return '/assistant/briefing';
  if (has(['demarches?', 'papiers', 'mdph', 'dossiers?'])) return '/admin';
  if (has(['logements?', 'appartements?'])) return '/homes';
  if (has(['together', 'amis?', 'groupes?', 'sortir a plusieurs'])) return '/together';
  if (has(['pass', 'carte de besoins'])) return '/pass';
  if (has(['concerts?', 'evenements?', 'sorties'])) return '/events';
  if (has(['planning', 'agenda', 'calendrier', 'rendez-vous'])) return '/calendar';
  if (has(['explorer', 'decouvrir', 'carte', 'lieux'])) return '/explore';
  if (has(['copilot', 'copilote', 'assistant'])) return '/assistant';
  if (has(['profil', 'reglages', 'parametres', 'compte'])) return '/profile';
  if (has(['accueil', 'maison', 'debut'])) return '/home';
  return null;
}

/// « En sortie » : les quatre actions à la voix. Une phrase ouvre l'écran, elle ne lance jamais d'appel ni de changement.
/// 0 bloqué, 1 plan B, 2 appeler, 3 rentrer ; null si rien n'est sûr.
int? parseOutingCommand(String said) {
  final t = ' ${_norm(said)} ';
  bool has(String words) => RegExp('(^|[^a-z])($words)([^a-z]|\$)').hasMatch(t);
  if (has('bloque|bloquee|coince|coincee|aide|aidez|secours')) return 0;
  if (has('appeler|appelle|appelez|telephoner|telephone')) return 2;
  if (has('rentrer|rentre|retour|maison')) return 3;
  if (has('plan b|autre solution|autre trajet|probleme|imprevu')) return 1;
  return null;
}

/// Remplace la reconnaissance vocale dans les tests (aucun micro disponible).
@visibleForTesting
Future<String?> Function()? debugVoiceListener;

/// Bouton de commande vocale (reconnaissance sur l'appareil uniquement, rien n'est envoyé à un tiers).
class VoiceCommandButton extends StatefulWidget {
  /// Testable : remplace la reconnaissance réelle.
  final Future<String?> Function()? listenOverride;
  /// Commandes propres à un écran : renvoie vrai si la phrase a été comprise.
  final bool Function(String said)? onSaid;
  final String label;
  final String? examples;
  const VoiceCommandButton({super.key, this.listenOverride, this.onSaid, this.label = 'Commande vocale', this.examples});
  @override
  State<VoiceCommandButton> createState() => _VoiceCommandButtonState();
}

class _VoiceCommandButtonState extends State<VoiceCommandButton> {
  final _speech = SpeechToText();
  bool _listening = false;

  Future<String?> _listen() async {
    final ready = await _speech.initialize();
    if (!ready) return null;
    String heard = '';
    await _speech.listen(
      onResult: (r) => heard = r.recognizedWords,
      listenOptions: SpeechListenOptions(localeId: 'fr_FR', onDevice: true, partialResults: false, listenMode: ListenMode.confirmation, listenFor: const Duration(seconds: 6)),
    );
    // Attend la fin de l'écoute (au plus 7 s).
    for (var i = 0; i < 70 && _speech.isListening; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return heard;
  }

  Future<void> _go() async {
    if (_listening) return;
    setState(() {
      _listening = true;
    });
    String? heard;
    try {
      heard = await (widget.listenOverride ?? debugVoiceListener ?? _listen)();
    } catch (_) {
      heard = null;
    }
    if (!mounted) return;
    setState(() {
      _listening = false;
    });
    if (heard == null) {
      showMessage(context, 'Commande vocale indisponible sur cet appareil. Utilisez les raccourcis ou Voice Access.');
      return;
    }
    if (widget.onSaid?.call(heard) ?? false) return;
    final route = widget.onSaid == null ? parseVoiceCommand(heard) : null;
    if (route == null) {
      showMessage(context, heard.isEmpty ? 'Je n’ai rien entendu. Réessayez.' : 'Commande « $heard » non reconnue. Dites par exemple ${widget.examples ?? '« planning », « ma journée » ou « retour »'}.');
      return;
    }
    if (route == 'back') {
      if (context.canPop()) context.pop();
      return;
    }
    openRoute(context, route);
  }

  @override
  Widget build(BuildContext context) {
    final u = context.u;
    return FilledButton.tonalIcon(
      style: FilledButton.styleFrom(minimumSize: Size.fromHeight(u.primaryTap)),
      onPressed: _go,
      icon: Icon(_listening ? Icons.hearing_rounded : Icons.mic_rounded),
      label: Text(_listening ? 'J’écoute…' : widget.label),
    );
  }
}

/// Raccourcis favoris de l'accueil : grandes cibles, deux colonnes, un appui = un écran.
class ShortcutsPanel extends ConsumerWidget {
  const ShortcutsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final u = context.u;
    final p = u.palette;
    final beta = ref.watch(seuilProvider);
    final items = [for (final id in s.shortcuts) if (shortcutCatalog[id] != null && (!beta || !frozenPath(shortcutCatalog[id]!.route))) (id: id, s: shortcutCatalog[id]!)];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Mes raccourcis', trailing: TextButton(onPressed: () => context.push('/profile/autonomy'), child: const Text('Modifier'))),
      LayoutBuilder(builder: (context, c) {
        // Deux colonnes si la place le permet (texte agrandi : une seule colonne, rien n'est tronqué).
        final cols = c.maxWidth >= 340 && MediaQuery.textScalerOf(context).scale(1) < 1.6 ? 2 : 1;
        final w = (c.maxWidth - (cols - 1) * Space.s) / cols;
        return Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          for (final it in items)
            SizedBox(
              width: w,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: Size.fromHeight(u.primaryTap + 16),
                  backgroundColor: Color.alphaBlend(p.primary.withValues(alpha: u.isDark ? 0.28 : 0.12), p.surface),
                  foregroundColor: p.onSurface,
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
                ),
                onPressed: () => openRoute(context, it.s.route),
                child: Row(children: [
                  Icon(it.s.icon, color: p.primary, size: 28),
                  const SizedBox(width: Space.s),
                  Expanded(child: Text(it.s.label, style: const TextStyle(fontWeight: FontWeight.w700))),
                ]),
              ),
            ),
        ]);
      }),
      const SizedBox(height: Space.s),
      const VoiceCommandButton(),
    ]);
  }
}

/// Réglages du mode autonomie maximale (Profil → Affichage → Mode autonomie maximale).
class AutonomySettingsScreen extends ConsumerWidget {
  const AutonomySettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final c = ref.read(settingsProvider.notifier);
    final p = context.palette;
    final beta = ref.watch(seuilProvider);
    bool visible(String k) => !beta || !frozenPath(shortcutCatalog[k]!.route);
    final available = shortcutCatalog.keys.where((k) => visible(k) && !s.shortcuts.contains(k)).toList();
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mode autonomie maximale')),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Activer le mode autonomie maximale'),
          subtitle: const Text('Zones tactiles d’au moins 64 dp, raccourcis et commande vocale en haut de l’accueil, actions principales en bas.'),
          value: s.autonomy,
          onChanged: (v) => c.update(s.copyWith(autonomy: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Affichage simplifié'),
          subtitle: Text('Chaque écran montre l’essentiel et un grand bouton. Le reste s’ouvre avec « Voir plus ».${s.autonomy ? '' : ' Active aussi le mode autonomie.'}'),
          value: s.simplified,
          onChanged: (v) => c.update(s.copyWith(simpleView: v, autonomy: v || s.autonomy)),
        ),
        const SectionHeader('Main utilisée'),
        SegmentChoice<String>(
          options: const [('left', 'Gauche'), ('none', 'Les deux'), ('right', 'Droite')],
          selected: s.hand,
          onChanged: (v) => c.update(s.copyWith(hand: v)),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: Text('Le bouton principal se place de ce côté, près du pouce.', style: TextStyle(color: p.muted)),
        ),
        const SectionHeader('Taille des zones tactiles'),
        SegmentChoice<int>(
          options: const [(48, 'Standard'), (64, 'Grande'), (80, 'Très grande')],
          selected: s.touchSize,
          onChanged: (v) => c.update(s.copyWith(touchSize: v)),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: Text('Taille actuelle : ${s.minTap.round()} dp${s.autonomy && s.touchSize < 64 ? ' (64 dp minimum en mode autonomie)' : ''}.${s.minTap > 64 ? ' Les boutons sans texte s’arrêtent à 64 dp, pour tenir côte à côte.' : ''}', style: TextStyle(color: p.muted)),
        ),
        const SectionHeader('Appuis involontaires'),
        Text('Utile si vos mains tremblent. Rien ne change pour TalkBack, un contacteur ou un clavier.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        Text('Délai entre deux appuis', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: Space.xs),
        SegmentChoice<int>(
          options: const [(0, 'Aucun'), (500, '0,5 s'), (1000, '1 s')],
          selected: s.repeatDelay,
          onChanged: (v) => c.update(s.copyWith(repeatDelay: v)),
        ),
        const SizedBox(height: Space.m),
        Text('Durée d’un appui pour qu’il compte', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: Space.xs),
        SegmentChoice<int>(
          options: const [(0, 'Courte'), (200, '0,2 s'), (400, '0,4 s')],
          selected: s.holdDelay,
          onChanged: (v) => c.update(s.copyWith(holdDelay: v)),
        ),
        const SectionHeader('Mes raccourcis'),
        Text('Ils s’affichent en haut de l’accueil en mode autonomie. Les trois premiers sont aussi sur le widget du téléphone. Changez l’ordre avec les flèches.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        for (var i = 0; i < s.shortcuts.length; i++)
          if (shortcutCatalog[s.shortcuts[i]] case final sc? when visible(s.shortcuts[i]))
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(
                padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 4),
                child: Row(children: [
                  Icon(sc.icon, color: p.primary),
                  const SizedBox(width: Space.s),
                  Expanded(child: Text(sc.label, style: const TextStyle(fontWeight: FontWeight.w600))),
                  IconButton(tooltip: 'Monter ${sc.label}', onPressed: i == 0 ? null : () => c.moveShortcut(s.shortcuts[i], -1), icon: const Icon(Icons.arrow_upward_rounded)),
                  IconButton(tooltip: 'Descendre ${sc.label}', onPressed: i == s.shortcuts.length - 1 ? null : () => c.moveShortcut(s.shortcuts[i], 1), icon: const Icon(Icons.arrow_downward_rounded)),
                  IconButton(tooltip: 'Retirer ${sc.label}', onPressed: () => c.toggleShortcut(s.shortcuts[i]), icon: const Icon(Icons.remove_circle_outline_rounded)),
                ]),
              ),
            ),
        if (available.isNotEmpty) ...[
          const SectionHeader('Ajouter un raccourci'),
          for (final k in available)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(shortcutCatalog[k]!.icon, color: p.primary),
              title: Text(shortcutCatalog[k]!.label),
              trailing: const Icon(Icons.add_circle_outline_rounded),
              onTap: () => c.toggleShortcut(k),
            ),
        ],
        const SectionHeader('Commande vocale'),
        if (beta) const Text('Dites « explorer », « profil », « accueil » ou « retour ». Vous pouvez aussi utiliser les boutons.')
        else const Text('Dites « ma journée », « planning », « explorer », « copilot », « profil », « accueil », « mes démarches », « sortir à plusieurs » ou « retour ». '
            'La reconnaissance se fait sur l’appareil. SEUIL reste aussi utilisable avec Voice Access, TalkBack, un contacteur ou un clavier : '
            'chaque bouton porte un nom visible, et aucun geste de glisser ni d’appui long n’est obligatoire.'),
      ]),
    );
  }
}
