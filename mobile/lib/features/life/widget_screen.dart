import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/launch/next_step.dart';
import '../../core/settings/app_settings.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Réglage du widget « Prochaine étape » : ce qu'il montre, et comment le poser sans appui long ni glisser.
class WidgetScreen extends ConsumerStatefulWidget {
  const WidgetScreen({super.key});
  @override
  ConsumerState<WidgetScreen> createState() => _WidgetScreenState();
}

class _WidgetScreenState extends ConsumerState<WidgetScreen> with WidgetsBindingObserver {
  int? _count;
  bool _manual = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // La boîte d'Android vient de se fermer : le widget est peut-être posé.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final widget = ref.read(nextStepWidgetProvider);
    final n = await widget.count();
    if (!mounted) return;
    final added = _count == 0 && n > 0;
    setState(() => _count = n);
    if (added) await widget.sync();
  }

  Future<void> _pin() async {
    final ok = await ref.read(nextStepWidgetProvider).pin();
    if (mounted && !ok) setState(() => _manual = true);
  }

  Future<void> _choose(String detail) async {
    await ref.read(settingsProvider.notifier).update(ref.read(settingsProvider).copyWith(widgetDetail: detail));
    // L'ancien contenu disparaît même si le serveur ne répond pas.
    await clearNextStep();
    await ref.read(nextStepWidgetProvider).sync();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, detail = ref.watch(settingsProvider.select((s) => s.widgetDetail));
    final android = defaultTargetPlatform == TargetPlatform.android;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Prochaine étape')),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        const Text('Un cadre sur votre écran d’accueil : l’heure de ce qui vient ensuite. Un appui ouvre votre plan ou votre planning.'),
        const SectionHeader('Ce que le cadre montre'),
        RadioGroup<String>(
          groupValue: detail,
          onChanged: (v) => v == null ? null : _choose(v),
          child: Column(children: [
            for (final (value, label) in widgetDetails)
              RadioListTile<String>(key: Key('detail-$value'), contentPadding: EdgeInsets.zero, value: value, title: Text(label)),
          ]),
        ),
        Text(detail == 'discreet' ? 'Le titre et le lieu ne sont pas transmis à l’écran d’accueil.' : 'Toute personne qui voit votre écran d’accueil pourra lire ces informations. Un soin ou une aide y reste écrit « Rendez-vous », sans lieu.', style: TextStyle(color: p.muted)),
        const SectionHeader('Sur votre écran d’accueil'),
        if (!android)
          const Text('Ce cadre existe sur Android seulement.')
        else ...[
          if ((_count ?? 0) > 0)
            Row(children: [Icon(Icons.check_circle_rounded, color: p.verified), const SizedBox(width: Space.s), const Expanded(child: Text('Le cadre est posé.', key: Key('widget-on'), style: TextStyle(fontWeight: FontWeight.w700)))])
          else
            PrimaryAction(key: const Key('widget-pin'), icon: Icons.add_to_home_screen_rounded, label: 'Ajouter à l’écran d’accueil', onPressed: _pin),
          if (_manual)
            const Padding(
              padding: EdgeInsets.only(top: Space.s),
              child: Text('Votre téléphone ne permet pas de l’ajouter d’ici. Restez appuyé sur un espace vide de l’écran d’accueil, choisissez « Widgets », puis UNLIMITED. Une personne peut le faire pour vous : aucune donnée ne lui est montrée.', key: Key('widget-manual')),
            ),
          const SizedBox(height: Space.s),
          Text('Il se met à jour quand vous ouvrez ou quittez UNLIMITED, et écrit l’heure de sa dernière mise à jour. Un changement fait sur un autre appareil n’y apparaît qu’ensuite. Il s’efface quand vous vous déconnectez.', style: TextStyle(color: p.muted)),
        ],
        const SectionHeader('Ouvrir d’un appui'),
        const Text('« Demander de l’aide » et « Sortie en cours » peuvent aussi devenir des raccourcis de l’écran d’accueil.'),
        const SizedBox(height: Space.s),
        OutlinedButton(onPressed: () => context.push('/profile/autonomy'), child: const Text('Choisir mes raccourcis')),
      ]),
    );
  }
}
