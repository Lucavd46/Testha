import type { Place, AccessibilityAttribute, PlaceCategory, Prisma, ReportType } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { config } from '../../config';
import { accessLevel, checkNeeds, hasEssentialUnmet, haversineKm, matchScore, serializeAttributes } from './accessibility';
import type { Sensitive } from '../profile/service';
import { freedomScore } from './score';

type PlaceWithAttrs = Place & { attributes: AccessibilityAttribute[]; reports?: { type: ReportType }[] };
type NeedsInput = Pick<Sensitive, 'accessNeeds' | 'minDoorWidthCm'> & { essentialNeeds?: string[] | null };

export interface SearchParams {
  q?: string;
  city?: string;
  categories?: PlaceCategory[];
  lat?: number;
  lng?: number;
  radiusKm?: number;
  minLat?: number;
  maxLat?: number;
  minLng?: number;
  maxLng?: number;
  /** Exclure les lieux qui contredisent un besoin indispensable (les inconnus restent, signalés). */
  excludeUnmet?: boolean;
  /** Inclure les données de démonstration (défaut : selon la configuration). */
  includeDemo?: boolean;
  /** Jeu de données : réel uniquement, démo uniquement ou les deux (prioritaire sur includeDemo). */
  dataset?: 'real' | 'demo' | 'all';
  limit?: number;
  offset?: number;
}

/** Les signalements ouverts influencent le statut effectif (ex. ascenseur en panne). */
export const OPEN_REPORTS_INCLUDE = { where: { status: 'OPEN' as const }, select: { type: true } };

export function placeSummary(p: PlaceWithAttrs, sensitive?: NeedsInput, origin?: { lat: number; lng: number }) {
  const now = new Date();
  const reports = (p.reports ?? []).map((r) => r.type);
  const checks = sensitive ? checkNeeds(p.attributes, sensitive, now, reports) : [];
  return {
    id: p.id,
    name: p.name,
    category: p.category,
    address: p.address,
    city: p.city,
    latitude: p.latitude,
    longitude: p.longitude,
    isDemo: p.isDemo,
    origin: p.origin,
    sourceName: p.sourceName,
    provenance: provenance(p),
    photoUrl: p.photoUrls[0] ?? null,
    accessLevel: accessLevel(p.attributes, now, reports),
    needs: checks,
    compatible: !hasEssentialUnmet(checks),
    score: matchScore(p.attributes, checks, now, reports),
    freedomScore: freedomScore(p.attributes, checks, now, reports),
    distanceKm: origin ? Math.round(haversineKm(origin.lat, origin.lng, p.latitude, p.longitude) * 10) / 10 : null,
  };
}
export type PlaceSummary = ReturnType<typeof placeSummary>;

const ATTRIBUTION: Record<string, string> = {
  acceslibre: 'Ministère de la Transition écologique – Téléchargées sur acceslibre.beta.gouv.fr',
  openstreetmap: '© les contributeurs d’OpenStreetMap (ODbL)',
  ville_de_lyon: 'Ville de Lyon – Toilettes publiques de la commune de Lyon (data.gouv.fr, Licence Ouverte 2.0)',
};

/** Provenance affichable : réel ou fictif, source, licence, dates (jamais inventées). */
export function provenance(p: Place & { attributes: AccessibilityAttribute[] }) {
  const verified = p.attributes.map((a) => a.verifiedAt).filter((d): d is Date => !!d);
  const lastVerifiedAt = verified.length ? new Date(Math.max(...verified.map((d) => d.getTime()))) : null;
  const kind = p.isDemo ? ('demo' as const) : ('real' as const);
  return {
    kind,
    label: p.isDemo ? 'Lieu fictif (démonstration)' : `Données réelles · ${p.source ?? 'source inconnue'}`,
    source: p.source,
    license: p.license,
    attribution: p.sourceName ? (ATTRIBUTION[p.sourceName] ?? null) : null,
    sourceUrl: p.sourceUrl,
    sourceUpdatedAt: p.sourceUpdatedAt,
    /** Ce que date sourceUpdatedAt : Acceslibre ne date pas chaque fiche (date du jeu de données), OSM date chaque objet. */
    sourceDateLabel:
      p.sourceName === 'acceslibre' ? 'Jeu de données Acceslibre publié le' : p.sourceName === 'openstreetmap' ? 'Dernière modification dans OpenStreetMap' : 'Mise à jour à la source',
    importedAt: p.importedAt,
    /** Dernière vérification sur place d'une information (null = jamais vérifiée sur place). */
    lastVerifiedAt,
  };
}

export function demoFilter(includeDemo?: boolean, dataset?: 'real' | 'demo' | 'all'): Prisma.PlaceWhereInput {
  if (dataset === 'real') return { isDemo: false };
  // Les données fictives ne sont jamais servies si la configuration les désactive.
  if (dataset === 'demo') return config.SHOW_DEMO_DATA ? { isDemo: true } : { id: { in: [] } };
  if (dataset === 'all') return config.SHOW_DEMO_DATA ? {} : { isDemo: false };
  // includeDemo ne peut jamais réactiver les données fictives désactivées par la configuration (fuite corrigée en P2).
  return config.SHOW_DEMO_DATA && (includeDemo ?? true) ? {} : { isDemo: false };
}

