import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart';
import '../life/share_schedule_screen.dart' show ShareTile, copiesRemain, showRevoked;
import 'pass_labels.dart';
import '../profile/needs_consent.dart';

/// Freedom Pass : ma carte de besoins, consultable hors ligne, partageable par QR code temporaire.
class PassScreen extends ConsumerWidget {
  const PassScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(passProvider);
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('Freedom Pass')),
      body: AsyncView<PassData>(
        value: data,
        onRetry: () => ref.invalidate(passProvider),
        builder: (pass) {
          final sections = renderPassLocally(pass.content);
          return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            Text('Une carte pour expliquer vos besoins (personnel d’un lieu, chauffeur, accompagnant). Vous choisissez chaque mot et ce que vous montrez. Aucune information médicale n’est demandée ni partagée automatiquement.',
                style: TextStyle(color: p.muted)),
            const SizedBox(height: Space.m),
            if (sections.isEmpty)
              EmptyState(
                icon: Icons.badge_rounded,
                title: 'Votre carte est vide',
                body: 'Indiquez seulement ce qui vous aide à être bien accueilli·e.',
                action: FilledButton.icon(icon: const Icon(Icons.edit_rounded), label: const Text('Créer ma carte'), onPressed: () => context.push('/pass/edit')),
              )
            else ...[
              PassCardView(sections: sections),
              const SizedBox(height: Space.m),
              FilledButton.icon(icon: const Icon(Icons.qr_code_2_rounded), label: const Text('Partager par QR code'), onPressed: () => context.push('/pass/share')),
              const SizedBox(height: Space.s),
              OutlinedButton.icon(
                icon: const Icon(Icons.fullscreen_rounded),
                label: const Text('Montrer en grand (sans réseau)'),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => PassFullScreen(sections: sections))),
              ),
              const SizedBox(height: Space.s),
              OutlinedButton.icon(icon: const Icon(Icons.edit_rounded), label: const Text('Modifier ma carte'), onPressed: () => context.push('/pass/edit')),
              const SectionHeader('QR codes partagés'),
              const _PassShares(),
            ],
          ]);
        },
      ),
    );
  }
}

class _PassShares extends ConsumerWidget {
  const _PassShares();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shares = ref.watch(passSharesProvider);
    return shares.when(
      loading: () => const LinearProgressIndicator(),
      error: (e, _) => Text(ApiException.from(e).message),
      data: (items) => Column(children: [
        if (items.isEmpty) Text('Aucun partage pour l’instant.', style: TextStyle(color: context.palette.muted)),
        for (final s in items.take(10))
          ShareTile(
            share: s,
            title: s.label ?? 'QR code (${((s.scope['sections'] as List?) ?? const []).map((k) => passSectionTitles[k]?.split(' :').first ?? k).join(', ')})',
            onRevoke: () async {
              await ref.read(repositoryProvider).revokePassShare(s.id);
              ref.invalidate(passSharesProvider);
              if (context.mounted) await showRevoked(context);
            },
          ),
      ]),
    );
  }
}

class PassCardView extends StatelessWidget {
  final List<PassSection> sections;
  final bool large;
  const PassCardView({super.key, required this.sections, this.large = false});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    return GlassCard(
      tint: p.primary.withValues(alpha: 0.06),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.badge_rounded, color: p.primary, size: large ? 36 : 28),
          const SizedBox(width: Space.s),
          Expanded(child: Semantics(header: true, child: Text('Freedom Pass', style: (large ? t.headlineMedium : t.titleLarge)?.copyWith(color: p.primary, fontWeight: FontWeight.w800)))),
        ]),
        for (final s in sections) ...[
          const SizedBox(height: Space.m),
          Semantics(header: true, child: Text(s.title, style: large ? t.titleLarge : t.titleMedium)),
          for (final l in s.lines) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $l', style: large ? t.titleMedium : t.bodyLarge)),
        ],
      ]),
    );
  }
}

/// Affichage plein écran, très lisible, pour tendre son téléphone à quelqu'un (fonctionne hors ligne).
class PassFullScreen extends StatelessWidget {
  final List<PassSection> sections;
  const PassFullScreen({super.key, required this.sections});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Ma carte')),
        body: SafeArea(child: ListView(padding: const EdgeInsets.all(Space.m), children: [PassCardView(sections: sections, large: true)])),
      );
}

/// Édition de la carte : choix guidés et textes libres courts ; suggestions du profil à accepter explicitement.
class PassEditorScreen extends ConsumerStatefulWidget {
  const PassEditorScreen({super.key});
  @override
  ConsumerState<PassEditorScreen> createState() => _PassEditorScreenState();
}

