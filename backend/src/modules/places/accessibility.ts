import { nancyOnly } from '../../lib/catalogue';
import type { AccessKey, AccessibilityAttribute, InfoStatus, ReportType } from '@prisma/client';
import type { Sensitive } from '../profile/service';

export type AccessLevel = 'verified_accessible' | 'declared_accessible' | 'partial' | 'not_accessible' | 'unknown';

export type Attr = Pick<AccessibilityAttribute, 'key' | 'value' | 'status' | 'verifiedAt' | 'source'> &
  Partial<Pick<AccessibilityAttribute, 'contested' | 'collectedAt' | 'updatedAt'>>;

/** Au-delà, une information vérifiée n'est plus considérée comme vérifiée (~18 mois). */
export const STALE_AFTER_DAYS = 548;
/** Au-delà, une information seulement déclarée est considérée comme inconnue (3 ans). */
export const DECLARED_OUTDATED_DAYS = 1095;

export const ACCESS_KEY_LABELS: Record<AccessKey, string> = {
  ENTRANCE_STEP_FREE: 'Entrée de plain-pied',
  STEPS_COUNT: 'Nombre de marches',
  DOOR_WIDTH_CM: 'Largeur de porte (cm)',
  ELEVATOR: 'Ascenseur',
  ACCESSIBLE_TOILET: 'Toilettes adaptées',
  INTERIOR_CIRCULATION: 'Circulation intérieure',
  PMR_PARKING: 'Stationnement PMR',
  COMPANION_POLICY: "Conditions d'accompagnement",
  PMR_SEATING: 'Places PMR',
};

export type Reliability = 'verified' | 'declared' | 'unknown';
export type UnknownReason = 'missing' | 'contested' | 'outdated' | 'reported_issue' | 'opposed' | 'partial' | null;

export interface Effective {
  status: Reliability;
  value: string | null;
  reason: UnknownReason;
  /** Vérifiée mais sans date, ou vérifiée il y a trop longtemps : rétrogradée en « déclarée ». */
  downgraded: boolean;
}

const DAY = 86400_000;

// Délais de réexamen de la bêta. Une échéance ne garantit jamais la disponibilité.
export const reviewDays: Record<AccessKey, number> = {
  ELEVATOR: 7, ACCESSIBLE_TOILET: 30, PMR_PARKING: 30, PMR_SEATING: 30,
  COMPANION_POLICY: 30, INTERIOR_CIRCULATION: 90, ENTRANCE_STEP_FREE: 180,
  STEPS_COUNT: 180, DOOR_WIDTH_CM: 180,
};
export function evidence(a?: Attr) {
  const date = a?.status === 'VERIFIED' ? a.verifiedAt : a?.collectedAt;
  const dated = date && Number.isFinite(date.getTime()) ? date : null;
  return {
    observedAt: a?.status === 'VERIFIED' ? dated : null,
    expiresAt: a && dated ? new Date(dated.getTime() + reviewDays[a.key] * DAY) : null,
  };
}

export function evidenceIssue(a: Attr, now: Date, reports: ReportType[]): string | null {
  if (a.contested) return 'Information contestée';
  if (!a.source?.trim() || /^(unknown|inconnue?|n\/a|source inconnue)$/i.test(a.source.trim())) return 'Source manquante';
  if (!a.value?.trim() || /^(unknown|inconnue?|n\/a)$/i.test(a.value.trim())) return 'Valeur inconnue';
  if (a.key === 'STEPS_COUNT' && !/^\d+$/.test(a.value)) return 'Nombre de marches imprécis';
  if (a.key === 'DOOR_WIDTH_CM' && !(Number.isFinite(Number(a.value)) && Number(a.value) > 0)) return 'Largeur imprécise';
  if (a.key !== 'COMPANION_POLICY' && a.key !== 'STEPS_COUNT' && a.key !== 'DOOR_WIDTH_CM' &&
      !['yes', 'no', 'partial'].includes(a.value)) return 'Valeur non reconnue';
  // Un obstacle déclaré ne s'efface pas faute de date : le taire ferait proposer un lieu à marches.
  if (a.value === 'no' || (a.key === 'STEPS_COUNT' && Number(a.value) > 0)) return null;
  // Acceslibre ne date pas chaque information : elle reste « Déclaré, sans date », jamais confirmée ni vérifiée.
  if (a.status === 'DECLARED' && !a.collectedAt) return blockedByReport(a, reports);
  const date = a.status === 'VERIFIED' ? a.verifiedAt : a.collectedAt;
  const { expiresAt } = evidence(a);
  if (!date || !expiresAt) return 'Date manquante';
  if (date > now) return 'Date future';
  if (now >= expiresAt) return 'Information périmée';
  return blockedByReport(a, reports);
}
const blockedByReport = (a: Attr, reports: ReportType[]) =>
  a.value !== 'no' && reports.some(r => ['INACCURATE_INFO', 'WORKS', 'OBSTACLE', 'CLOSED'].includes(r)) ? 'Signalement ouvert' : null;

