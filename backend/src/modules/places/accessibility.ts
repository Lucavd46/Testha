import type { AccessKey, AccessibilityAttribute, InfoStatus } from '@prisma/client';
import type { Sensitive } from '../profile/service';

export type AccessLevel = 'verified_accessible' | 'declared_accessible' | 'partial' | 'not_accessible' | 'unknown';

type Attr = Pick<AccessibilityAttribute, 'key' | 'value' | 'status' | 'verifiedAt' | 'source'>;

/** Au-delà, une information vérifiée est signalée comme « à revérifier ». */
export const STALE_AFTER_DAYS = 548; // ~18 mois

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

/** « partial » n'est jamais compté comme satisfait : il reste à confirmer. */
const isYes = (a?: Attr) => !!a && a.status !== 'UNKNOWN' && a.value === 'yes';
const isNo = (a?: Attr) => !!a && a.status !== 'UNKNOWN' && a.value === 'no';
const known = (a?: Attr) => !!a && a.status !== 'UNKNOWN' && a.value != null && a.value !== '';

export function isStale(a: Attr, now = new Date()) {
  return a.status === 'VERIFIED' && !!a.verifiedAt && now.getTime() - a.verifiedAt.getTime() > STALE_AFTER_DAYS * 86400_000;
}

/**
 * Niveau global. Règle d'or : on ne déclare JAMAIS un lieu accessible sans données suffisantes.
 * Sans information sur l'entrée, le niveau est « unknown ».
 */
export function accessLevel(attrs: Attr[]): AccessLevel {
  const by = new Map(attrs.map((a) => [a.key, a]));
  const entrance = by.get('ENTRANCE_STEP_FREE');
  const toilet = by.get('ACCESSIBLE_TOILET');
  if (!known(entrance)) return 'unknown';
  if (isNo(entrance)) return 'not_accessible';
  if (entrance!.value === 'yes' && toilet?.value === 'yes' && known(toilet)) {
    const allVerified = entrance!.status === 'VERIFIED' && toilet.status === 'VERIFIED' && !isStale(entrance!) && !isStale(toilet);
    return allVerified ? 'verified_accessible' : 'declared_accessible';
  }
  return 'partial';
}

export type NeedCheck = { need: string; label: string; result: 'met' | 'unmet' | 'unknown'; status: InfoStatus | null };

const NEED_LABELS: Record<string, string> = {
  step_free_entrance: 'Entrée sans marche',
  accessible_toilet: 'Toilettes adaptées',
  elevator: 'Ascenseur',
  wide_door: 'Porte assez large',
  pmr_parking: 'Stationnement PMR',
  pmr_seating: 'Places PMR',
  companion_allowed: 'Accompagnement possible',
  quiet_space: 'Espace calme',
  rest_seating: 'Assises de repos',
};

/** Confronte les besoins déclarés par l'utilisateur aux informations du lieu. */
export function checkNeeds(attrs: Attr[], sensitive: Pick<Sensitive, 'accessNeeds' | 'minDoorWidthCm'>): NeedCheck[] {
  const by = new Map(attrs.map((a) => [a.key, a]));
  const simple = (need: string, key: AccessKey): NeedCheck => {
    const a = by.get(key);
    return {
      need,
      label: NEED_LABELS[need] ?? need,
      result: isYes(a) ? 'met' : isNo(a) ? 'unmet' : 'unknown',
      status: known(a) ? a!.status : null,
    };
  };
  const out: NeedCheck[] = [];
  for (const need of sensitive.accessNeeds) {
    switch (need) {
      case 'step_free_entrance': out.push(simple(need, 'ENTRANCE_STEP_FREE')); break;
      case 'accessible_toilet': out.push(simple(need, 'ACCESSIBLE_TOILET')); break;
      case 'elevator': out.push(simple(need, 'ELEVATOR')); break;
      case 'pmr_parking': out.push(simple(need, 'PMR_PARKING')); break;
      case 'pmr_seating': out.push(simple(need, 'PMR_SEATING')); break;
      case 'companion_allowed': out.push(simple(need, 'COMPANION_POLICY')); break;
      case 'wide_door': {
        const a = by.get('DOOR_WIDTH_CM');
        const width = known(a) ? Number(a!.value) : NaN;
        const min = sensitive.minDoorWidthCm ?? 80;
        out.push({
          need,
          label: `${NEED_LABELS[need]} (≥ ${min} cm)`,
          result: Number.isFinite(width) ? (width >= min ? 'met' : 'unmet') : 'unknown',
          status: known(a) ? a!.status : null,
        });
        break;
      }
      default:
        // Besoin non couvert par les données actuelles : toujours « inconnu », jamais supposé.
        out.push({ need, label: NEED_LABELS[need] ?? need, result: 'unknown', status: null });
    }
  }
  return out;
}

/** Score de correspondance utilisé pour classer les lieux (plus haut = mieux). */
export function matchScore(attrs: Attr[], checks: NeedCheck[]) {
  let score = 0;
  for (const c of checks) {
    if (c.result === 'met') score += c.status === 'VERIFIED' ? 3 : 2;
    else if (c.result === 'unmet') score -= 10;
    else score -= 1;
  }
  const level = accessLevel(attrs);
  score += { verified_accessible: 3, declared_accessible: 2, partial: 0, unknown: -1, not_accessible: -5 }[level];
  return score;
}

export function serializeAttributes(attrs: Attr[]) {
  const by = new Map(attrs.map((a) => [a.key, a]));
  return (Object.keys(ACCESS_KEY_LABELS) as AccessKey[]).map((key) => {
    const a = by.get(key);
    return {
      key,
      label: ACCESS_KEY_LABELS[key],
      value: a && a.status !== 'UNKNOWN' ? a.value : null,
      status: (a && known(a) ? a.status : 'UNKNOWN') as InfoStatus,
      source: a?.source ?? null,
      verifiedAt: a?.verifiedAt ?? null,
      stale: a ? isStale(a) : false,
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
