import '../../design/day_picker.dart';
import '../../seuil.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/export/export_file.dart';
import '../../core/launch/app_info.dart';
import '../../core/settings/app_settings.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../home/demo_mode_card.dart';
import 'profile_widgets.dart';
import 'needs_consent.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final beta = ref.watch(seuilProvider);
    final profile = ref.watch(profileProvider);
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('Profil')),
      body: AsyncView<Profile>(
        value: profile,
        onRetry: () => ref.invalidate(profileProvider),
        builder: (pr) => ListView(
          padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl),
          children: [
            if (ref.watch(settingsProvider).demo) const Padding(padding: EdgeInsets.only(bottom: Space.s), child: DemoModeCard()),
            GlassCard(
              child: Row(children: [
                ExcludeSemantics(child: CircleAvatar(
                  radius: 30,
                  backgroundColor: p.primary,
                  foregroundColor: p.onPrimary,
                  child: Text(pr.displayName.isNotEmpty ? pr.displayName[0].toUpperCase() : '?', textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                )),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(pr.displayName, style: Theme.of(context).textTheme.titleLarge),
                    Text([if (pr.city != null) pr.city!, ...pr.interests.map((i) => interestLabels[i] ?? i)].join(' · '), style: TextStyle(color: p.muted)),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: Space.s),
            Text('Vos besoins et routines sont privés et chiffrés. Ils ne s’affichent jamais publiquement.', style: TextStyle(color: p.muted)),
            const SectionHeader('Mon profil'),
            _NavGroup([
              _NavTile(icon: Icons.accessibility_new_rounded, title: 'Besoins, déplacements et routines', subtitle: '${plural(pr.accessNeeds.length, 'besoin')}, ${plural(pr.routines.length, 'routine')}', to: '/profile/needs'),
              _NavTile(
                icon: Icons.directions_bus_rounded,
                title: 'Déplacements',
                subtitle: pr.returnBy == null ? 'Arrêt de domicile, marche, heure de retour' : 'Retour avant ${pr.returnBy}',
                to: '/profile/mobility',
              ),
              const _NavTile(icon: Icons.accessible_forward_rounded, title: 'Mes équipements', subtitle: 'Fauteuil, dimensions, prestataire, panne', to: '/equipment'),
              _NavTile(icon: Icons.favorite_rounded, title: 'Mes favoris', subtitle: 'Lieux et sorties', to: '/favorites'),
              const _NavTile(icon: Icons.badge_rounded, title: 'Freedom Pass', subtitle: 'Ma carte de besoins, QR code temporaire', to: '/pass'),
              if (!beta) const _NavTile(icon: Icons.people_outline_rounded, title: 'Freedom Together', subtitle: 'Rencontres, amis et invitations', to: '/together'),
            ]),
            if (!beta) ...[
            const SectionHeader('Organisation'),
            _NavGroup([
              const _NavTile(icon: Icons.folder_shared_rounded, title: 'Mes démarches', subtitle: 'MDPH, AAH, PCH, RQTH, CMI : pièces, délais, courriers', to: '/admin'),
              const _NavTile(icon: Icons.home_work_rounded, title: 'Mes logements', subtitle: 'Annonces, visites, comparaison', to: '/homes'),
              const _NavTile(icon: Icons.repeat_rounded, title: 'Routines', subtitle: 'Soins, aides, routines récurrentes', to: '/life/routines'),
              const _NavTile(icon: Icons.handshake_rounded, title: 'Aides et accompagnateurs', subtitle: 'Disponibilités déclarées, absences', to: '/life/helpers'),
              const _NavTile(icon: Icons.notifications_rounded, title: 'Horaires et rappels', subtitle: 'Heures choisies, pauses, notifications', to: '/life/settings'),
            ]),
            ],
            const SectionHeader('Application'),
            _NavGroup([
              const _NavTile(icon: Icons.text_fields_rounded, title: 'Affichage et accessibilité', subtitle: 'Thème, taille du texte, animations, contraste, mode autonomie', to: '/profile/display'),
              _NavTile(icon: Icons.public_rounded, title: 'Fuseau horaire', subtitle: pr.timeZone, to: '/profile/region'),
              const _NavTile(icon: Icons.verified_user_rounded, title: 'Consentements', subtitle: 'Besoins, IA externe, voix, historique', to: '/profile/consents'),
              const _NavTile(icon: Icons.tune_rounded, title: 'Réglages du Copilot', subtitle: 'Modules autorisés et mémoire', to: '/assistant/settings'),
              const _NavTile(icon: Icons.devices_rounded, title: 'Sessions et appareils', to: '/profile/sessions'),
              if (!ref.watch(settingsProvider).demo) const _NavTile(icon: Icons.password_rounded, title: 'Mot de passe', to: '/profile/password'),
              const _NavTile(icon: Icons.shield_rounded, title: 'Confidentialité et données', subtitle: 'Exporter, effacer, supprimer le compte', to: '/profile/privacy'),
              const _NavTile(icon: Icons.description_rounded, title: 'Vos données', subtitle: 'Ce que l’application utilise, et vos droits', to: '/your-data'),
              const _NavTile(icon: Icons.copyright_rounded, title: 'Mentions et licences', to: '/profile/legal'),
            ]),
            const SectionHeader('Bêta'),
            const _NavGroup([_NavTile(icon: Icons.feedback_rounded, title: 'Donner mon avis', subtitle: 'Problème, idée, obstacle d’accessibilité', to: '/beta/feedback')]),
            if (pr.isModerator) ...[
              const SectionHeader('Équipe'),
              const _NavGroup([
                _NavTile(icon: Icons.gavel_rounded, title: 'Modération', subtitle: 'Together, lieux et trajets', to: '/moderation'),
                _NavTile(icon: Icons.inbox_rounded, title: 'Retours de la bêta', subtitle: 'Lire et suivre, sans le nom des auteurs', to: '/beta/inbox'),
              ]),
            ],
            const SizedBox(height: Space.l),
            OutlinedButton.icon(
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Se déconnecter'),
              onPressed: () async {
                // Se reconnecter oblige à retaper e-mail et mot de passe : un appui involontaire ne doit pas suffire.
                final ok = ref.read(settingsProvider).demo ||
                    await confirmAction(context,
                        title: 'Se déconnecter ?', body: 'Il faudra retaper votre e-mail et votre mot de passe. Les rappels de ce téléphone seront arrêtés, et les copies gardées ici (pièces de vos démarches, dossiers de voyage) seront effacées.', action: 'Se déconnecter', cancel: 'Rester', danger: false);
                if (ok) await ref.read(authProvider.notifier).logout();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String to;
  const _NavTile({required this.icon, required this.title, this.subtitle, required this.to});
  @override
  Widget build(BuildContext context) => ListTile(
        minTileHeight: context.u.primaryTap + 8,
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 4),
        leading: Icon(icon, color: context.palette.primary),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle!, style: TextStyle(color: context.palette.muted)),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.push(to),
      );
}

/// Une carte par rubrique plutôt qu'une carte par ligne : la page se lit par groupes et défile moins.
class _NavGroup extends StatelessWidget {
  final List<_NavTile> tiles;
  const _NavGroup(this.tiles);
  @override
  Widget build(BuildContext context) => GlassCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (final (i, t) in tiles.indexed) ...[if (i > 0) const Divider(height: 1, indent: 56, endIndent: Space.m), t],
        ]),
      );
}

class NeedsEditorScreen extends ConsumerStatefulWidget {
  const NeedsEditorScreen({super.key});
  @override
  ConsumerState<NeedsEditorScreen> createState() => _NeedsEditorScreenState();
}

class _NeedsEditorScreenState extends ConsumerState<NeedsEditorScreen> {
  Profile? _loaded;
  final _city = TextEditingController();
  final _door = TextEditingController();
  final _step = TextEditingController();
  final _prep = TextEditingController();
  final _companionNotes = TextEditingController();
  Set<String> _mobility = {}, _transport = {}, _needs = {}, _interests = {};
  /// Besoins indispensables (sous-ensemble de _needs). Un besoin indispensable non satisfait rend un lieu incompatible.
  Set<String> _essential = {};
  bool _companion = false;
  List<Routine> _routines = [];
  bool _saving = false;

  void _init(Profile p) {
    if (_loaded != null) return;
    _loaded = p;
    _city.text = p.city ?? '';
    _door.text = p.minDoorWidthCm?.toString() ?? '';
    _step.text = p.maxStepCm?.toString() ?? '';
    _prep.text = p.prepTimeMinutes?.toString() ?? '';
    _companionNotes.text = p.companionNotes ?? '';
    _mobility = p.mobilityModes.toSet();
    _transport = p.transportPrefs.toSet();
    _needs = p.accessNeeds.toSet();
    _essential = (p.essentialNeeds ?? p.accessNeeds).toSet();
    _interests = p.interests.toSet();
    _companion = p.needsCompanion;
    _routines = [...p.routines];
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final patch = <String, dynamic>{
        'city': _city.text.trim().isEmpty ? null : _city.text.trim(),
        'mobilityModes': _mobility.toList(),
        'transportPrefs': _transport.toList(),
        'interests': _interests.toList(),
        'onboardingCompleted': true,
        'sensitive': {
          'accessNeeds': _needs.toList(),
          'essentialNeeds': _essential.where(_needs.contains).toList(),
          'minDoorWidthCm': int.tryParse(_door.text.trim()),
          'maxStepCm': int.tryParse(_step.text.trim()),
          'prepTimeMinutes': int.tryParse(_prep.text.trim()),
          'needsCompanion': _companion,
          'companionNotes': _companionNotes.text.trim().isEmpty ? null : _companionNotes.text.trim(),
          'routines': _routines.map((r) => r.toJson()).toList(),
        },
      };
      if (writesNeeds(patch) && !await ensureNeedsConsent(context, ref)) {
        if (mounted) showMessage(context, 'Rien n’a été enregistré : votre accord est nécessaire pour vos besoins et vos routines.');
        return;
      }
      await ref.read(repositoryProvider).updateProfile(patch);
      ref.invalidate(profileProvider);
      ref.invalidate(homeProvider);
      if (mounted) {
        showMessage(context, 'Profil enregistré');
        context.pop();
      }
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(profileProvider);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Besoins et routines')),
      bottomNavigationBar: SafeArea(
        child: Padding(padding: const EdgeInsets.all(Space.m), child: FilledButton(onPressed: _saving || !profile.hasValue ? null : _save, child: const Text('Enregistrer'))),
      ),
      body: AsyncView<Profile>(
        value: profile,
        onRetry: () => ref.invalidate(profileProvider),
        builder: (p) {
          _init(p);
          return UnsavedGuard(
            value: () => '${_city.text}|${_door.text}|${_step.text}|${_prep.text}|${_companionNotes.text}|$_mobility|$_transport|$_needs|$_essential|$_interests|$_companion|${_routines.map((r) => r.toJson()).toList()}',
            child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
            Text('Chaque information est facultative, modifiable et supprimable. Aucun diagnostic n’est demandé.', style: TextStyle(color: context.palette.muted)),
            const SizedBox(height: Space.m),
            TextField(controller: _city, decoration: const InputDecoration(labelText: 'Ville')),
            const SectionHeader('Déplacements'),
            ChipSelector(options: mobilityLabels, selected: _mobility, onChanged: (v) => setState(() => _mobility = v)),
            const SizedBox(height: Space.m),
            Text('Transports préférés', style: t.titleMedium),
            const SizedBox(height: Space.s),
            ChipSelector(options: transportLabels, selected: _transport, onChanged: (v) => setState(() => _transport = v)),
            const SectionHeader('Besoins d’accessibilité'),
            ChipSelector(
              options: accessNeedLabels,
              selected: _needs,
              onChanged: (v) => setState(() {
                // Un besoin nouvellement ajouté est indispensable par défaut (prudence).
                _essential = {..._essential.where(v.contains), ...v.difference(_needs)};
                _needs = v;
              }),
            ),
            if (_needs.isNotEmpty) ...[
              const SizedBox(height: Space.m),
              Semantics(header: true, child: Text('Lesquels sont indispensables ?', style: t.titleMedium)),
              Text('Un besoin indispensable non satisfait rend un lieu incompatible, quels que soient ses autres points. Les autres besoins comptent dans le score sans l’exclure.',
                  style: TextStyle(color: context.palette.muted)),
              for (final n in accessNeedLabels.keys.where(_needs.contains))
                CheckboxListTile(
                  key: Key('essential-$n'),
                  contentPadding: EdgeInsets.zero,
                  value: _essential.contains(n),
                  onChanged: (v) => setState(() => v == true ? _essential.add(n) : _essential.remove(n)),
                  title: Text(accessNeedLabels[n]!),
                  subtitle: Text(_essential.contains(n) ? 'Indispensable' : 'Secondaire'),
                ),
            ],
            const SizedBox(height: Space.m),
            TextField(controller: _door, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: const InputDecoration(labelText: 'Porte min. (cm)', helperText: 'Facultatif. Largeur de passage qu’il vous faut.')),
            const SizedBox(height: Space.m),
            TextField(controller: _step, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: const InputDecoration(labelText: 'Marche max. (cm)', helperText: 'Facultatif. 0 : aucune marche ni seuil.')),
            const SizedBox(height: Space.m),
            TextField(controller: _prep, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: const InputDecoration(labelText: 'Préparation (min)', helperText: 'Temps qu’il vous faut avant une sortie.')),
            const SectionHeader('Accompagnement'),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _companion, onChanged: (v) => setState(() => _companion = v), title: const Text('Je sors souvent avec un·e accompagnant·e')),
            TextField(controller: _companionNotes, maxLines: 2, decoration: const InputDecoration(labelText: 'Précisions', helperText: 'Facultatif')),
            const SectionHeader('Routines'),
            RoutinesEditor(routines: _routines, onChanged: (v) => setState(() => _routines = v)),
            const SectionHeader('Centres d’intérêt'),
            ChipSelector(options: interestLabels, selected: _interests, onChanged: (v) => setState(() => _interests = v)),
          ]));
        },
      ),
    );
  }
}

