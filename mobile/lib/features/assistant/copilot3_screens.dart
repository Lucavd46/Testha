import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../admin/admin_screens.dart' show frDate;
import '../life/life_event_form.dart';
import '../life/life_providers.dart';
import '../together/widgets.dart' show confirmTogether;

/// Freedom Copilot 3.0 : ce que le Copilot peut lire, ce qu'il retient, et le résumé de la journée.
/// La personne garde la main : chaque action est un bouton qu'elle touche elle-même.

const copilotModuleIcons = {
  'life': Icons.calendar_month_rounded,
  'planner': Icons.route_rounded,
  'night': Icons.nightlife_rounded,
  'move': Icons.directions_bus_rounded,
  'together': Icons.diversity_1_rounded,
  'admin': Icons.folder_shared_rounded,
  'pass': Icons.badge_rounded,
};
const copilotModuleShort = {
  'life': 'Planning',
  'planner': 'Plans',
  'night': 'Sorties',
  'move': 'Trajets',
  'together': 'Together',
  'admin': 'Démarches',
  'pass': 'Pass',
};

/// Ouvre la route d'une action proposée : onglets principaux par `go`, le reste par `push`.
void openCopilotRoute(BuildContext context, String route) {
  final path = Uri.parse(route).path;
  const tabs = ['/home', '/explore', '/assistant', '/calendar', '/profile'];
  if (tabs.contains(path)) {
    context.go(route);
  } else {
    context.push(route);
  }
}

/// Ouvre le formulaire pré-rempli par le Copilot ; la personne vérifie, modifie, puis enregistre ou ferme.
Future<void> openCopilotDraft(BuildContext context, WidgetRef ref, CopilotDraft draft) async {
  final day = DateTime(draft.startAt.year, draft.startAt.month, draft.startAt.day);
  AgendaItem? existing;
  if (draft.eventId != null) {
    try {
      final agenda = Agenda.fromJson(await ref.read(repositoryProvider).agendaJson(day, DateTime(day.year, day.month, day.day + 1)));
      existing = agenda.items.where((i) => i.kind == 'event' && i.id == draft.eventId).firstOrNull;
    } catch (e) {
      if (context.mounted) showMessage(context, ApiException.from(e).message);
      return;
    }
    if (!context.mounted) return;
    if (existing == null || existing.isFixed || existing.prescribed) {
      ref.invalidate(briefingProvider);
      return showMessage(context, 'Votre planning a changé : cette proposition n’est plus valable.');
    }
  }
  final saved = await showEventForm(context, day: day, existing: existing, draft: draft);
  if (saved != true || !context.mounted) return;
  ref.invalidate(briefingProvider);
  ref.invalidate(agendaProvider);
  ref.invalidate(homeProvider);
  showDone(context, 'Planning enregistré');
}

class CopilotSettingsScreen extends ConsumerStatefulWidget {
  const CopilotSettingsScreen({super.key});
  @override
  ConsumerState<CopilotSettingsScreen> createState() => _CopilotSettingsScreenState();
}

class _CopilotSettingsScreenState extends ConsumerState<CopilotSettingsScreen> {
  final _memory = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _memory.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function(Repository r) f, {String? done}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
    });
    try {
      await f(ref.read(repositoryProvider));
      ref.invalidate(copilotSettingsProvider);
      ref.invalidate(copilotMemoryProvider);
      ref.invalidate(briefingProvider);
      if (done != null && mounted) showDone(context, done);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = ref.watch(copilotSettingsProvider);
    final memory = ref.watch(copilotMemoryProvider);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Réglages du Copilot')),
      body: AsyncView(
        value: settings,
        onRetry: () => ref.invalidate(copilotSettingsProvider),
        loadingLabel: 'Chargement des réglages',
        builder: (s) => ListView(padding: const EdgeInsets.all(Space.m), children: [
          const GlassCard(
            child: Text('Le Copilot ne lit que les modules que vous autorisez. Il ne réserve, ne paie et n’envoie rien à votre place, '
                'et ne modifie jamais un soin prescrit.'),
          ),
          const SectionHeader('Ce que le Copilot peut lire'),
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [
              for (final m in s.modules)
                SwitchListTile(
                  secondary: Icon(copilotModuleIcons[m.key] ?? Icons.extension_rounded, color: p.primary),
                  title: Text(m.label),
                  subtitle: Text(m.reads),
                  value: s.permissions[m.key] ?? false,
                  onChanged: _busy
                      ? null
                      : (v) => _do((r) => r.updateCopilotSettings({
                            'permissions': {m.key: v},
                          }), done: v ? '${m.label} : accès autorisé' : '${m.label} : accès retiré'),
                ),
            ]),
          ),
          const SectionHeader('Mémoire'),
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: SwitchListTile(
              title: const Text('Retenir ce que je demande'),
              subtitle: const Text('Seulement quand vous dites « retiens que… » ou ajoutez un élément ici. Désactiver efface tout.'),
              value: s.memoryOn,
              onChanged: _busy
                  ? null
                  : (v) async {
                      if (!v && !await confirmTogether(context, 'Désactiver la mémoire ?', 'Tout ce que le Copilot retient sera effacé définitivement.')) return;
                      await _do((r) => r.updateCopilotSettings({'memoryOn': v}), done: v ? 'Mémoire activée' : 'Mémoire désactivée et effacée');
                    },
            ),
          ),
          if (s.memoryOn) ...[
            const SizedBox(height: Space.s),
            TextField(
              controller: _memory,
              maxLength: 280,
              decoration: const InputDecoration(labelText: 'Ajouter un souvenir', helperText: 'Exemple : je préfère les sorties en début de soirée.'),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(minimumSize: Size(0, context.u.primaryTap)),
                onPressed: _busy
                    ? null
                    : () async {
                        final text = _memory.text.trim();
                        if (text.length < 2) return;
                        await _do((r) => r.addCopilotMemory(text, 'PREFERENCE'), done: 'C’est noté');
                        _memory.clear();
                      },
                icon: const Icon(Icons.add_rounded),
                label: const Text('Retenir'),
              ),
            ),
            AsyncView(
              value: memory,
              onRetry: () => ref.invalidate(copilotMemoryProvider),
              loadingLabel: 'Chargement de la mémoire',
              skeleton: SkeletonKind.line,
              builder: (items) => items.isEmpty
                  ? Padding(padding: const EdgeInsets.symmetric(vertical: Space.s), child: Text('Le Copilot ne retient rien pour l’instant.', style: TextStyle(color: p.muted)))
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final m in items)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.s),
                          child: GlassCard(
                            padding: EdgeInsets.zero,
                            child: ListTile(
                              leading: Icon(m.kind == 'AVOID' ? Icons.do_not_disturb_on_rounded : Icons.favorite_rounded, color: p.primary),
                              title: Text(m.content),
                              subtitle: Text(m.kind == 'AVOID' ? 'À éviter' : 'Préférence'),
                              trailing: IconButton(
                                tooltip: 'Effacer « ${m.content} »',
                                icon: const Icon(Icons.delete_outline_rounded),
                                onPressed: _busy ? null : () => _do((r) => r.deleteCopilotMemory(m.id), done: 'Souvenir effacé'),
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: Space.s),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)),
                        onPressed: _busy
                            ? null
                            : () async {
                                if (await confirmTogether(context, 'Tout effacer ?', 'Le Copilot oubliera tout ce que vous lui avez demandé de retenir.')) {
                                  await _do((r) => r.clearCopilotMemory(), done: 'Mémoire effacée');
                                }
                              },
                        icon: const Icon(Icons.delete_sweep_rounded),
                        label: const Text('Tout effacer'),
                      ),
                    ]),
            ),
          ],
          const SizedBox(height: Space.l),
        ]),
      ),
    );
  }
}

