import { nancyOnly, realNancy } from '../../lib/catalogue';
import { Prisma, type Place, type AccessibilityAttribute, type PlaceCategory, type ReportType } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { config } from '../../config';
import { accessLevel, checkNeeds, hasEssentialUnknown, hasEssentialUnmet, haversineKm, matchScore, serializeAttributes, type Attr } from './accessibility';
import type { Sensitive } from '../profile/service';
import { freedomScore } from './score';
import { activeReports, isContested, openReports } from './reports';

type PlaceWithAttrs = Place & { attributes: AccessibilityAttribute[]; reports?: { type: ReportType }[] };
type NeedsInput = Pick<Sensitive, 'accessNeeds' | 'minDoorWidthCm'> & { essentialNeeds?: string[] | null; maxStepCm?: number | null };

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

const roundedKm = (origin: { lat: number; lng: number }, p: { latitude: number; longitude: number }) =>
  Math.round(haversineKm(origin.lat, origin.lng, p.latitude, p.longitude) * 10) / 10;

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
    compatible: !hasEssentialUnmet(checks) && (!nancyOnly() || (checks.some(c => c.essential) && !hasEssentialUnknown(checks) && checks.every(c => !c.essential || c.status === 'VERIFIED'))),
    score: matchScore(p.attributes, checks, now, reports),
    freedomScore: freedomScore(p.attributes, checks, now, reports),
    distanceKm: origin ? roundedKm(origin, p) : null,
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
  if (nancyOnly()) return dataset === 'demo' ? { id: { in: [] } } : realNancy;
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

/**
 * Villes connues pour l'analyse d'intention, sans les villes des seules données fictives en production.
 * Les noms les plus longs d'abord : « Tassin-la-Demi-Lune » ou « Métropole de Lyon » avant « Lyon ».
 */
export async function knownCities() {
  const rows = await prisma.place.groupBy({ by: ['city'], where: demoFilter() });
  return rows.map((c) => c.city).sort((a, b) => b.length - a.length || a.localeCompare(b));
}

/** Ce qu'il faut pour classer un lieu, et rien d'autre (dates en millisecondes). */
interface RankRow {
  id: string;
  name: string;
  latitude: number;
  longitude: number;
  attrs: [Attr['key'], string | null, Attr['status'], number | null, string | null, boolean, number | null, number][] | null;
  reports: ReportType[] | null;
}

const like = (q: string) => `%${q.replace(/[\\%_]/g, '\\$&')}%`;
const collator = new Intl.Collator();

/** Tous les lieux correspondant aux filtres, sans limite : tronquer avant de classer cachait les meilleurs résultats. */
async function rankRows(params: SearchParams) {
  const demo = demoFilter(params.includeDemo, params.dataset);
  if (demo.id) return [];
  const and = [Prisma.sql`TRUE`];
  if (nancyOnly()) and.push(Prisma.sql`lower(p."city") = 'nancy'`);
  if (demo.isDemo !== undefined) and.push(Prisma.sql`p."isDemo" = ${demo.isDemo}`);
  if (params.city) and.push(Prisma.sql`lower(p."city") = lower(${params.city})`);
  if (params.categories?.length) and.push(Prisma.sql`p."category" = ANY(${params.categories}::"PlaceCategory"[])`);
  if (params.q) {
    const q = like(params.q);
    and.push(Prisma.sql`(p."name" ILIKE ${q} OR p."description" ILIKE ${q} OR p."address" ILIKE ${q})`);
  }
  const between = (s: number, n: number, w: number, e: number) => Prisma.sql`p."latitude" BETWEEN ${s} AND ${n} AND p."longitude" BETWEEN ${w} AND ${e}`;
  if (params.minLat != null && params.maxLat != null && params.minLng != null && params.maxLng != null) {
    and.push(between(params.minLat, params.maxLat, params.minLng, params.maxLng));
  }
  if (params.lat != null && params.lng != null && params.radiusKm) {
    // Pré-filtre par boîte englobante (index lat/lng), puis distance exacte.
    const dLat = params.radiusKm / 111;
    const dLng = params.radiusKm / (111 * Math.cos((params.lat * Math.PI) / 180));
    and.push(between(params.lat - dLat, params.lat + dLat, params.lng - dLng, params.lng + dLng));
  }
  const ms = (c: string) => Prisma.raw(`(extract(epoch FROM a."${c}") * 1000)::bigint`);
  return prisma.$queryRaw<RankRow[]>`
    SELECT p."id", p."name", p."latitude", p."longitude",
      (SELECT json_agg(json_build_array(a."key", a."value", a."status", ${ms('verifiedAt')}, a."source", a."contested", ${ms('collectedAt')}, ${ms('updatedAt')}))
         FROM "AccessibilityAttribute" a WHERE a."placeId" = p."id" AND a."status" <> 'UNKNOWN') AS "attrs",
      (SELECT json_agg(r."type") FROM "Report" r WHERE r."placeId" = p."id" AND r."status" = 'OPEN' AND r."expiresAt" > now()) AS "reports"
    FROM "Place" p WHERE ${Prisma.join(and, ' AND ')}`;
}

