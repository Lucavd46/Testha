import type { Place, AccessibilityAttribute, PlaceCategory, Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { accessLevel, checkNeeds, haversineKm, matchScore, serializeAttributes } from './accessibility';
import type { Sensitive } from '../profile/service';

type PlaceWithAttrs = Place & { attributes: AccessibilityAttribute[] };

export interface SearchParams {
  q?: string;
  city?: string;
  categories?: PlaceCategory[];
  lat?: number;
  lng?: number;
  radiusKm?: number;
  /** Exclure les lieux qui ne satisfont pas un besoin déclaré (les inconnus restent, signalés). */
  excludeUnmet?: boolean;
  limit?: number;
}

export function placeSummary(p: PlaceWithAttrs, sensitive?: Pick<Sensitive, 'accessNeeds' | 'minDoorWidthCm'>, origin?: { lat: number; lng: number }) {
  const checks = sensitive ? checkNeeds(p.attributes, sensitive) : [];
  return {
    id: p.id,
    name: p.name,
    category: p.category,
    address: p.address,
    city: p.city,
    latitude: p.latitude,
    longitude: p.longitude,
    isDemo: p.isDemo,
    photoUrl: p.photoUrls[0] ?? null,
    accessLevel: accessLevel(p.attributes),
    needs: checks,
    score: matchScore(p.attributes, checks),
    distanceKm: origin ? Math.round(haversineKm(origin.lat, origin.lng, p.latitude, p.longitude) * 10) / 10 : null,
  };
}
export type PlaceSummary = ReturnType<typeof placeSummary>;

export async function searchPlaces(params: SearchParams, sensitive?: Sensitive) {
  const where: Prisma.PlaceWhereInput = {};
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
    // Pré-filtre par boîte englobante, puis distance exacte.
    const dLat = params.radiusKm / 111;
    const dLng = params.radiusKm / (111 * Math.cos((params.lat * Math.PI) / 180));
    where.latitude = { gte: params.lat - dLat, lte: params.lat + dLat };
    where.longitude = { gte: params.lng - dLng, lte: params.lng + dLng };
  }
  const rows = await prisma.place.findMany({ where, include: { attributes: true }, take: 500 });
  const origin = params.lat != null && params.lng != null ? { lat: params.lat, lng: params.lng } : undefined;
  let list = rows.map((p) => placeSummary(p, sensitive, origin));
  if (origin && params.radiusKm) list = list.filter((p) => (p.distanceKm ?? 0) <= params.radiusKm!);
  if (params.excludeUnmet) list = list.filter((p) => !p.needs.some((n) => n.result === 'unmet'));
  list.sort((a, b) => b.score - a.score || (a.distanceKm ?? 0) - (b.distanceKm ?? 0) || a.name.localeCompare(b.name));
  return list.slice(0, params.limit ?? 100);
}

export async function placeDetail(id: string, userId: string, sensitive?: Sensitive) {
  const p = await prisma.place.findUniqueOrThrow({
    where: { id },
    include: {
      attributes: true,
      reviews: { orderBy: { createdAt: 'desc' }, take: 20, include: { user: { select: { displayName: true } } } },
      reports: { where: { status: 'OPEN' }, orderBy: { createdAt: 'desc' }, take: 10 },
      venueEvents: { where: { startsAt: { gte: new Date() } }, orderBy: { startsAt: 'asc' }, take: 10 },
      favorites: { where: { userId } },
    },
  });
  const ratings = p.reviews.map((r) => r.rating);
  return {
    ...placeSummary(p, sensitive),
    description: p.description,
    phone: p.phone,
    website: p.website,
    source: p.source,
    photoUrls: p.photoUrls,
    attributes: serializeAttributes(p.attributes),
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
