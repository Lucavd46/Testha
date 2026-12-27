import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/equipment.dart';
import '../../core/api/repository.dart';
import '../../core/offline/offline_cache.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart' show isOfflineError;
import '../trips/trip_dossier.dart' show dossierPatience;

/// [cachedAt] : fiche affichée depuis ce téléphone, faute de réseau.
typedef BreakdownView = ({Breakdown b, DateTime? cachedAt});
const _key = 'breakdown';

/// Garde la fiche sur ce téléphone. Sans réseau ou refusée, l'ancienne copie reste.
Future<void> keepBreakdown(T Function<T>(ProviderListenable<T>) read) async {
  final cache = read(offlineCacheProvider), mark = cache.session;
  try {
    await cache.put(_key, await read(repositoryProvider).breakdownJson(null), session: mark);
  } catch (_) {
    // Rien à dire : la fiche sera reprise à l'ouverture de l'écran.
  }
}

final breakdownProvider = FutureProvider.autoDispose.family<BreakdownView, String?>((ref, planId) async {
  final repo = ref.watch(repositoryProvider), cache = ref.watch(offlineCacheProvider), mark = cache.session;
  final old = await cache.get(_key);
  try {
    final asked = repo.breakdownJson(planId);
    final j = await (old == null ? asked : asked.timeout(dossierPatience, onTimeout: () => throw ApiException(null, 'timeout', 'Le serveur ne répond pas.')));
    await cache.put(_key, j, session: mark);
    return (b: Breakdown.fromJson(j), cachedAt: null);
  } catch (e) {
    if (old == null || !isOfflineError(ApiException.from(e))) rethrow;
    return (b: Breakdown.fromJson((old.json as Map).cast()), cachedAt: old.at);
  }
});

/// Panne : appeler, montrer une fiche courte, voir les retours connus. Rien n'est envoyé par l'app.
class BreakdownScreen extends ConsumerStatefulWidget {
  final String? planId;
  const BreakdownScreen({super.key, this.planId});
  @override
  ConsumerState<BreakdownScreen> createState() => _BreakdownScreenState();
}

class _BreakdownScreenState extends ConsumerState<BreakdownScreen> {
  /// Lignes choisies par la personne ; avant tout choix, celles proposées par le serveur.
  final Map<String, bool> _chosen = {};

  Future<void> _call(String phone) => launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^+\d]'), '')));

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(breakdownProvider(widget.planId));
    return Scaffold(appBar: AppBar(title: const BarTitle('En cas de panne')), body: AsyncView<BreakdownView>(value: v, onRetry: () => ref.invalidate(breakdownProvider(widget.planId)), builder: _body));
  }

  Widget _body(BreakdownView v) {
    final b = v.b, p = context.palette, t = Theme.of(context).textTheme;
    final lines = [for (final l in b.card) if (_chosen[l.key] ?? l.on) l.text];
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      if (v.cachedAt != null)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            key: const Key('breakdown-offline'),
            tint: p.declared.withValues(alpha: 0.12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Sans réseau', style: t.titleMedium),
              Text('Fiche gardée le ${DateFormat("d MMMM 'à' HH 'h' mm", 'fr_FR').format(v.cachedAt!)}. Les retours ont pu changer.'),
              TextButton.icon(onPressed: () => ref.invalidate(breakdownProvider(widget.planId)), icon: const Icon(Icons.refresh_rounded), label: const Text('Réessayer')),
            ]),
          ),
        ),
      const SectionHeader('Appeler'),
      if (b.contacts.isEmpty) ...[
        const Text('Aucun contact enregistré. Notez votre prestataire dans la fiche de votre équipement, ou vos proches dans « Aides et accompagnateurs ».'),
        const SizedBox(height: Space.s),
        OutlinedButton(onPressed: () => context.push('/equipment'), child: const Text('Ouvrir mes équipements')),
      ],
      for (final c in b.contacts)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(c.name, style: t.titleMedium), Text([c.role, ?c.hours].join(', '), style: TextStyle(color: p.muted))])),
              const SizedBox(height: Space.s),
              if (c.phone == null)
                const Text('Numéro non enregistré.')
              else
                FilledButton.icon(style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)), onPressed: () => _call(c.phone!), icon: const Icon(Icons.phone_rounded), label: Text('Appeler ${c.phone}', semanticsLabel: 'Appeler ${c.name}')),
            ]),
          ),
        ),
      const SectionHeader('Fiche à montrer ou à copier'),
      GlassCard(
        key: const Key('breakdown-card'),
        child: Semantics(liveRegion: true, child: Text(lines.isEmpty ? 'Choisissez au moins une ligne.' : lines.join('\n'), style: t.titleMedium)),
      ),
      const SizedBox(height: Space.s),
      for (final l in b.card)
        CheckboxListTile(key: Key('card-${l.key}'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: _chosen[l.key] ?? l.on, onChanged: (x) => setState(() => _chosen[l.key] = x!), title: Text(l.label)),
      OutlinedButton.icon(
        key: const Key('breakdown-copy'),
        onPressed: lines.isEmpty
            ? null
            : () async {
                await Clipboard.setData(ClipboardData(text: lines.join('\n')));
                if (mounted) showMessage(context, 'Texte copié. Rien n’a été envoyé.');
              },
        icon: const Icon(Icons.copy_rounded), label: const Text('Copier cette fiche'),
      ),
      const SectionHeader('Rentrer'),
      if (b.planTitle != null) Text(b.planTitle!, style: TextStyle(color: p.muted)),
      if (b.returns.isEmpty) const Text('Aucun retour calculé pour maintenant.'),
      for (final r in b.returns)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(r.past ? '${r.title}, déjà parti' : r.title, style: const TextStyle(fontWeight: FontWeight.w700)), Text(r.text)])),
        ),
      for (final s in b.services)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)), Text(s.details), Text('Source : ${s.source}', style: TextStyle(color: p.muted))])),
            OutlinedButton.icon(onPressed: () => _call(s.phone), icon: const Icon(Icons.phone_rounded), label: Text(s.phone, semanticsLabel: 'Appeler ${s.name}')),
          ]),
        ),
      const SizedBox(height: Space.s),
      Text(b.ask, style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: Space.m),
      Text(b.note, style: TextStyle(color: p.muted)),
    ]);
  }
}
