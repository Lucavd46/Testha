import '../../seuil.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/onboarding_progress.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/display_switches.dart';
import '../together/widgets.dart' show HorizonPanel;
import 'your_data_screen.dart' show BulletText;

/// Présentation avant l'inscription, ouverte depuis la connexion : découverte (avec le confort d'affichage), puis bénéfices.
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});
  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  bool _second = false;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _show({required bool second}) {
    setState(() => _second = second);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (second) ref.read(onboardingProgressProvider).markWelcomeSeen();
    SemanticsService.sendAnnouncement(View.of(context), second ? 'Ce que l’application change pour vous' : 'Découvrir SEUIL', TextDirection.ltr);
  }

  List<Widget> _discover(TextTheme t) => [
        HorizonPanel(
          builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Icon(Icons.wb_twilight_rounded, size: 44, color: ink),
            const SizedBox(height: Space.m),
            Semantics(header: true, child: Text(ref.watch(seuilProvider) ? 'Sortir, et rentrer, en confiance.' : 'Sortir, à votre façon', style: t.headlineMedium?.copyWith(color: ink))),
            const SizedBox(height: Space.s),
            const Text('Dites votre envie. SEUIL vous aide à trouver le lieu, le trajet et le bon moment.'),
          ]),
        ),
        const SizedBox(height: Space.l),
        Semantics(header: true, child: Text('D’abord, votre confort', style: t.titleLarge)),
        const SizedBox(height: Space.xs),
        Text('Réglez l’affichage maintenant. Vous pourrez le changer dans les réglages.', style: TextStyle(color: context.palette.muted)),
        const DisplaySwitches(),
      ];

  List<Widget> _benefits(TextTheme t) => [
        Semantics(header: true, child: Text('Ce que l’application change pour vous', style: t.headlineSmall)),
        const SizedBox(height: Space.m),
        for (final (icon, title, body) in const [
          (Icons.route_rounded, 'Une sortie préparée', 'Une phrase suffit : lieu, trajet, horaires et points à vérifier.'),
          (Icons.accessibility_new_rounded, 'Des lieux qui vous conviennent', 'Chaque information d’accès dit d’où elle vient, et si elle a été vérifiée.'),
          (Icons.schedule_rounded, 'Le retour en tête', 'Indiquez votre heure de retour, la durée du trajet et votre marge pour calculer quand partir.'),
          (Icons.badge_outlined, 'Votre Pass', 'Choisissez les informations à partager et révoquez le lien quand vous le souhaitez.'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: GlassCard(
              child: MergeSemantics(
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(icon, color: context.palette.primary, size: 28),
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: t.titleMedium),
                      const SizedBox(height: Space.xs),
                      Text(body),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        const SizedBox(height: Space.s),
        const BulletText('Aucun diagnostic demandé. Vous pouvez ne rien dire sur votre handicap.', icon: Icons.lock_rounded, size: 20),
        const SizedBox(height: Space.m),
        if (EnvPolicy.current.allowsServerOverride) ...[
          OutlinedButton.icon(
            icon: const Icon(Icons.science_rounded),
            label: const Text('Essayer sans compte'),
            onPressed: () => ref.read(authProvider.notifier).startDemo(),
          ),
          const SizedBox(height: Space.s),
        ],
        TextButton(onPressed: () => context.go('/login'), child: const Text('J’ai déjà un compte')),
      ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return PopScope<Object?>(
      canPop: !_second,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _show(second: false);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Bienvenue'),
          actions: [TextButton(onPressed: () => context.go('/register'), child: const Text('Passer'))],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(Space.m),
            child: FilledButton(
              onPressed: _second ? () => context.go('/register') : () => _show(second: true),
              child: Text(_second ? 'Créer un compte' : 'Continuer'),
            ),
          ),
        ),
        body: ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.l), children: _second ? _benefits(t) : _discover(t)),
      ),
    );
  }
}
