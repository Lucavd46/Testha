import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../labels.dart';
import '../theme.dart';
import '../tokens.dart';
import 'forms.dart';
import 'place_visuals.dart';

export 'forms.dart';

/// Carte de surface « Horizon » : fond tonal opaque, sans contour, ombre douce en mode clair.
/// En contraste élevé : fond uni et contour net de 2 px (pas d'ombre).
/// (Le flou d'arrière-plan de la V1 est retiré : invisible sur fond uni et coûteux sur mobile.)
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
    final bg = base;
    Widget content = Material(
      color: Colors.transparent,
      // Les encres des lignes (appui, focus) suivent les coins de la carte.
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        focusColor: p.focus.withValues(alpha: 0.2),
        // Le nom est posé dans l'InkWell : celui-ci garde son rôle, son action et surtout son focus
        // (clavier, contacteur). Autour, « excludeSemantics » les effaçait.
        child: semanticLabel == null
            ? Padding(padding: padding, child: child)
            : Semantics(label: semanticLabel, button: onTap != null, excludeSemantics: true, child: Padding(padding: padding, child: child)),
      ),
    );
    // Surface opaque tonale (Horizon) ; contour net de 2 px en contraste élevé (u.glass faux).
    // Le dégradé « reflet » essayé en vague 3 a été retiré : invisible en clair et suspecté de faire planter
    // l'émulateur Android de la CI (rendu swiftshader) à l'arrivée sur l'accueil.
    content = DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        border: u.glass ? null : Border.all(color: p.outline, width: 2),
        boxShadow: u.cardShadow,
      ),
      child: content,
    );
    return semanticLabel == null ? content : MergeSemantics(child: content);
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
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(Radii.chip),
        border: context.u.glass ? null : Border.all(color: c, width: 1.5),
      ),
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
    // « container » : lue à part, jamais collée au titre du lieu.
    return Semantics(
      container: true,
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

/// Texte d'un bouton répété dans une liste (« Inviter », « Retirer »…). À l'écran il reste court ;
/// TalkBack et Voice Access reçoivent aussi l'élément concerné. Le nom commence toujours par le
/// texte visible, pour que la commande vocale fonctionne avec ce qui est écrit (WCAG 2.5.3).
Text actionLabel(String visible, String subject) => Text(visible, semanticsLabel: '$visible : $subject');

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
      if (unmet > 0) plural(unmet, 'besoin non satisfait', 'besoins non satisfaits'),
      if (unknown > 0) plural(unknown, 'point à confirmer', 'points à confirmer'),
      if (place.distanceKm != null) 'à ${place.distanceKm} kilomètres',
      place.isDemo ? 'donnée de démonstration' : 'lieu réel, source ${place.provenance.source ?? 'ouverte'}',
    ].join(', ');
    return GlassCard(
      onTap: onTap,
      semanticLabel: label,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        place.photoUrl != null
            ? SizedBox(width: 64, child: PlaceHero(category: place.category, photoUrl: place.photoUrl, height: 64, borderRadius: BorderRadius.circular(16)))
            : Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
                child: Icon(categoryIcons[place.category] ?? Icons.place_rounded, color: p.primary),
              ),
        const SizedBox(width: Space.m),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(place.name, style: Theme.of(context).textTheme.titleMedium)),
              const SizedBox(width: 6),
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 130), child: ProvenanceBadge(provenance: place.provenance)),
            ]),
            const SizedBox(height: 2),
            Text('${categoryLabels[place.category] ?? place.category} · ${place.city}${place.distanceKm != null ? ' · ${place.distanceKm} km' : ''}',
                style: TextStyle(color: p.muted)),
            const SizedBox(height: Space.s),
            Wrap(spacing: 8, runSpacing: 6, children: [
              AccessBadge(level: place.accessLevel, compact: true),
              if (unmet > 0) _Pill(text: plural(unmet, 'besoin non satisfait', 'besoins non satisfaits'), color: p.danger, icon: Icons.close_rounded),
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
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(Radii.chip),
          border: context.u.glass ? null : Border.all(color: color, width: 1.5),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(child: Text(text, style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w600))),
        ]),
      );
}

/// Suggestion tactile dont le texte passe à la ligne au lieu d'être tronqué (contrairement à ActionChip).
class SuggestionChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  const SuggestionChip({super.key, required this.label, required this.onTap, this.icon});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      child: Material(
        color: p.surfaceHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.chip), side: BorderSide(color: p.outline)),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.chip),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: context.u.minTap),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 18, color: p.primary), const SizedBox(width: 6)],
                Flexible(child: Text(label, softWrap: true, style: TextStyle(color: p.onSurface, fontWeight: FontWeight.w600))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