type Statement = { userId: string; key: AccessKey; value: string; createdAt: Date };
// Deux contributeurs distincts après modération. Aucun identifiant ne sort de ce calcul.
export function confirmationExpiry(a: Attr, statements: Statement[], now: Date) {
  if (a.status !== 'DECLARED' || !a.collectedAt || evidenceIssue(a, now, [])) return null;
  const recent = statements.filter(s => s.key === a.key && s.createdAt <= now &&
    s.createdAt.getTime() > now.getTime() - reviewDays[a.key] * DAY);
  if (recent.some(s => s.value !== a.value)) return null;
  const accounts = new Set<string>();
  for (const s of recent.sort((x, y) => y.createdAt.getTime() - x.createdAt.getTime())) {
    accounts.add(s.userId);
    if (accounts.size === 2) return new Date(Math.min(s.createdAt.getTime(), a.collectedAt.getTime()) + reviewDays[a.key] * DAY);
  }
  return null;
}

/**
 * Statut réellement utilisable d'une information, en tenant compte de son âge,
 * de l'absence de date, des contradictions et des signalements ouverts.
 */
export function effective(a: Attr | undefined, now = new Date(), openReports: ReportType[] = []): Effective {
  if (!a || a.status === 'UNKNOWN' || a.value == null || a.value === '') return { status: 'unknown', value: null, reason: 'missing', downgraded: false };
  if (a.contested) return { status: 'unknown', value: null, reason: 'contested', downgraded: false };
  // Une panne signalée ne fait pas disparaître un « pas d'ascenseur » : elle ne retire que ce qui était favorable.
  if (a.key === 'ELEVATOR' && a.value !== 'no' && openReports.includes('ELEVATOR_OUT_OF_ORDER')) return { status: 'unknown', value: null, reason: 'reported_issue', downgraded: false };
  if (nancyOnly()) {
    const issue = evidenceIssue(a, now, openReports);
    if (issue) return { status: 'unknown', value: null, reason: issue === 'Information périmée' ? 'outdated' :
      issue === 'Signalement ouvert' ? 'reported_issue' : 'missing', downgraded: false };
  }
  if (a.status === 'VERIFIED') {
    if (!a.verifiedAt) return { status: 'declared', value: a.value, reason: null, downgraded: true };
    if (now.getTime() - a.verifiedAt.getTime() > STALE_AFTER_DAYS * DAY) return { status: 'declared', value: a.value, reason: null, downgraded: true };
    return { status: 'verified', value: a.value, reason: null, downgraded: false };
  }
  const dated = a.collectedAt ?? a.updatedAt ?? null;
  if (dated && now.getTime() - dated.getTime() > DECLARED_OUTDATED_DAYS * DAY) return { status: 'unknown', value: null, reason: 'outdated', downgraded: false };
  return { status: 'declared', value: a.value, reason: null, downgraded: false };
}

/**
 * Information utilisable du lieu, entrée et nombre de marches confrontés l'un à l'autre :
 *  - des marches renseignées et rien de sûr sur l'entrée : l'entrée n'est pas de plain-pied ;
 *  - « de plain-pied » ET des marches : contradiction, donc inconnu ;
 *  - zéro marche ne prouve pas une entrée de plain-pied (seuil, pente) : rien n'est déduit.
 */
export function effectiveOf(attrs: Attr[], key: AccessKey, now = new Date(), openReports: ReportType[] = []): Effective {
  const e = effective(attrs.find((a) => a.key === key), now, openReports);
  if (key !== 'ENTRANCE_STEP_FREE' || e.value === 'no' || e.reason === 'contested') return e;
  const steps = effective(attrs.find((a) => a.key === 'STEPS_COUNT'), now, openReports);
  if (steps.status === 'unknown' || !(Number(steps.value) > 0)) return e;
  if (e.value === 'yes') return { status: 'unknown', value: null, reason: 'contested', downgraded: false };
  return e.status === 'unknown' ? { ...steps, value: 'no' } : e;
}

/** Modes de déplacement pour lesquels une marche ou un arrêt non accessible arrête la sortie. */
export const WHEELCHAIR_MODES = ['manual_wheelchair', 'electric_wheelchair', 'scooter'];
export const usesWheelchair = (modes: string[]) => modes.some((m) => WHEELCHAIR_MODES.includes(m));
/** Marches et arrêts non accessibles à éviter : en fauteuil, ou besoin déclaré d'entrée sans marche ou d'ascenseur. */
export const needsStepFree = (p: { mobilityModes: string[]; sensitive: { accessNeeds: string[] } }) =>
  usesWheelchair(p.mobilityModes) || p.sensitive.accessNeeds.some((n) => n === 'step_free_entrance' || n === 'elevator');