class BriefingScreen extends ConsumerWidget {
  const BriefingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(briefingProvider);
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Ma journée'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: () => ref.invalidate(briefingProvider), icon: const Icon(Icons.refresh_rounded)),
        IconButton(tooltip: 'Ce que le Copilot peut lire', onPressed: () => context.push('/assistant/settings'), icon: const Icon(Icons.tune_rounded)),
      ]),
      bottomNavigationBar: BottomActionBar(children: [
        PrimaryAction(icon: Icons.calendar_month_rounded, label: 'Ouvrir le planning', onPressed: () => context.go('/calendar')),
      ]),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(briefingProvider),
        child: AsyncView(
          value: value,
          onRetry: () => ref.invalidate(briefingProvider),
          loadingLabel: 'Préparation du résumé',
          skeleton: SkeletonKind.detail,
          builder: (b) => ListView(padding: const EdgeInsets.all(Space.m), children: [
            Semantics(header: true, child: Text('Résumé du ${frDate(b.date)}', style: t.titleLarge)),
            const SizedBox(height: 4),
            Text(
              b.modulesUsed.isEmpty ? 'Aucun module autorisé : le Copilot ne lit rien.' : 'Lu avec votre accord : ${b.modulesUsed.map((m) => copilotModuleShort[m] ?? m).join(', ')}.',
              style: TextStyle(color: p.muted),
            ),
            const SizedBox(height: Space.m),
            if (b.lines.isNotEmpty)
              GlassCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final l in b.lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(copilotModuleIcons[l.module] ?? Icons.circle, size: 20, color: p.primary, semanticLabel: copilotModuleShort[l.module]),
                        const SizedBox(width: Space.s),
                        Expanded(child: Text(accord(l.text))),
                      ]),
                    ),
                ]),
              ),
            if (b.suggestions.isNotEmpty) const SectionHeader('À anticiper'),
            for (final s in b.suggestions)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: GlassCard(
                  tint: s.priority == 1 ? p.declared.withValues(alpha: 0.14) : null,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(s.kind == 'conflict' ? Icons.warning_amber_rounded : (copilotModuleIcons[s.module] ?? Icons.lightbulb_rounded), color: s.priority == 1 ? p.declared : p.primary),
                      const SizedBox(width: Space.s),
                      Expanded(child: Text(accord(s.text), style: TextStyle(fontWeight: s.priority == 1 ? FontWeight.w700 : null))),
                    ]),
                    if (s.alternatives.isNotEmpty) ...[
                      const SizedBox(height: Space.s),
                      Text('Scénarios possibles :', style: t.titleSmall),
                      for (final a in s.alternatives) Text('• $a'),
                    ],
                    if (s.actions.isNotEmpty) const SizedBox(height: Space.s),
                    Wrap(spacing: Space.s, runSpacing: Space.s, children: [
                      for (final a in s.actions)
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(minimumSize: Size(0, context.u.primaryTap)),
                          onPressed: () => a.draft == null ? openCopilotRoute(context, a.route) : openCopilotDraft(context, ref, a.draft!),
                          child: Text(a.label),
                        ),
                    ]),
                  ]),
                ),
              ),
            if (b.lines.isEmpty && b.suggestions.isEmpty) const EmptyState(icon: Icons.wb_sunny_rounded, title: 'Rien à signaler', body: 'Autorisez des modules pour un résumé plus complet.'),
          ]),
        ),
      ),
    );
  }
}
