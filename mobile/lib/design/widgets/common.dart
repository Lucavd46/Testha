import 'dart:ui';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../labels.dart';
import '../theme.dart';
import '../tokens.dart';

/// Carte « Liquid Glass » maîtrisée : flou léger + fond quasi opaque pour préserver la lisibilité.
/// En mode contraste élevé, le flou est désactivé et le fond devient uni.
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final Color? tint;
  const GlassCard({super.key, required this.child, this.padding = const EdgeInsets.all(Space.m), this.onTap, this.semanticLabel, this.tint});

  @override
  Widget build(BuildContext context) {
    final u = context.u;
    final p = u.palette;
    final radius = BorderRadius.circular(Radii.card);
    // La teinte est mélangée à la surface (jamais appliquée seule) pour garder un contraste suffisant.
    final base = tint == null ? p.surface : Color.alphaBlend(tint!, p.surface);
    final bg = base.withValues(alpha: u.glass ? 0.86 : 1);
    Widget content = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        focusColor: p.focus.withValues(alpha: 0.2),
        child: Padding(padding: padding, child: child),
      ),
    );
    content = DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        border: Border.all(color: u.glass ? p.outline.withValues(alpha: 0.25) : p.outline, width: u.glass ? 1 : 2),
      ),
      child: content,
    );
    if (u.glass) {
      content = ClipRRect(borderRadius: radius, child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: content));
    }
    if (semanticLabel != null) {
      content = Semantics(label: semanticLabel, button: onTap != null, excludeSemantics: true, onTap: onTap, child: content);
    }
    return content;
  }
}

/// Badge d'accessibilité : icône + texte + couleur (jamais la couleur seule).
class AccessBadge extends StatelessWidget {
  final String level;
  final bool compact;
  const AccessBadge({super.key, required this.level, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (Color c, IconData i) = switch (level) {
      'verified_accessible' => (p.verified, Icons.verified_rounded),
      'declared_accessible' => (p.declared, Icons.campaign_rounded),
      'partial' => (p.declared, Icons.adjust_rounded),
      'not_accessible' => (p.danger, Icons.block_rounded),
      _ => (p.unknown, Icons.help_outline_rounded),
    };
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 6),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.chip), border: Border.all(color: c.withValues(alpha: 0.6))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(i, size: 16, color: c),
        const SizedBox(width: 6),
        Flexible(child: Text(accessLevelLabels[level] ?? level, style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: 13))),
      ]),
    );
  }
}

/// Statut d'une information : vérifiée / déclarée / inconnue.
class InfoStatusChip extends StatelessWidget {
  final String status;
  const InfoStatusChip({super.key, required this.status});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (String l, Color c, IconData i) = switch (status) {
      'VERIFIED' => ('Vérifié', p.verified, Icons.verified_rounded),
      'DECLARED' => ('Déclaré', p.declared, Icons.campaign_rounded),
      _ => ('Inconnu', p.unknown, Icons.help_outline_rounded),
    };
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(i, size: 14, color: c),
      const SizedBox(width: 4),
      Text(l, style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: 12)),
    ]);
  }
}

class DemoBadge extends StatelessWidget {
  const DemoBadge({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: 'Donnée de démonstration, fictive',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: p.muted)),
        child: Text('DÉMO', style: TextStyle(color: p.muted, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;
  const SectionHeader(this.title, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, Space.l, 4, Space.s),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleLarge))),
          ?trailing,
        ]),
      );
}

/// Gestion uniforme des états chargement / erreur / contenu.
class AsyncView<T> extends StatelessWidget {
  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback onRetry;
  final String loadingLabel;
  const AsyncView({super.key, required this.value, required this.builder, required this.onRetry, this.loadingLabel = 'Chargement'});

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: true,
      data: builder,
      loading: () => Center(
        child: Semantics(
          label: loadingLabel,
          liveRegion: true,
          child: const Padding(padding: EdgeInsets.all(Space.xl), child: CircularProgressIndicator()),
        ),
      ),
      error: (e, _) => ErrorPanel(message: ApiException.from(e).message, onRetry: onRetry),
    );
  }
}

class ErrorPanel extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const ErrorPanel({super.key, required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.l),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.cloud_off_rounded, size: 48, color: context.palette.muted),
            const SizedBox(height: Space.m),
            Semantics(liveRegion: true, child: Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge)),
            const SizedBox(height: Space.m),
            FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('Réessayer')),
          ]),
        ),
      );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;
  const EmptyState({super.key, required this.icon, required this.title, this.body, this.action});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(Space.l),
        child: Column(children: [
          Icon(icon, size: 40, color: context.palette.primary),
          const SizedBox(height: Space.s),
          Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
          if (body != null) ...[const SizedBox(height: Space.xs), Text(body!, textAlign: TextAlign.center, style: TextStyle(color: context.palette.muted))],
          if (action != null) ...[const SizedBox(height: Space.m), action!],
        ]),
      );
}

void showMessage(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

/// Carte de lieu réutilisable (liste Explorer, recommandations, favoris).
class PlaceCard extends StatelessWidget {
  final PlaceSummary place;
  final VoidCallback onTap;
  const PlaceCard({super.key, required this.place, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unknown = place.unknownCount;
    final unmet = place.unmetCount;
    final label = [
      place.name,
      categoryLabels[place.category] ?? place.category,
      accessLevelLabels[place.accessLevel],
      if (unmet > 0) '$unmet besoin(s) non satisfait(s)',
      if (unknown > 0) '$unknown point(s) à confirmer',
      if (place.distanceKm != null) 'à ${place.distanceKm} kilomètres',
      if (place.isDemo) 'donnée de démonstration',
    ].join(', ');
    return GlassCard(
      onTap: onTap,
      semanticLabel: label,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(16)),
          child: Icon(categoryIcons[place.category] ?? Icons.place_rounded, color: p.primary),
        ),
        const SizedBox(width: Space.m),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(place.name, style: Theme.of(context).textTheme.titleMedium)),
              if (place.isDemo) const DemoBadge(),
            ]),
            const SizedBox(height: 2),
            Text('${categoryLabels[place.category] ?? place.category} · ${place.city}${place.distanceKm != null ? ' · ${place.distanceKm} km' : ''}',
                style: TextStyle(color: p.muted)),
            const SizedBox(height: Space.s),
            Wrap(spacing: 8, runSpacing: 6, children: [
              AccessBadge(level: place.accessLevel, compact: true),
              if (unmet > 0) _Pill(text: '$unmet besoin(s) non satisfait(s)', color: p.danger, icon: Icons.close_rounded),
              if (unknown > 0) _Pill(text: '$unknown à confirmer', color: p.unknown, icon: Icons.help_outline_rounded),
            ]),
          ]),
        ),
      ]),
    );
  }
}

class _Pill extends StatelessWidget {
  final String text;
  final Color color;
  final IconData icon;
  const _Pill({required this.text, required this.color, required this.icon});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.chip), border: Border.all(color: color.withValues(alpha: 0.6))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(child: Text(text, style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w600))),
        ]),
      );
}
