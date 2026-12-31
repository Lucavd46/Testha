import '../../seuil.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/onboarding_progress.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/display_switches.dart';
import '../profile/needs_consent.dart';
import '../profile/profile_widgets.dart';
import '../together/widgets.dart' show HorizonButton, HorizonPanel;

/// Étapes après l'inscription. Le confort d'affichage vient d'abord, sauf s'il a déjà été réglé dans la présentation.
/// Les besoins n'apparaissent qu'avec l'accord explicite.
enum _Step { comfort, consents, needs, outing, together }

const _wishes = ['Un restaurant demain à 20h', 'Cinéma vendredi soir', 'Un concert samedi soir avec mes amis'];

/// Premier lancement : tout est facultatif, « Passer » mène toujours à l'accueil.
///
/// Chaque étape est enregistrée sur le serveur en la quittant, pour reprendre au même endroit si l'application est fermée.
/// Le téléphone ne garde que le nom de l'étape (voir [OnboardingProgress]).
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});
  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  late final OnboardingProgress _progress = ref.read(onboardingProgressProvider);
  late final bool _comfort = !_progress.welcomeSeen;
  late _Step _step = _comfort ? _Step.comfort : _Step.consents;
  final _scroll = ScrollController();
  bool _saving = false;

  /// Dernier profil connu du serveur : seul ce qui en diffère est envoyé.
  AsyncValue<Profile> _saved = const AsyncValue.loading();
  final _city = TextEditingController();
  final _wish = TextEditingController();
  Set<String> _mobility = {}, _transport = {}, _needs = {}, _interests = {};
  bool _companion = false;
  bool _ai = false;

  /// Version du texte acceptée, ou null sans accord.
  String? _consent;

  List<_Step> get _steps => [
        for (final s in _Step.values)
          if ((s != _Step.comfort || _comfort) && (s != _Step.needs || _consent != null)) s,
      ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_saved.hasError) setState(() => _saved = const AsyncValue.loading());
    final repo = ref.read(repositoryProvider);
    try {
      final p = await repo.profile();
      final version = p.needsConsent ? (await repo.needsConsentText()).version : null;
      if (!mounted) return;
      setState(() {
        _saved = AsyncValue.data(p);
        _consent = version;
        _ai = p.aiExternalConsent;
        _city.text = p.city ?? '';
        _interests = p.interests.toSet();
        _fillNeeds(p);
        // Reprise : l'étape des besoins n'existe plus si l'accord a été retiré entre-temps.
        final asked = _Step.values.where((s) => s.name == _progress.step).firstOrNull;
        if (asked != null) _step = _steps.firstWhere((s) => s.index >= asked.index);
      });
    } catch (e, st) {
      if (mounted) setState(() => _saved = AsyncValue.error(e, st));
    }
  }

  void _fillNeeds(Profile? p) {
    _mobility = {...?p?.mobilityModes};
    _transport = {...?p?.transportPrefs};
    _needs = {...?p?.accessNeeds};
    _companion = p?.needsCompanion ?? false;
  }

  @override
  void dispose() {
    _city.dispose();
    _wish.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Ce que l'étape affichée change par rapport au serveur.
  Map<String, dynamic> _patch() {
    final p = _saved.value;
    if (p == null) return {};
    switch (_step) {
      case _Step.consents:
        return {if (_consent != null && !p.needsConsent) 'needsConsent': _consent, if (_ai != p.aiExternalConsent) 'aiExternalConsent': _ai};
      case _Step.needs:
        final before = p.accessNeeds.toSet();
        final sensitive = {
          if (!setEquals(_needs, before)) ...{
            'accessNeeds': _needs.toList(),
            // Un besoin ajouté est indispensable par défaut, comme dans Profil.
            if (p.essentialNeeds != null) 'essentialNeeds': {...p.essentialNeeds!.where(_needs.contains), ..._needs.difference(before)}.toList(),
          },
          if (_companion != p.needsCompanion) 'needsCompanion': _companion,
        };
        return {
          if (!setEquals(_mobility, p.mobilityModes.toSet())) 'mobilityModes': _mobility.toList(),
          if (!setEquals(_transport, p.transportPrefs.toSet())) 'transportPrefs': _transport.toList(),
          if (sensitive.isNotEmpty) 'sensitive': sensitive,
        };
      case _Step.outing:
        final city = _city.text.trim();
        return {if (city != (p.city ?? '')) 'city': city.isEmpty ? null : city, if (!setEquals(_interests, p.interests.toSet())) 'interests': _interests.toList()};
      case _Step.comfort || _Step.together:
        return {};
    }
  }

  /// Nouvelle étape : on repart du haut et le lecteur d'écran annonce où l'on est.
  void _goTo(_Step step) {
    setState(() => _step = step);
    // Accueil rouvert depuis le profil : rien à reprendre au prochain démarrage.
    if (ref.read(authProvider).needsOnboarding) _progress.save(step.name);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final steps = _steps;
    SemanticsService.sendAnnouncement(View.of(context), 'Étape ${steps.indexOf(step) + 1} sur ${steps.length}', TextDirection.ltr);
  }

  void _previous() => _goTo(_steps[_steps.indexOf(_step) - 1]);

  Future<void> _next() async {
    final patch = _patch();
    if (patch.isNotEmpty) {
      setState(() => _saving = true);
      try {
        final p = await ref.read(repositoryProvider).updateProfile(patch);
        if (mounted) _saved = AsyncValue.data(p);
      } catch (e) {
        if (mounted) showMessage(context, ApiException.from(e).message);
        return;
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    }
    if (!mounted) return;
    final wish = _step == _Step.outing ? _wish.text.trim() : '';
    _goTo(_steps[_steps.indexOf(_step) + 1]);
    if (wish.length < 3) return;
    // La sortie s'ouvre par-dessus : le retour ramène à la dernière étape.
    _wish.clear();
    context.push(Uri(path: '/planner', queryParameters: {'q': wish}).toString());
  }

  /// Fin ou « Passer » : on arrive toujours à l'accueil, même si le serveur ne répond pas.
  Future<void> _finish({String? then}) async {
    final router = GoRouter.of(context);
    final auth = ref.read(authProvider.notifier);
    setState(() => _saving = true);
    try {
      await ref.read(repositoryProvider).updateProfile({..._patch(), 'onboardingCompleted': true});
    } catch (e) {
      if (mounted) showMessage(context, 'Vos derniers choix n’ont pas été enregistrés. Vous pourrez les refaire dans Profil.');
    }
    if (!mounted) return;
    ref.invalidate(profileProvider);
    ref.invalidate(homeProvider);
    router.go('/home');
    if (then != null) router.push(then);
    await auth.onboardingDone();
  }

  Future<void> _setConsent(String? version) async {
    if (version != null || !(_saved.value?.needsConsent ?? false)) return setState(() => _consent = version);
    // Accord déjà enregistré : le décocher, c'est le retirer et effacer ce qu'il couvre.
    try {
      if (!await withdrawNeeds(context, ref)) return;
      final p = await ref.read(repositoryProvider).profile();
      if (!mounted) return;
      setState(() {
        _saved = AsyncValue.data(p);
        _consent = null;
        _fillNeeds(null);
      });
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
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
    Widget part(String title) => Padding(padding: const EdgeInsets.only(top: Space.l, bottom: Space.s), child: Semantics(header: true, child: Text(title, style: t.titleMedium)));
    switch (_step) {
      case _Step.comfort:
        return block('Votre confort d’utilisation', 'Ajustable à tout moment dans Profil > Affichage.', const [DisplaySwitches()]);
      case _Step.consents:
        return block('Vos accords', 'Deux choix séparés, tous les deux facultatifs. Sans rien cocher, touchez Suivant.', [
          GlassCard(child: NeedsConsentForm(accepted: _consent, onChanged: _setConsent)),
          const SizedBox(height: Space.m),
          GlassCard(
            padding: EdgeInsets.zero,
            child: SwitchListTile(
              key: const Key('ai-consent'),
              contentPadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
              title: const Text('Copilot : autoriser une IA externe'),
              subtitle: const Text(aiConsentText),
              value: _ai,
              onChanged: (v) => setState(() => _ai = v),
            ),
          ),
          const SizedBox(height: Space.m),
          Text('Vous pourrez changer d’avis dans Profil, puis Consentements.', style: muted),
        ]);
      case _Step.needs:
        return block('Ce qui compte pour vous', 'Tout est facultatif et modifiable. Jamais affiché sur un profil public.', [
          Semantics(header: true, child: Text('Comment vous déplacez-vous ?', style: t.titleMedium)),
          const SizedBox(height: Space.s),
          ChipSelector(options: mobilityLabels, selected: _mobility, onChanged: (v) => setState(() => _mobility = v)),
          part('Transports préférés'),
          ChipSelector(options: transportLabels, selected: _transport, onChanged: (v) => setState(() => _transport = v)),
          part('Ce qu’il vous faut dans un lieu'),
          ChipSelector(options: accessNeedLabels, selected: _needs, onChanged: (v) => setState(() => _needs = v)),
          const SizedBox(height: Space.m),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _companion,
            onChanged: (v) => setState(() => _companion = v),
            title: const Text('Je sors souvent avec un·e accompagnant·e'),
          ),
        ]);
      case _Step.outing:
        return block('Votre première sortie', 'Une envie suffit. Vous relirez le plan avant de décider.', [
          TextField(
            key: const Key('first-wish'),
            controller: _wish,
            textCapitalization: TextCapitalization.sentences,
            maxLines: null,
            maxLength: 200,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'De quoi avez-vous envie ?', helperText: 'Facultatif', helperMaxLines: 3),
          ),
          const SizedBox(height: Space.s),
          Wrap(spacing: Space.s, runSpacing: Space.s, children: [for (final w in _wishes) SuggestionChip(label: w, onTap: () => setState(() => _wish.text = w))]),
          part('Vos envies'),
          ChipSelector(options: interestLabels, selected: _interests, onChanged: (v) => setState(() => _interests = v)),
          part('Où sortez-vous ?'),
          TextField(controller: _city, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Ville', hintText: 'Nancy')),
        ]);
      case _Step.together:
        // Conserver l’étape enregistrée pour les inscriptions déjà commencées.
        if (ref.watch(seuilProvider)) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, child: Text('Votre première sortie', style: t.headlineSmall)),
            const SizedBox(height: Space.m),
            const Text('Dans Aujourd’hui, choisissez « Préparer une sortie ». Retrouvez ensuite vos plans dans Sorties.'),
            const SizedBox(height: Space.m),
            const Text('Un accès inconnu reste à vérifier auprès du lieu. Prévoyez aussi votre retour et une solution de repli.'),
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          HorizonPanel(
            builder: (context, ink) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Icon(Icons.groups_rounded, size: 44, color: ink),
              const SizedBox(height: Space.m),
              Semantics(header: true, child: Text('Sortir à plusieurs', style: t.headlineSmall?.copyWith(color: ink))),
              const SizedBox(height: Space.s),
              const Text('Avec Freedom Together : un groupe d’amis, un vote, une sortie.'),
              const SizedBox(height: Space.m),
              HorizonButton(icon: Icons.explore_rounded, label: 'Découvrir Together', onPressed: _saving ? null : () => _finish(then: '/together')),
            ]),
          ),
          const SizedBox(height: Space.m),
          Text('Aucun profil Together n’est créé pour vous. Vous décidez, maintenant ou plus tard, depuis l’accueil ou le profil.', style: muted),
        ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    final at = steps.indexOf(_step);
    final total = steps.length;
    final last = at == total - 1;
    final ready = _saved.hasValue && !_saving;
    // Retour du téléphone : étape précédente, jamais une sortie qui perdrait les réponses.
    return PopScope<Object?>(
      canPop: at == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _previous();
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text('Étape ${at + 1} sur $total'),
        actions: [TextButton(onPressed: _saving ? null : _finish, child: const Text('Passer'))],
      ),
      body: SafeArea(
        child: Column(children: [
          Semantics(
            label: 'Progression : étape ${at + 1} sur $total',
            child: LinearProgressIndicator(value: (at + 1) / total, minHeight: 6),
          ),
          Expanded(
            child: AsyncView<Profile>(
              value: _saved,
              onRetry: _load,
              builder: (_) => ListView(controller: _scroll, padding: const EdgeInsets.all(Space.l), children: [_body()]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(Space.m),
            child: HandRow(children: [
              // Une flèche : écrit en entier, « Précédent » se coupait en deux sur un téléphone étroit ou en texte agrandi.
              if (at > 0) IconButton.outlined(tooltip: 'Précédent', onPressed: _saving ? null : _previous, icon: const Icon(Icons.arrow_back_rounded)),
              if (at > 0) const SizedBox(width: Space.s),
              Expanded(
                child: FilledButton(
                  onPressed: !ready ? null : (last ? _finish : _next),
                  child: Text(last ? 'C’est parti' : (_step == _Step.outing && _wish.text.trim().length >= 3 ? 'Préparer ma sortie' : 'Suivant')),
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
