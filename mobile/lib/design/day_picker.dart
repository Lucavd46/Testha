import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/settings/app_settings.dart';
import 'labels.dart';
import 'seuil_components.dart';
import 'theme.dart';
import 'tokens.dart';

class DayPicker extends ConsumerStatefulWidget {
  final bool first;
  const DayPicker({super.key, this.first = false});
  @override
  ConsumerState<DayPicker> createState() => _DayPickerState();
}

class _DayPickerState extends ConsumerState<DayPicker> {
  late bool calm = ref.read(settingsProvider).calm;
  bool saving = false;

  Future<void> _save() async {
    if (saving) return;
    setState(() => saving = true);
    final settings = ref.read(settingsProvider);
    try {
      final ok = await ref.read(sharedPrefsProvider).setBool('seuil.calmDay', calm);
      if (!ok) throw StateError('day');
      if (!mounted) return;
      final controller = ref.read(settingsProvider.notifier);
      await controller.update(settings.copyWith(calmDay: calm));
      if (mounted && !widget.first) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choix non enregistré. Réessayez.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final contrast = settings.highContrast || MediaQuery.highContrastOf(context);
    final preview = buildTheme(
      brightness: Brightness.light, seuil: true, simplified: calm || settings.simplified,
      calmDay: calm, highContrast: contrast, reduceMotion: true, minTap: settings.minTap,
    );
    final colors = preview.extension<UnlimitedTheme>()!.palette;
    return Scaffold(
      appBar: AppBar(title: Text(widget.first ? 'SEUIL' : 'Affichage de jour')),
      body: SafeArea(child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
        children: [
          Semantics(header: true, child: Text('Quel accueil préférez-vous ?', style: t.headlineMedium)),
          const SizedBox(height: 8),
          Text('Touchez un style pour le prévisualiser. Vous pourrez le changer dans Moi.', style: t.bodyLarge),
          const SizedBox(height: 18),
          for (final option in const [
            (false, 'Horizon Libre', 'Couleurs douces et paysage'),
            (true, 'Calme Essentiel', 'Grands titres et moins de détails'),
          ])
            Padding(padding: const EdgeInsets.only(bottom: 10), child: Semantics(
              selected: calm == option.$1,
              child: Material(
                color: calm == option.$1 ? p.surfaceHigh : p.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: calm == option.$1 ? p.primary : p.outline, width: calm == option.$1 ? 2 : 1)),
                child: ListTile(
                  key: Key(option.$1 ? 'choose-calm' : 'choose-horizon'),
                  title: Text(option.$2, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  subtitle: Text(option.$3),
                  trailing: Icon(calm == option.$1 ? Icons.check_circle_rounded : Icons.circle_outlined, color: p.primary),
                  onTap: saving ? null : () => setState(() => calm = option.$1),
                ),
              ),
            )),
          const SizedBox(height: 10),
          Semantics(liveRegion: true, header: true, child: Text(
            calm ? 'Aperçu de Calme Essentiel' : 'Aperçu d’Horizon Libre', style: t.titleMedium,
          )),
          const SizedBox(height: 8),
          Theme(data: preview, child: DecoratedBox(
            decoration: BoxDecoration(color: colors.background, borderRadius: BorderRadius.circular(22),
              border: Border.all(color: colors.outline)),
            child: Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 14), child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                DefaultTextStyle(style: preview.textTheme.bodyMedium!, child: SeuilGreeting(
                  greeting: 'Bonjour', date: dayLabel(DateTime.now()),
                )),
                ExcludeFocus(child: ExcludeSemantics(child: IgnorePointer(child: SeuilAction(onPressed: () {})))),
              ],
            )),
          )),
          const SizedBox(height: 16),
          if (contrast) const Text('Le contraste élevé reste prioritaire.'),
          Text('En automatique, Bleu Heure prend le relais de 20 h à 7 h, sauf pendant une sortie.', style: t.bodyMedium),
        ],
      )),
      bottomNavigationBar: SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: FilledButton(key: const Key('save-day'), onPressed: saving ? null : _save,
          child: Text(widget.first ? 'Continuer' : 'Enregistrer')),
      )),
    );
  }
}

class DisplayChoices extends ConsumerWidget {
  const DisplayChoices({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final p = context.palette;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ListTile(
        key: const Key('edit-day'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Affichage de jour'),
        subtitle: Text(settings.calm ? 'Calme Essentiel' : 'Horizon Libre'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const DayPicker())),
      ),
      const Divider(),
      for (final row in [
        ('system', 'Automatique', 'Jour de 7 h à 20 h. Pendant une sortie, le thème reste stable.'),
        ('light', 'Toujours jour', settings.calm ? 'Calme Essentiel' : 'Horizon Libre'),
        ('dark', 'Toujours nuit', 'Bleu Heure'),
      ])
        Semantics(selected: row.$1 == settings.theme, child: ListTile(
          key: Key('theme-${row.$1}'),
          contentPadding: EdgeInsets.zero,
          leading: Icon(row.$1 == settings.theme ? Icons.check_circle_rounded : Icons.circle_outlined, color: p.primary),
          title: Text(row.$2), subtitle: Text(row.$3),
          onTap: () => ref.read(settingsProvider.notifier).update(settings.copyWith(theme: row.$1)),
        )),
    ]);
  }
}
