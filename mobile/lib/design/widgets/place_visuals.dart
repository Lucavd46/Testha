import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/models.dart';
import '../labels.dart';
import '../theme.dart';
import '../tokens.dart';
import 'common.dart';

String _date(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

/// Visuel d'un lieu : photographie authentique (Wikimedia Commons, licence libre, créditée)
/// ou, à défaut, un en-tête graphique à l'icône de la catégorie. Jamais de photo d'illustration
/// présentée comme celle du lieu.
class PlaceHero extends StatelessWidget {
  final String category;
  final String? photoUrl;
  final PhotoCredit? credit;
  final double height;
  final BorderRadius borderRadius;
  const PlaceHero({super.key, required this.category, this.photoUrl, this.credit, this.height = 200, this.borderRadius = const BorderRadius.all(Radius.circular(Radii.card))});

  @override
  Widget build(BuildContext context) {
    final u = context.u;
    final fallback = Container(
      decoration: BoxDecoration(gradient: u.glass ? u.signature : null, color: u.glass ? null : u.palette.surfaceHigh),
      alignment: Alignment.center,
      child: ExcludeSemantics(
        child: Icon(categoryIcons[category] ?? Icons.place_rounded, size: height * 0.32, color: u.glass ? Colors.white.withValues(alpha: 0.92) : u.palette.onSurface),
      ),
    );
    final Widget image = photoUrl == null
        ? fallback
        : Image.network(
            photoUrl!,
            fit: BoxFit.cover,
            // Vignettes : la photo (1 280 px) est décodée à leur taille, et non en entier.
            cacheWidth: height <= 100 ? (height * 2 * MediaQuery.devicePixelRatioOf(context)).round() : null,
            // Pas de réseau / image indisponible : en-tête graphique, sans message d'erreur parasite.
            errorBuilder: (_, _, _) => fallback,
            loadingBuilder: (_, child, progress) => progress == null ? child : fallback,
          );
    return Semantics(
      image: photoUrl != null,
      label: photoUrl != null ? 'Photo du lieu${credit != null ? ', crédit : ${credit!.text}' : ''}' : null,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Stack(fit: StackFit.expand, children: [
            image,
            if (photoUrl != null && credit != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  // Voile sombre opaque à 70 % : crédit blanc lisible quelle que soit la photo.
                  color: Colors.black.withValues(alpha: 0.70),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Text('📷 ${credit!.text}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11.5, height: 1.3)),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Pastille de provenance : « Réel · Acceslibre » ou « DÉMO ». Texte + icône (jamais la couleur seule).
class ProvenanceBadge extends StatelessWidget {
  final Provenance provenance;
  const ProvenanceBadge({super.key, required this.provenance});
  @override
  Widget build(BuildContext context) {
    if (!provenance.isReal) return const DemoBadge();
    final p = context.palette;
    final src = provenance.source ?? 'source ouverte';
    return Semantics(
      container: true,
      label: 'Lieu réel, données $src',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: p.accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: context.u.glass ? null : Border.all(color: p.accent, width: 1.5),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.public_rounded, size: 13, color: p.accent),
          const SizedBox(width: 4),
          Flexible(child: Text(src, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.accent, fontSize: 11.5, fontWeight: FontWeight.w800))),
        ]),
      ),
    );
  }
}

/// Bloc « D'où viennent ces informations ? » : source, licence, attribution, dates.
class ProvenancePanel extends StatelessWidget {
  final Provenance provenance;
  final PhotoCredit? photoCredit;
  const ProvenancePanel({super.key, required this.provenance, this.photoCredit});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final pr = provenance;
    Widget row(IconData i, String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: MergeSemantics(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(i, size: 20, color: p.muted),
              const SizedBox(width: Space.s),
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: '$label\n', style: TextStyle(color: p.muted, fontSize: 13)),
                  TextSpan(text: value, style: t.bodyMedium),
                ])),
              ),
            ]),
          ),
        );
    return GlassCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!pr.isReal)
          row(Icons.science_rounded, 'Nature', 'Lieu fictif de démonstration : ces informations ne décrivent aucun lieu réel.')
        else ...[
          row(Icons.public_rounded, 'Source', '${pr.source ?? 'Inconnue'}${pr.license != null ? ' · ${pr.license}' : ''}'),
          if (pr.attribution != null) row(Icons.copyright_rounded, 'Attribution', pr.attribution!),
          row(Icons.update_rounded, pr.sourceDateLabel ?? 'Mise à jour à la source', pr.sourceUpdatedAt != null ? _date(pr.sourceUpdatedAt!) : 'Date non fournie par la source'),
          if (pr.importedAt != null) row(Icons.download_done_rounded, 'Importé dans UNLIMITED', _date(pr.importedAt!)),
        ],
        row(
          Icons.fact_check_rounded,
          'Vérification sur place',
          pr.lastVerifiedAt != null ? 'Dernière vérification le ${_date(pr.lastVerifiedAt!)}' : 'Jamais vérifié sur place : informations déclarées par la source, à confirmer.',
        ),
        if (photoCredit != null) row(Icons.photo_camera_rounded, 'Photo', photoCredit!.text),
        if (pr.sourceUrl != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.open_in_new_rounded),
              label: Text('Ouvrir ${pr.source ?? 'la source'}'),
              onPressed: () => launchUrl(Uri.parse(pr.sourceUrl!), mode: LaunchMode.externalApplication),
            ),
          ),
      ]),
    );
  }
}
