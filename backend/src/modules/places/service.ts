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
  /** Exclure les lieux qui contredisent un besoin indispensable (les inconnus restent, signalés). */
  excludeUnmet?: boolean;
  /** Inclure les données de démonstration (défaut : selon la configuration). */
  includeDemo?: boolean;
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

export function demoFilter(includeDemo?: boolean): Prisma.PlaceWhereInput {
  return (includeDemo ?? config.SHOW_DEMO_DATA) ? {} : { isDemo: false };
}

export async function searchPlaces(params: SearchParams, sensitive?: NeedsInput) {
  const where: Prisma.PlaceWhereInput = { ...demoFilter(params.includeDemo) };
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
  const p = await prisma.place.findUniqueOrThrow({
    where: { id },
    include: {
      attributes: true,
      reviews: { orderBy: { createdAt: 'desc' }, take: 20, include: { user: { select: { displayName: true } } } },
      reports: { where: { status: 'OPEN' }, orderBy: { createdAt: 'desc' }, take: 20 },
      venueEvents: { where: { startsAt: { gte: new Date() } }, orderBy: { startsAt: 'asc' }, take: 10 },
      favorites: { where: { userId } },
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