class DisplaySettingsScreen extends ConsumerWidget {
  const DisplaySettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final c = ref.read(settingsProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Affichage et accessibilité')),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
        const SectionHeader('Thème'),
        if (ref.watch(seuilProvider)) const DisplayChoices() else SegmentChoice<String>(
          options: const [('system', 'Système'), ('light', 'Clair'), ('dark', 'Sombre')],
          selected: s.theme,
          onChanged: (v) => c.update(s.copyWith(theme: v)),
        ),
        const SectionHeader('Motricité'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.touch_app_rounded, color: context.palette.primary),
          title: const Text('Mode autonomie maximale'),
          subtitle: Text(s.autonomy ? 'Activé · zones tactiles de ${s.minTap.round()} dp' : 'Grandes zones tactiles, raccourcis, commande vocale'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/profile/autonomy'),
        ),
        const SectionHeader('Écran d’accueil du téléphone'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.widgets_rounded, color: context.palette.primary),
          title: const Text('Prochaine étape'),
          subtitle: const Text('L’heure de ce qui vient ensuite, sans ouvrir l’application'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/profile/widget'),
        ),
        const SectionHeader('Lisibilité'),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Texte plus grand'), subtitle: const Text('S’ajoute au réglage de taille du système'), value: s.largeText, onChanged: (v) => c.update(s.copyWith(largeText: v))),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Contraste élevé'), subtitle: const Text('Fonds unis, sans effet de transparence'), value: s.highContrast, onChanged: (v) => c.update(s.copyWith(highContrast: v))),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Réduire les animations'), value: s.reduceMotion, onChanged: (v) => c.update(s.copyWith(reduceMotion: v))),
        const SectionHeader('Explorer'),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Ouvrir Explorer sur la carte'), subtitle: const Text('Sinon, la liste s’affiche en premier'), value: s.exploreMapFirst, onChanged: (v) => c.update(s.copyWith(exploreMapFirst: v))),
        const SizedBox(height: Space.m),
        Text('L’ordre des sections de l’accueil se règle depuis l’accueil (bouton Personnaliser). '
            'SEUIL fonctionne avec TalkBack, VoiceOver, Voice Access, Contrôle vocal, les contacteurs et un clavier.',
            style: TextStyle(color: context.palette.muted)),
      ]),
    );
  }
}

