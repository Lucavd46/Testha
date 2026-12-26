import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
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
import '../profile/needs_consent.dart';
import '../profile/profile_widgets.dart';

/// Étapes de l'onboarding. Mobilité, besoins et routines n'apparaissent qu'avec l'accord explicite.
/// Le confort d'affichage vient d'abord : on règle la taille du texte avant d'avoir à lire la suite.
enum _Step { comfort, city, consent, mobility, needs, routines, interests }

/// Onboarding personnalisé : chaque étape est facultative, aucune donnée médicale n'est demandée.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});
  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  int _step = 0;
  final _scroll = ScrollController();
  bool _saving = false;
  final _city = TextEditingController();
  Set<String> _mobility = {};
  Set<String> _transport = {};
  Set<String> _needs = {};
  bool _companion = false;
  List<Routine> _routines = [];
  Set<String> _interests = {};

  /// Version du texte acceptée, ou null sans accord.
  String? _consent;

  List<_Step> get _steps => [
        for (final s in _Step.values)
          if (_consent != null || !const {_Step.mobility, _Step.needs, _Step.routines}.contains(s)) s,
      ];

  @override
  void dispose() {
    _city.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Nouvelle étape : on repart du haut et le lecteur d'écran annonce où l'on est.
  void _goTo(int step) {
    setState(() => _step = step);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    SemanticsService.sendAnnouncement(View.of(context), 'Étape ${_step + 1} sur ${_steps.length}', TextDirection.ltr);
  }

  Future<void> _finish() async {
    setState(() => _saving = true);
    try {
      await ref.read(repositoryProvider).updateProfile({
        if (_city.text.trim().isNotEmpty) 'city': _city.text.trim(),
        if (_consent != null) ...{
          'needsConsent': _consent,
          'mobilityModes': _mobility.toList(),
          'transportPrefs': _transport.toList(),
          'sensitive': {'accessNeeds': _needs.toList(), 'needsCompanion': _companion, 'routines': _routines.map((r) => r.toJson()).toList()},
        },
        'interests': _interests.toList(),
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
    switch (_steps[_step]) {
      case _Step.city:
        return block('Où vivez-vous vos sorties ?', 'Pour vous proposer des lieux proches. Facultatif.', [
          TextField(controller: _city, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Ville', hintText: 'Paris, Lyon…')),
        ]);
      case _Step.consent:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          NeedsConsentForm(accepted: _consent, onChanged: (v) => setState(() => _consent = v)),
          const SizedBox(height: Space.m),
          Text('Facultatif : sans cocher la case, touchez Suivant pour continuer.', style: muted),
        ]);
      case _Step.mobility:
        return block('Comment vous déplacez-vous ?', 'Plusieurs choix possibles. Vous pourrez tout modifier plus tard.', [
          ChipSelector(options: mobilityLabels, selected: _mobility, onChanged: (v) => setState(() => _mobility = v)),
          const SizedBox(height: Space.l),
          Text('Transports préférés', style: t.titleMedium),
          const SizedBox(height: Space.s),
          ChipSelector(options: transportLabels, selected: _transport, onChanged: (v) => setState(() => _transport = v)),
        ]);
      case _Step.needs:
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
      case _Step.routines:
        return block('Vos routines', 'Aide humaine, soins, repos… Freedom Planner les respecte et ne les déplace jamais. Facultatif.', [
          RoutinesEditor(routines: _routines, onChanged: (v) => setState(() => _routines = v)),
        ]);
      case _Step.interests:
        return block('Vos envies', 'Pour des suggestions qui vous ressemblent.', [
          ChipSelector(options: interestLabels, selected: _interests, onChanged: (v) => setState(() => _interests = v)),
        ]);
      case _Step.comfort:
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
    final total = _steps.length;
    final last = _step == total - 1;
    // Retour du téléphone : étape précédente, jamais une sortie qui perdrait les réponses.
    return PopScope<Object?>(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _goTo(_step - 1);
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text('Étape ${_step + 1} sur $total'),
        actions: [TextButton(onPressed: _saving ? null : _finish, child: const Text('Passer'))],
      ),
      body: SafeArea(
        child: Column(children: [
          Semantics(
            label: 'Progression : étape ${_step + 1} sur $total',
            child: LinearProgressIndicator(value: (_step + 1) / total, minHeight: 6),
          ),
          Expanded(child: ListView(controller: _scroll, padding: const EdgeInsets.all(Space.l), children: [_body()])),
          Padding(
            padding: const EdgeInsets.all(Space.m),
            child: Row(children: [
              if (_step > 0)
                Expanded(child: OutlinedButton(onPressed: () => _goTo(_step - 1), child: const Text('Précédent'))),
              if (_step > 0) const SizedBox(width: Space.s),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _saving ? null : (last ? _finish : () => _goTo(_step + 1)),
                  child: Text(last ? 'C’est parti' : 'Suivant'),
                ),
              ),
            ]),
          ),
        ]),
      ),
      ),
    );
  }
}