class _PassEditorScreenState extends ConsumerState<PassEditorScreen> {
  PassContent? _c;
  final _first = TextEditingController();
  final _mob = TextEditingController();
  final _acc = TextEditingController();
  final _sup = TextEditingController();
  final _com = TextEditingController();
  final _lang = TextEditingController();
  List<PassWarning> _warnings = const [];
  int _saves = 0;
  bool _busy = false;
  String? _error;

  void _load(PassData d) {
    _c = d.content;
    _first.text = _c!.firstName ?? '';
    _mob.text = _c!.mobilityDetails ?? '';
    _acc.text = _c!.accessDetails ?? '';
    _sup.text = _c!.supportDetails ?? '';
    _com.text = _c!.commDetails ?? '';
    _lang.text = _c!.languages.join(', ');
    _warnings = d.warnings;
  }

  Future<void> _suggest() async {
    final Map<String, dynamic> s;
    try {
      s = await ref.read(repositoryProvider).passSuggestions();
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
      return;
    }
    if (!mounted) return;
    final modes = ((s['mobility'] as Map?)?['modes'] as List? ?? const []).cast<String>();
    final needs = ((s['access'] as Map?)?['needs'] as List? ?? const []).cast<String>();
    final support = ((s['support'] as Map?)?['needs'] as List? ?? const []).cast<String>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reprendre depuis mon profil ?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Ces éléments seront ajoutés à votre carte. Vous pourrez les retirer avant d’enregistrer.'),
            const SizedBox(height: Space.s),
            for (final m in modes) Text('• ${passMobility[m] ?? m}'),
            for (final n in needs) Text('• ${passAccess[n] ?? n}'),
            for (final n in support) Text('• ${passSupport[n] ?? n}'),
            if (modes.isEmpty && needs.isEmpty && support.isEmpty) const Text('Votre profil ne contient rien à reprendre.'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non merci')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ajouter')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _c!.mobilityModes = {..._c!.mobilityModes, ...modes}.toList();
      _c!.accessNeeds = {..._c!.accessNeeds, ...needs}.toList();
      _c!.supportNeeds = {..._c!.supportNeeds, ...support}.toList();
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    final c = _c!
      ..firstName = _first.text
      ..mobilityDetails = _mob.text
      ..accessDetails = _acc.text
      ..supportDetails = _sup.text
      ..commDetails = _com.text
      ..languages = _lang.text.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).take(5).toList();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await ensureNeedsConsent(context, ref)) {
        if (mounted) setState(() => _error = 'Rien n’a été enregistré : votre accord est nécessaire pour créer un Freedom Pass.');
        return;
      }
      final r = await ref.read(repositoryProvider).savePass(c);
      if (!mounted) return;
      ref.invalidate(passProvider);
      setState(() => (_warnings = r.warnings, _saves++));
      if (r.warnings.isEmpty) {
        Navigator.pop(context);
      } else {
        showMessage(context, 'Enregistré. Un texte semble contenir une information sensible : relisez-le.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _chips(Map<String, String> labels, List<String> selected, void Function(List<String>) set) => Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
        for (final e in labels.entries)
          FilterChip(
            label: Text(e.value),
            selected: selected.contains(e.key),
            labelStyle: TextStyle(color: selected.contains(e.key) ? context.palette.onPrimary : context.palette.onSurface),
            onSelected: (on) => setState(() => set(on ? [...selected, e.key] : selected.where((x) => x != e.key).toList())),
          ),
      ]);

  Widget _warn(String section) {
    final w = _warnings.where((x) => x.section == section).toList();
    if (w.isEmpty) return const SizedBox.shrink();
    final cats = w.expand((x) => x.categories).toSet().map((c) => sensitiveCategoryLabels[c] ?? c).join(', ');
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('Ce texte ressemble à une information sensible ($cats). Il ne sera partagé qu’après votre confirmation explicite.', style: TextStyle(color: context.palette.danger)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(passProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Modifier ma carte')),
      body: AsyncView<PassData>(
        value: data,
        onRetry: () => ref.invalidate(passProvider),
        builder: (d) {
          if (_c == null) _load(d);
          final c = _c!;
          final hint = TextStyle(color: context.palette.muted);
          return UnsavedGuard(
            key: ValueKey(_saves),
            value: () => '${_first.text}|${_mob.text}|${_acc.text}|${_sup.text}|${_com.text}|${_lang.text}|${c.mobilityModes}|${c.accessNeeds}|${c.supportNeeds}|${c.commPrefs}|${c.practical}',
            child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            Text('Pas de diagnostic ni de traitement : décrivez ce dont vous avez besoin, pas pourquoi.', style: hint),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(icon: const Icon(Icons.person_search_rounded), label: const Text('Reprendre des éléments de mon profil'), onPressed: _suggest),
            const SectionHeader('Prénom'),
            TextField(controller: _first, decoration: const InputDecoration(labelText: 'Prénom affiché', helperText: 'Facultatif')),
            _warn('identity'),
            const SectionHeader('Mobilité'),
            _chips(passMobility, c.mobilityModes, (v) => c.mobilityModes = v),
            TextField(controller: _mob, maxLength: 300, decoration: const InputDecoration(labelText: 'Votre mobilité', helperText: 'Facultatif. Par exemple, la largeur du fauteuil.')),
            _warn('mobility'),
            const SectionHeader('Accessibilité des lieux'),
            _chips(passAccess, c.accessNeeds, (v) => c.accessNeeds = v),
            TextField(controller: _acc, maxLength: 300, decoration: const InputDecoration(labelText: 'Les lieux', helperText: 'Facultatif. Une précision à ajouter.')),
            _warn('access'),
            const SectionHeader('Accompagnement'),
            _chips(passSupport, c.supportNeeds, (v) => c.supportNeeds = v),
            TextField(controller: _sup, maxLength: 300, decoration: const InputDecoration(labelText: 'Votre aide', helperText: 'Facultatif. Une précision sur l’accompagnement.')),
            _warn('support'),
            const SectionHeader('Communication'),
            _chips(passComm, c.commPrefs, (v) => c.commPrefs = v),
            TextField(controller: _lang, decoration: const InputDecoration(labelText: 'Langues', helperText: 'Séparées par des virgules')),
            TextField(controller: _com, maxLength: 300, decoration: const InputDecoration(labelText: 'Communication', helperText: 'Facultatif. Une précision sur la communication.')),
            _warn('communication'),
            SectionHeader('Informations pratiques', trailing: c.practical.length >= 6
                ? null
                : TextButton.icon(icon: const Icon(Icons.add_rounded), label: const Text('Ajouter'), onPressed: () => _addPractical(c))),
            Text('Par exemple : « Contact de mon accompagnant : … ». Vous choisissez ce qui y figure.', style: hint),
            for (var i = 0; i < c.practical.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(c.practical[i].label),
                subtitle: Text(c.practical[i].value),
                trailing: IconButton(tooltip: 'Retirer ${c.practical[i].label}', icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => c.practical.removeAt(i))),
              ),
            _warn('practical'),
            if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger))),
            const SizedBox(height: Space.m),
            FilledButton(onPressed: _busy ? null : _save, child: const Text('Enregistrer ma carte')),
            const SizedBox(height: Space.s),
            if (d.updatedAt != null) TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Supprimer ma carte ?'),
                    content: const Text('Tous les QR codes partagés seront révoqués immédiatement.'),
                    actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer'))],
                  ),
                );
                if (ok != true) return;
                try {
                  await ref.read(repositoryProvider).deletePass();
                  ref.invalidate(passProvider);
                  if (context.mounted) Navigator.pop(context);
                } catch (e) {
                  if (context.mounted) showMessage(context, ApiException.from(e).message);
                }
              },
              child: Text('Supprimer ma carte', style: TextStyle(color: context.palette.danger)),
            ),
          ]));
        },
      ),
    );
  }

  Future<void> _addPractical(PassContent c) async {
    final label = TextEditingController();
    final value = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Information pratique'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: label, maxLength: 40, decoration: const InputDecoration(labelText: 'Intitulé')),
          TextField(controller: value, maxLength: 200, decoration: const InputDecoration(labelText: 'Information')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ajouter'))],
      ),
    );
    if (ok == true && label.text.trim().isNotEmpty && value.text.trim().isNotEmpty) {
      setState(() => c.practical.add((label: label.text.trim(), value: value.text.trim())));
    }
  }
}

