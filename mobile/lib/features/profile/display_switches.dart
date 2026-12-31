import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/settings/app_settings.dart';

/// Les trois réglages de lisibilité proposés dès le premier lancement.
class DisplaySwitches extends ConsumerWidget {
  const DisplaySwitches({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final c = ref.read(settingsProvider.notifier);
    return Column(children: [
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Texte plus grand'), value: s.largeText, onChanged: (v) => c.update(s.copyWith(largeText: v))),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Réduire les animations'), value: s.reduceMotion, onChanged: (v) => c.update(s.copyWith(reduceMotion: v))),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Contraste élevé'), value: s.highContrast, onChanged: (v) => c.update(s.copyWith(highContrast: v))),
    ]);
  }
}