class PrivacyScreen extends ConsumerStatefulWidget {
  const PrivacyScreen({super.key});
  @override
  ConsumerState<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends ConsumerState<PrivacyScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Copie d'un export précédent laissée par Android : la personne l'a déjà envoyée ou enregistrée.
    unawaited(clearSharedCopies());
  }

  Future<void> _export() async {
    if (_busy) return;
    if (!await _confirm('Exporter vos données ?', 'Le fichier contient tout votre compte, y compris vos besoins et vos messages. Choisissez un endroit sûr, comme vos fichiers.', 'Continuer') || !mounted) return;
    setState(() => _busy = true);
    try {
      final data = await ref.read(repositoryProvider).exportData();
      await shareTextFile(ref.read(fileSharerProvider), name: 'unlimited-mes-donnees.json', mimeType: 'application/json', text: const JsonEncoder.withIndent('  ').convert(data));
    } on FileSystemException {
      if (mounted) showMessage(context, 'Le fichier n’a pas pu être préparé. Vérifiez la place libre sur votre téléphone.');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final repo = ref.read(repositoryProvider);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Confidentialité et données')),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
        GlassCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Nos engagements', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: Space.s),
            const Text('• Collecte minimale, aucune donnée de diagnostic.\n'
                '• Besoins et routines chiffrés sur nos serveurs.\n'
                '• Jamais de publicité ciblée à partir de vos informations.\n'
                '• Rien n’est partagé sans votre accord.'),
          ]),
        ),
        const SectionHeader('Vos droits'),
        OutlinedButton.icon(
          icon: const Icon(Icons.download_rounded),
          label: const Text('Exporter mes données (JSON)'),
          onPressed: _busy ? null : _export,
        ),
        Text('Dans un fichier à enregistrer ou à envoyer.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(
          icon: const Icon(Icons.cleaning_services_rounded),
          label: const Text('Effacer mes besoins, soins et démarches'),
          onPressed: _busy
              ? null
              : () async {
                  if (!await _confirm('Effacer vos besoins, soins et démarches ?', 'Seront effacés : vos besoins, vos moyens et préférences de déplacement, votre temps de préparation, vos routines du profil, votre Freedom Pass, vos soins et aides du planning et vos démarches. Votre accord est retiré. Votre compte et le reste de votre planning sont gardés.', 'Effacer')) return;
                  try {
                    await repo.clearSensitive();
                    await needsErased(ref);
                    if (context.mounted) showMessage(context, 'Informations effacées');
                  } catch (e) {
                    if (context.mounted) showMessage(context, ApiException.from(e).message);
                  }
                },
        ),
        const SectionHeader('Zone sensible'),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(side: BorderSide(color: p.danger)),
          icon: Icon(Icons.delete_forever_rounded, color: p.danger),
          label: Text('Supprimer mon compte', style: TextStyle(color: p.danger)),
          onPressed: _busy
              ? null
              : () async {
                  final c = TextEditingController();
                  final pwd = await showDialog<String>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Supprimer définitivement le compte ?'),
                      content: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Text('Toutes vos données seront supprimées. Cette action est irréversible.'),
                        const SizedBox(height: Space.m),
                        TextField(controller: c, obscureText: true, decoration: const InputDecoration(labelText: 'Mot de passe')),
                      ]),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
                        FilledButton(style: FilledButton.styleFrom(backgroundColor: p.danger), onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Supprimer')),
                      ],
                    ),
                  );
                  if (pwd == null || pwd.isEmpty) return;
                  try {
                    await repo.deleteAccount(pwd);
                    await ref.read(authProvider.notifier).forget();
                  } catch (e) {
                    if (context.mounted) showMessage(context, ApiException.from(e).message);
                  }
                },
        ),
      ]),
    );
  }
}

class FavoritesScreen extends ConsumerWidget {
  const FavoritesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favs = ref.watch(favoritesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Mes favoris')),
      body: AsyncView<List<PlaceSummary>>(
        value: favs,
        onRetry: () => ref.invalidate(favoritesProvider),
        builder: (items) => items.isEmpty
            ? EmptyState(
                icon: Icons.favorite_border_rounded,
                title: 'Pas encore de favoris',
                body: 'Ajoutez des lieux depuis leur fiche pour les retrouver ici.',
                action: FilledButton(onPressed: () => context.go('/explore'), child: const Text('Explorer')),
              )
            : ListView.separated(
                padding: const EdgeInsets.all(Space.m),
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(height: Space.s),
                itemBuilder: (_, i) => PlaceCard(place: items[i], onTap: () => context.push('/places/${items[i].id}')),
              ),
      ),
    );
  }
}