/** « Je suis en fauteuil… » dit dans une envie ou au Copilot. */
export const saysWheelchair = (text: string) => /\b(fauteuils?|pmr)\b/i.test(text);

export function isStale(a: Attr, now = new Date()) {
  return effective(a, now).downgraded || effective(a, now).reason === 'outdated';
}

/**
 * Niveau global. Règle d'or : on ne déclare JAMAIS un lieu accessible sans données suffisantes.
 * Un signalement « information inexacte » ouvert empêche le niveau « vérifié ».
 */
export function accessLevel(attrs: Attr[], now = new Date(), openReports: ReportType[] = []): AccessLevel {
  const entrance = effectiveOf(attrs, 'ENTRANCE_STEP_FREE', now, openReports);
  const toilet = effectiveOf(attrs, 'ACCESSIBLE_TOILET', now, openReports);
  if (entrance.status === 'unknown') return 'unknown';
  if (entrance.value === 'no') return 'not_accessible';
  if (entrance.value === 'yes' && toilet.status !== 'unknown' && toilet.value === 'yes') {
    const verified = entrance.status === 'verified' && toilet.status === 'verified' && !openReports.includes('INACCURATE_INFO');
    return verified ? 'verified_accessible' : 'declared_accessible';
  }
  return 'partial';
}

export type NeedCheck = {
  need: string;
  label: string;
  result: 'met' | 'unmet' | 'unknown';
  status: InfoStatus | null;
  essential: boolean;
  reason: UnknownReason;
  /** Réponse privée notée par la personne (planner/answers.ts) : jamais une donnée publique ni « vérifiée ». */
  note?: { text: string; conditions: string | null; access: string | null };
};

export const NEED_LABELS: Record<string, string> = {
  step_free_entrance: 'Entrée sans marche',
  accessible_toilet: 'Toilettes adaptées',
  elevator: 'Ascenseur',
  wide_door: 'Porte assez large',
  pmr_parking: 'Stationnement PMR',
  pmr_seating: 'Places PMR',
  companion_allowed: 'Accompagnement possible',
  quiet_space: 'Espace calme',
  rest_seating: 'Assises de repos',
  max_step: 'Marche ou seuil',
};

export const NEED_KEY: Record<string, AccessKey> = {
  step_free_entrance: 'ENTRANCE_STEP_FREE',
  accessible_toilet: 'ACCESSIBLE_TOILET',
  elevator: 'ELEVATOR',
  pmr_parking: 'PMR_PARKING',
  pmr_seating: 'PMR_SEATING',
  companion_allowed: 'COMPANION_POLICY',
};

const toInfo = (e: Effective): InfoStatus | null => (e.status === 'verified' ? 'VERIFIED' : e.status === 'declared' ? 'DECLARED' : null);

/** Besoins indispensables : par défaut, tous les besoins déclarés le sont. */
export function essentialSet(sensitive: Pick<Sensitive, 'accessNeeds'> & { essentialNeeds?: string[] | null }) {
  return new Set(sensitive.essentialNeeds ?? sensitive.accessNeeds);
}

/** Confronte les besoins déclarés par l'utilisateur aux informations du lieu. */
export function checkNeeds(
  attrs: Attr[],
  sensitive: Pick<Sensitive, 'accessNeeds' | 'minDoorWidthCm'> & { essentialNeeds?: string[] | null; maxStepCm?: number | null },
  now = new Date(),
  openReports: ReportType[] = [],
): NeedCheck[] {
  const essential = essentialSet(sensitive);
  // Une largeur minimale saisie compte même si « Portes larges » n'est pas coché : le fauteuil ne passerait pas.
  const needs: string[] = [...sensitive.accessNeeds];
  if (sensitive.minDoorWidthCm != null && !needs.includes('wide_door')) {
    needs.push('wide_door');
    essential.add('wide_door');
  }
  if (sensitive.maxStepCm != null) {
    needs.push('max_step');
    essential.add('max_step');
  }
  return needs.map((need): NeedCheck => {
    const base = { need, label: NEED_LABELS[need] ?? need, essential: essential.has(need) };
    if (need === 'wide_door') {
      const e = effectiveOf(attrs, 'DOOR_WIDTH_CM', now, openReports);
      const width = e.status !== 'unknown' ? Number(e.value) : NaN;
      const min = sensitive.minDoorWidthCm ?? 80;
      return {
        ...base,
        label: `${NEED_LABELS[need]} (≥ ${min} cm)`,
        result: Number.isFinite(width) ? (width >= min ? 'met' : 'unmet') : 'unknown',
        status: toInfo(e),
        reason: Number.isFinite(width) ? null : e.reason ?? 'missing',
      };
    }
    if (need === 'max_step') {
      // Aucune source publique ne donne une hauteur : seule une entrée de plain-pied suffit, le reste se demande.
      const e = effectiveOf(attrs, 'ENTRANCE_STEP_FREE', now, openReports);
      const flat = e.status !== 'unknown' && e.value === 'yes';
      return { ...base, label: `${NEED_LABELS[need]} (≤ ${sensitive.maxStepCm} cm)`, result: flat ? 'met' : 'unknown', status: flat ? toInfo(e) : null, reason: flat ? null : e.reason ?? 'missing' };
    }
    const key = NEED_KEY[need];
    if (!key) return { ...base, result: 'unknown', status: null, reason: 'missing' }; // non couvert : jamais supposé
    const e = effectiveOf(attrs, key, now, openReports);
    // « partiel » n'est jamais compté comme satisfait.
    const result = e.status === 'unknown' ? 'unknown' : e.value === 'yes' ? 'met' : e.value === 'no' ? 'unmet' : 'unknown';
    return { ...base, result, status: toInfo(e), reason: e.reason };
  });
}