/// Partage par QR code temporaire : choix des rubriques → aperçu exact → QR → révocation.
class PassShareScreen extends ConsumerStatefulWidget {
  const PassShareScreen({super.key});
  @override
  ConsumerState<PassShareScreen> createState() => _PassShareScreenState();
}

class _PassShareScreenState extends ConsumerState<PassShareScreen> {
  // Rien n'est coché par défaut : chaque rubrique partagée est un choix explicite.
  final Set<String> _sections = {};
  int _minutes = 30;
  PassPreview? _preview;
  bool _ack = false;
  CreatedShare? _created;
  bool _revoked = false;
  bool _busy = false;
  String? _error;
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _doPreview() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _ack = false;
    });
    try {
      final p = await ref.read(repositoryProvider).passPreview(passSections.where(_sections.contains).toList());
      if (mounted) setState(() => _preview = p);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final s = await ref.read(repositoryProvider).createPassShare(passSections.where(_sections.contains).toList(), minutes: _minutes, acknowledgeSensitive: _ack);
      if (!mounted) return; // sinon la minuterie tournerait sans fin, écran fermé
      ref.invalidate(passSharesProvider);
      _tick = Timer.periodic(const Duration(seconds: 30), (_) => mounted ? setState(() {}) : null);
      setState(() => _created = s);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke() async {
    try {
      await ref.read(repositoryProvider).revokePassShare(_created!.id);
    } catch (e) {
      // Dit clairement : le QR code marche encore.
      if (mounted) showMessage(context, 'Le QR code fonctionne encore. ${ApiException.from(e).message}');
      return;
    }
    if (!mounted) return;
    ref.invalidate(passSharesProvider);
    _tick?.cancel();
    setState(() => _revoked = true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    if (_created != null) {
      final left = _created!.expiresAt.difference(DateTime.now());
      final expired = left.isNegative;
      return Scaffold(
        appBar: AppBar(title: const Text('QR code temporaire')),
        body: ListView(padding: const EdgeInsets.all(Space.m), children: [
          if (!_revoked && !expired) ...[
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: Semantics(label: 'QR code de votre Freedom Pass, à faire scanner', image: true, child: QrImageView(data: _created!.url, size: 260, backgroundColor: Colors.white)),
              ),
            ),
            const SizedBox(height: Space.m),
            Semantics(
              liveRegion: true,
              child: Text('Valable encore ${left.inHours > 0 ? '${left.inHours} h ' : ''}${left.inMinutes % 60} min (jusqu’à ${hm(_created!.expiresAt)}).', textAlign: TextAlign.center, style: t.titleMedium),
            ),
            const SizedBox(height: Space.m),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: p.danger, foregroundColor: Colors.white),
              icon: const Icon(Icons.block_rounded),
              label: const Text('Révoquer maintenant'),
              onPressed: _revoke,
            ),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Copier le lien'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: _created!.url));
                if (context.mounted) showMessage(context, 'Lien copié');
              },
            ),
          ] else
            EmptyState(icon: Icons.link_off_rounded, title: _revoked ? 'QR code révoqué' : 'QR code expiré', body: 'Ce lien ne fonctionne plus. Personne ne peut plus voir votre carte avec. $copiesRemain'),
          const SectionHeader('Ce que voit la personne'),
          PassCardView(sections: _preview?.rendered ?? const []),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Partager ma carte')),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        Text('Choisissez les rubriques à montrer. Rien n’est coché par défaut.', style: TextStyle(color: p.muted)),
        for (final k in passSections)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _sections.contains(k),
            title: Text(passSectionTitles[k]!),
            onChanged: (v) => setState(() {
              v == true ? _sections.add(k) : _sections.remove(k);
              _preview = null;
            }),
          ),
        const SizedBox(height: Space.m),
        DropdownButtonFormField<int>(
          isExpanded: true,
          initialValue: _minutes,
          decoration: const InputDecoration(labelText: 'Durée de validité'),
          items: const [
            DropdownMenuItem(value: 5, child: Text('5 minutes')),
            DropdownMenuItem(value: 15, child: Text('15 minutes')),
            DropdownMenuItem(value: 30, child: Text('30 minutes')),
            DropdownMenuItem(value: 60, child: Text('1 heure')),
            DropdownMenuItem(value: 240, child: Text('4 heures')),
            DropdownMenuItem(value: 1440, child: Text('24 heures')),
            DropdownMenuItem(value: 10080, child: Text('7 jours')),
          ],
          onChanged: (v) => setState(() => _minutes = v ?? 30),
        ),
        const SizedBox(height: Space.m),
        if (_sections.isEmpty) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Text('Cochez au moins une rubrique pour voir l’aperçu.', style: TextStyle(color: p.muted))),
        FilledButton.tonalIcon(icon: const Icon(Icons.visibility_rounded), label: const Text('Voir l’aperçu'), onPressed: _sections.isEmpty || _busy ? null : _doPreview),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: Space.s), child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: p.danger)))),
        if (_preview != null) ...[
          const SectionHeader('Aperçu exact'),
          if (_preview!.rendered.isEmpty) Text('Les rubriques choisies sont vides.', style: TextStyle(color: p.muted)) else PassCardView(sections: _preview!.rendered),
          if (_preview!.warnings.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: GlassCard(
                tint: p.danger.withValues(alpha: 0.08),
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _ack,
                  onChanged: (v) => setState(() => _ack = v ?? false),
                  title: const Text('Un texte ressemble à une information de santé ou sensible'),
                  subtitle: const Text('Je l’ai relu et je choisis de le partager.'),
                ),
              ),
            ),
          const SizedBox(height: Space.m),
          FilledButton.icon(
            icon: const Icon(Icons.qr_code_2_rounded),
            label: const Text('Créer le QR code'),
            onPressed: _busy || _preview!.rendered.isEmpty || (_preview!.warnings.isNotEmpty && !_ack) ? null : _share,
          ),
        ],
      ]),
    );
  }
}