/** Lieu visible selon la configuration (un lieu fictif est introuvable quand les données de démo sont désactivées). */
export async function assertPlaceVisible(id: string) {
  return prisma.place.findFirstOrThrow({ where: { id, ...demoFilter() }, select: { id: true, isDemo: true } });
}

/** Villes connues pour l'analyse d'intention, sans les villes des seules données fictives en production. */
export async function knownCities() {
  return (await prisma.place.findMany({ where: demoFilter(), distinct: ['city'], select: { city: true } })).map((c) => c.city);
}

export async function searchPlaces(params: SearchParams, sensitive?: NeedsInput) {
  const where: Prisma.PlaceWhereInput = { ...demoFilter(params.includeDemo, params.dataset) };
  if (params.city) where.city = { equals: params.city, mode: 'insensitive' };
  if (params.categories?.length) where.category = { in: params.categories };
  if (params.q) {
    where.OR = [
      { name: { contains: params.q, mode: 'insensitive' } },
      { description: { contains: params.q, mode: 'insensitive' } },
      { address: { contains: params.q, mode: 'insensitive' } },
    ];
  }
  if (params.lat != null && params.lng != null && params.radiusKm) {
    // Pré-filtre par boîte englobante (index lat/lng), puis distance exacte.
    const dLat = params.radiusKm / 111;
    const dLng = params.radiusKm / (111 * Math.cos((params.lat * Math.PI) / 180));
    where.latitude = { gte: params.lat - dLat, lte: params.lat + dLat };
    where.longitude = { gte: params.lng - dLng, lte: params.lng + dLng };
  }
  if (params.minLat != null && params.maxLat != null && params.minLng != null && params.maxLng != null) {
    where.latitude = { gte: params.minLat, lte: params.maxLat };
    where.longitude = { gte: params.minLng, lte: params.maxLng };
  }
  const rows = await prisma.place.findMany({ where, include: { attributes: true, reports: OPEN_REPORTS_INCLUDE }, take: 2000 });
  const origin = params.lat != null && params.lng != null ? { lat: params.lat, lng: params.lng } : undefined;
  let list = rows.map((p) => placeSummary(p, sensitive, origin));
  if (origin && params.radiusKm) list = list.filter((p) => (p.distanceKm ?? 0) <= params.radiusKm!);
  if (params.excludeUnmet) list = list.filter((p) => p.compatible);
  list.sort((a, b) => b.score - a.score || (a.distanceKm ?? 0) - (b.distanceKm ?? 0) || a.name.localeCompare(b.name));
  const offset = params.offset ?? 0;
  const limit = params.limit ?? 100;
  return { items: list.slice(offset, offset + limit), total: list.length, offset, limit };
}

export async function placeDetail(id: string, userId: string, sensitive?: NeedsInput) {
  const p = await prisma.place.findFirstOrThrow({
    where: { id, ...demoFilter() },
    include: {
      attributes: true,
      reviews: { orderBy: { createdAt: 'desc' }, take: 20, include: { user: { select: { displayName: true } } } },
      reports: { where: { status: 'OPEN' }, orderBy: { createdAt: 'desc' }, take: 20 },
      venueEvents: { where: { startsAt: { gte: new Date() } }, orderBy: { startsAt: 'asc' }, take: 10 },
      favorites: { where: { userId } },
      attributeChanges: { orderBy: { changedAt: 'desc' }, take: 10 },
    },
  });
  const ratings = p.reviews.map((r) => r.rating);
  const reportTypes = p.reports.map((r) => r.type);
  return {
    ...placeSummary(p, sensitive),
    description: p.description,
    phone: p.phone,
    website: p.website,
    source: p.source,
    license: p.license,
    collectedAt: p.collectedAt,
    photoUrls: p.photoUrls,
    photoCredit: p.photoCredit,
    history: p.attributeChanges.map((c) => ({ key: c.key, oldValue: c.oldValue, newValue: c.newValue, cause: c.cause, changedAt: c.changedAt })),
    attributes: serializeAttributes(p.attributes, new Date(), reportTypes),
    isFavorite: p.favorites.length > 0,
    rating: ratings.length ? Math.round((ratings.reduce((a, b) => a + b, 0) / ratings.length) * 10) / 10 : null,
    reviewCount: ratings.length,
    reviews: p.reviews.map((r) => ({
      id: r.id,
      rating: r.rating,
      accessibilityRating: r.accessibilityRating,
      comment: r.comment,
      createdAt: r.createdAt,
      author: r.user.displayName,
      mine: r.userId === userId,
    })),
    openReports: p.reports.map((r) => ({ id: r.id, type: r.type, description: r.description, createdAt: r.createdAt })),
    upcomingEvents: p.venueEvents,
  };
}