/** Un lieu est incompatible si un besoin indispensable est explicitement non satisfait. */
export const hasEssentialUnmet = (checks: NeedCheck[]) => checks.some((c) => c.essential && c.result === 'unmet');
export const hasEssentialUnknown = (checks: NeedCheck[]) => checks.some((c) => c.essential && c.result === 'unknown');

/** Score de correspondance utilisé pour classer les lieux (plus haut = mieux). */
export function matchScore(attrs: Attr[], checks: NeedCheck[], now = new Date(), openReports: ReportType[] = []) {
  let score = 0;
  for (const c of checks) {
    if (c.result === 'met') score += c.status === 'VERIFIED' ? 3 : 2;
    else if (c.result === 'unmet') score -= c.essential ? 1000 : 10;
    else score -= 1;
  }
  const level = accessLevel(attrs, now, openReports);
  score += { verified_accessible: 3, declared_accessible: 2, partial: 0, unknown: -1, not_accessible: -5 }[level];
  return score;
}

const REASON_LABEL: Record<Exclude<UnknownReason, null>, string> = {
  missing: 'information manquante',
  contested: 'information contredite, à revérifier',
  outdated: 'information trop ancienne',
  reported_issue: 'problème signalé récemment',
  opposed: 'deux informations opposées, à revérifier',
  partial: 'réponse partielle, à préciser',
};
export const reasonLabel = (r: UnknownReason) => (r ? REASON_LABEL[r] : null);

export function serializeAttributes(attrs: Attr[], now = new Date(), openReports: ReportType[] = [], statements: Statement[] = []) {
  const by = new Map(attrs.map((a) => [a.key, a]));
  return (Object.keys(ACCESS_KEY_LABELS) as AccessKey[]).map((key) => {
    const a = by.get(key);
    const e = effectiveOf(attrs, key, now, openReports);
    const confirmedUntil = a && e.status === 'declared' ? confirmationExpiry(a, statements, now) : null;
    return {
      key,
      label: ACCESS_KEY_LABELS[key],
      value: e.value,
      status: (e.status === 'verified' ? 'VERIFIED' : e.status === 'declared' ? 'DECLARED' : 'UNKNOWN') as InfoStatus,
      source: a?.source ?? null,
      verifiedAt: a?.verifiedAt ?? null,
      collectedAt: a?.collectedAt ?? null,
      stale: e.downgraded || e.reason === 'outdated',
      contested: e.reason === 'contested' || e.reason === 'reported_issue',
      unknownReason: reasonLabel(e.reason),
      ...(nancyOnly() ? {
        ...evidence(a),
        ...(confirmedUntil ? { expiresAt: confirmedUntil } : {}),
        confidence: e.status === 'verified' ? 'VERIFIED' : e.status === 'unknown' ? 'UNKNOWN'
          : confirmedUntil ? 'CONFIRMED' : 'DECLARED',
        evidenceReason: e.status !== 'unknown' ? null : (a && e.reason === 'missing' ? evidenceIssue(a, now, openReports) : null) ?? reasonLabel(e.reason),
      } : {}),
    };
  });
}

export function haversineKm(lat1: number, lon1: number, lat2: number, lon2: number) {
  const R = 6371;
  const dLat = ((lat2 - lat1) * Math.PI) / 180;
  const dLon = ((lon2 - lon1) * Math.PI) / 180;
  const s = Math.sin(dLat / 2) ** 2 + Math.cos((lat1 * Math.PI) / 180) * Math.cos((lat2 * Math.PI) / 180) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(s));
}
