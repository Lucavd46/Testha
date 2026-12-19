import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../core/settings/app_settings.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/profile_widgets.dart';

/// Onboarding personnalisé : chaque étape est facultative, aucune donnée médicale n'est demandée.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});
  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  int _step = 0;
  bool _saving = false;
  final _city = TextEditingController();
  Set<String> _mobility = {};
  Set<String> _transport = {};
  Set<String> _needs = {};
  bool _companion = false;
  List<Routine> _routines = [];
  Set<String> _interests = {};

  static const _total = 6;

  Future<void> _finish() async {
    setState(() => _saving = true);
    try {
      await ref.read(repositoryProvider).updateProfile({
        if (_city.text.trim().isNotEmpty) 'city': _city.text.trim(),
        'mobilityModes': _mobility.toList(),
        'transportPrefs': _transport.toList(),
        'interests': _interests.toList(),
        'sensitive': {'accessNeeds': _needs.toList(), 'needsCompanion': _companion, 'routines': _routines.map((r) => r.toJson()).toList()},
        'onboardingCompleted': true,
      });
      if (mounted) context.go('/home');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _body() {
    final t = Theme.of(context).textTheme;
    final muted = TextStyle(color: context.palette.muted);
    Widget block(String title, String sub, List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text(title, style: t.headlineSmall)),
          const SizedBox(height: Space.xs),
          Text(sub, style: muted),
          const SizedBox(height: Space.l),
          ...children,
        ]);
    switch (_step) {
      case 0:
        return block('Où vivez-vous vos sorties ?', 'Pour vous proposer des lieux proches. Facultatif.', [
          TextField(controller: _city, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Ville (ex. Paris, Lyon)')),
        ]);
      case 1:
        return block('Comment vous déplacez-vous ?', 'Plusieurs choix possibles. Vous pourrez tout modifier plus tard.', [
          ChipSelector(options: mobilityLabels, selected: _mobility, onChanged: (v) => setState(() => _mobility = v)),
          const SizedBox(height: Space.l),
          Text('Transports préférés', style: t.titleMedium),
          const SizedBox(height: Space.s),
          ChipSelector(options: transportLabels, selected: _transport, onChanged: (v) => setState(() => _transport = v)),
        ]);
      case 2:
        return block('Ce qui compte pour vous dans un lieu', 'Ces informations restent privées et chiffrées. Elles ne sont jamais affichées sur un profil public.', [
          ChipSelector(options: accessNeedLabels, selected: _needs, onChanged: (v) => setState(() => _needs = v)),
          const SizedBox(height: Space.m),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _companion,
            onChanged: (v) => setState(() => _companion = v),
            title: const Text('Je sors souvent avec un·e accompagnant·e'),
          ),
        ]);
      case 3:
        return block('Vos routines', 'Aide humaine, soins, repos… Freedom Planner les respecte et ne les déplace jamais. Facultatif.', [
          RoutinesEditor(routines: _routines, onChanged: (v) => setState(() => _routines = v)),
        ]);
      case 4:
        return block('Vos envies', 'Pour des suggestions qui vous ressemblent.', [
          ChipSelector(options: interestLabels, selected: _interests, onChanged: (v) => setState(() => _interests = v)),
        ]);
      default:
        final s = ref.watch(settingsProvider);
        final c = ref.read(settingsProvider.notifier);
        return block('Votre confort d’utilisation', 'Ajustable à tout moment dans Profil > Affichage.', [
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Texte plus grand'), value: s.largeText, onChanged: (v) => c.update(s.copyWith(largeText: v))),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Réduire les animations'), value: s.reduceMotion, onChanged: (v) => c.update(s.copyWith(reduceMotion: v))),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Contraste élevé'), value: s.highContrast, onChanged: (v) => c.update(s.copyWith(highContrast: v))),
        ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = _step == _total - 1;
    return Scaffold(
      appBar: AppBar(
        title: Text('Étape ${_step + 1} sur $_total'),
        actions: [TextButton(onPressed: _saving ? null : _finish, child: const Text('Passer'))],
      ),
      body: SafeArea(
        child: Column(children: [
          Semantics(
            label: 'Progression : étape ${_step + 1} sur $_total',
            child: LinearProgressIndicator(value: (_step + 1) / _total, minHeight: 6),
          ),
          Expanded(child: ListView(padding: const EdgeInsets.all(Space.l), children: [_body()])),
          Padding(
            padding: const EdgeInsets.all(Space.m),
            child: Row(children: [
              if (_step > 0)
                Expanded(child: OutlinedButton(onPressed: () => setState(() => _step--), child: const Text('Précédent'))),
              if (_step > 0) const SizedBox(width: Space.s),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _saving ? null : (last ? _finish : () => setState(() => _step++)),
                  child: Text(last ? 'C’est parti' : 'Suivant'),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