export async function searchPlaces(params: SearchParams, sensitive?: NeedsInput) {
  const now = new Date();
  const date = (t: number | null) => (t === null ? null : new Date(t));
  const origin = params.lat != null && params.lng != null ? { lat: params.lat, lng: params.lng } : undefined;
  const ranked: { id: string; name: string; score: number; km: number }[] = [];
  for (const r of await rankRows(params)) {
    const km = origin ? roundedKm(origin, r) : 0;
    if (origin && params.radiusKm && km > params.radiusKm) continue;
    const attrs: Attr[] = (r.attrs ?? []).map(([key, value, status, verifiedAt, source, contested, collectedAt, updatedAt]) => ({
      key, value, status, source, contested, verifiedAt: date(verifiedAt), collectedAt: date(collectedAt), updatedAt: new Date(updatedAt),
    }));
    const reports = r.reports ?? [];
    const checks = sensitive ? checkNeeds(attrs, sensitive, now, reports) : [];
    if (params.excludeUnmet && hasEssentialUnmet(checks)) continue;
    ranked.push({ id: r.id, name: r.name, score: matchScore(attrs, checks, now, reports), km });
  }
  // À égalité parfaite (« Toilettes publiques »…), l'identifiant fixe l'ordre : aucune page ne répète ni n'oublie un lieu.
  ranked.sort((a, b) => b.score - a.score || a.km - b.km || collator.compare(a.name, b.name) || (a.id < b.id ? -1 : 1));
  const offset = params.offset ?? 0;
  const limit = params.limit ?? 100;
  const ids = ranked.slice(offset, offset + limit).map((r) => r.id);
  const rows = await prisma.place.findMany({ where: { id: { in: ids } }, include: { attributes: true, reports: openReports() } });
  const byId = new Map(rows.map((p) => [p.id, p]));
  const items = ids.flatMap((id) => (byId.has(id) ? [placeSummary(byId.get(id)!, sensitive, origin)] : []));
  return { items, total: ranked.length, offset, limit };
}

export async function placeDetail(id: string, userId: string, sensitive?: NeedsInput) {
  const p = await prisma.place.findFirstOrThrow({
    where: { id, ...demoFilter() },
    include: {
      attributes: true,
      reviews: { orderBy: { createdAt: 'desc' }, take: 20, include: { user: { select: { displayName: true } } } },
      // Les signalements ouverts influencent le statut effectif (ex. ascenseur en panne) ; expirés, ils ne comptent plus.
      reports: { where: activeReports(), orderBy: [{ observedOn: 'desc' }, { createdAt: 'desc' }], take: nancyOnly() ? undefined : 20, include: { denials: { select: { userId: true, observedOn: true } } } },
      venueEvents: { where: { ...(nancyOnly() ? { isDemo: false } : {}), startsAt: { gte: new Date() } }, orderBy: { startsAt: 'asc' }, take: 10 },
      favorites: { where: { userId } },
      attributeChanges: { orderBy: { changedAt: 'desc' }, take: 10 },
    },
  });
  const statements = nancyOnly() ? await prisma.contribution.findMany({
    where: { placeId: id, status: 'APPROVED', createdAt: { gt: new Date(Date.now() - 180 * 86400_000) } },
    select: { userId: true, key: true, value: true, createdAt: true },
  }) : [];
  const ratings = p.reviews.map((r) => r.rating);
  const reportTypes = p.reports.map((r) => r.type);
  // Texte libre : pour les autres, seulement après relecture ; l'auteur voit le sien avec son état. Note et type restent immédiats.
  const readable = (text: string | null, status: string, reason: string | null, mine: boolean) =>
    mine ? { text, state: text ? { textStatus: status, textReason: reason } : {} } : { text: status === 'APPROVED' ? text : null, state: {} };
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
    // Toujours un texte : les applications déjà installées n'acceptent pas une nouvelle valeur vide.
    history: p.attributeChanges.map((c) => ({ key: c.key, oldValue: c.oldValue, newValue: c.newValue ?? 'inconnu', cause: c.cause, changedAt: c.changedAt })),
    attributes: serializeAttributes(p.attributes, new Date(), reportTypes, statements),
    isFavorite: p.favorites.length > 0,
    rating: ratings.length ? Math.round((ratings.reduce((a, b) => a + b, 0) / ratings.length) * 10) / 10 : null,
    reviewCount: ratings.length,
    reviews: p.reviews.map((r) => {
      const { text, state } = readable(r.comment, r.commentStatus, r.commentReason, r.userId === userId);
      return {
        id: r.id,
        rating: r.rating,
        accessibilityRating: r.accessibilityRating,
        comment: text,
        ...state,
        createdAt: r.createdAt,
        author: r.user.displayName,
        mine: r.userId === userId,
      };
    }),
    openReports: p.reports.slice(0, 20).map((r) => {
      const { text, state } = readable(r.description, r.descriptionStatus, r.descriptionReason, r.userId === userId);
      return { id: r.id, type: r.type, description: text, ...state, mine: r.userId === userId, createdAt: r.createdAt,
        zone: r.zone, observedOn: r.observedOn.toISOString().slice(0, 10), temporary: r.temporary, expiresAt: r.expiresAt,
        // Combien de personnes disent la même chose, et si quelqu'un dit le contraire depuis.
        people: new Set(p.reports.filter((x) => x.type === r.type).map((x) => x.userId)).size,
        contested: isContested(r), deniedByMe: r.denials.some((d) => d.userId === userId) };
    }),
    upcomingEvents: p.venueEvents,
  };
}
