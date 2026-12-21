import type { ReportType } from '@prisma/client';
import { effective, NEED_KEY, reasonLabel, type Attr, type NeedCheck } from './accessibility';

/**
 * FREEDOM SCORE (V2)
 *
 * Deux mesures séparées, jamais fusionnées :
 *  - compatibilité : vos besoins sont-ils satisfaits par ce lieu ?
 *  - confiance : quelle est la fiabilité des informations utilisées ?
 *
 * Règles :
 *  - un besoin indispensable non satisfait rend le lieu « incompatible », score 0 : il n'est jamais
 *    compensé par d'autres points positifs ;
 *  - un besoin inconnu ne compte pas comme satisfait : il rend le résultat « incertain » ;
 *  - sans besoin déclaré, pas de score de compatibilité (on ne devine pas).
 */
export type Compatibility = 'compatible' | 'uncertain' | 'incompatible' | 'no_needs';

export interface ScoreFactor {
  need: string;
  label: string;
  essential: boolean;
  result: NeedCheck['result'];
  reliability: 'verified' | 'declared' | 'unknown';
  weight: number;
  /** Phrase d'explication, en français. */
  explanation: string;
}

export interface FreedomScore {
  compatibility: Compatibility;
  /** 0–100, null sans besoin déclaré. Toujours 0 si incompatible. */
  compatibilityScore: number | null;
  /** 0–100 : fiabilité des informations utilisées (indépendante de la compatibilité). */
  confidence: number;
  confidenceLabel: 'élevée' | 'moyenne' | 'faible';
  summary: string;
  factors: ScoreFactor[];
}

export const ESSENTIAL_WEIGHT = 3;
export const SECONDARY_WEIGHT = 1;
const RELIABILITY_VALUE = { verified: 1, declared: 0.6, unknown: 0 } as const;

const NEED_TO_ATTR: Record<string, string> = { ...NEED_KEY, wide_door: 'DOOR_WIDTH_CM' };

export function freedomScore(attrs: Attr[], checks: NeedCheck[], now = new Date(), openReports: ReportType[] = []): FreedomScore {
  const by = new Map(attrs.map((a) => [a.key as string, a]));
  const factors: ScoreFactor[] = checks.map((c) => {
    const key = NEED_TO_ATTR[c.need];
    const e = key ? effective(by.get(key as Attr['key']), now, openReports) : { status: 'unknown' as const, downgraded: false, reason: 'missing' as const };
    const reliability = e.status;
    const tag = c.essential ? 'indispensable' : 'secondaire';
    const src = reliability === 'verified' ? 'information vérifiée' : reliability === 'declared' ? `information déclarée${e.downgraded ? ' (vérification trop ancienne)' : ''}` : (reasonLabel(c.reason ?? 'missing') ?? 'information manquante');
    const explanation =
      c.result === 'met'
        ? `${c.label} (${tag}) : satisfait — ${src}.`
        : c.result === 'unmet'
          ? `${c.label} (${tag}) : non satisfait — ${src}.${c.essential ? ' Ce besoin indispensable rend le lieu incompatible, quels que soient les autres points.' : ''}`
          : `${c.label} (${tag}) : inconnu — ${src}. Non compté comme satisfait.`;
    return { need: c.need, label: c.label, essential: c.essential, result: c.result, reliability, weight: c.essential ? ESSENTIAL_WEIGHT : SECONDARY_WEIGHT, explanation };
  });

  const confidence = factors.length
    ? Math.round((factors.reduce((s, f) => s + RELIABILITY_VALUE[f.reliability] * f.weight, 0) / factors.reduce((s, f) => s + f.weight, 0)) * 100)
    : generalConfidence(attrs, now, openReports);
  const confidenceLabel = confidence >= 75 ? 'élevée' : confidence >= 40 ? 'moyenne' : 'faible';

  if (!factors.length) {
    return { compatibility: 'no_needs', compatibilityScore: null, confidence, confidenceLabel, summary: 'Aucun besoin renseigné : pas de score de compatibilité.', factors };
  }
  const essentialUnmet = factors.filter((f) => f.essential && f.result === 'unmet');
  if (essentialUnmet.length) {
    return {
      compatibility: 'incompatible',
      compatibilityScore: 0,
      confidence,
      confidenceLabel,
      summary: `Incompatible : ${essentialUnmet.map((f) => f.label.toLowerCase()).join(', ')}.`,
      factors,
    };
  }
  const total = factors.reduce((s, f) => s + f.weight, 0);
  const met = factors.filter((f) => f.result === 'met').reduce((s, f) => s + f.weight, 0);
  const score = Math.round((met / total) * 100);
  const unknown = factors.filter((f) => f.result === 'unknown');
  const compatibility: Compatibility = unknown.length ? 'uncertain' : 'compatible';
  const summary =
    compatibility === 'compatible'
      ? factors.some((f) => f.result === 'unmet')
        ? 'Compatible avec vos besoins indispensables ; un besoin secondaire n’est pas satisfait.'
        : 'Compatible avec tous vos besoins déclarés.'
      : `${unknown.length} besoin(s) à confirmer avant de partir.`;
  return { compatibility, compatibilityScore: score, confidence, confidenceLabel, summary, factors };
}

/** Sans besoin déclaré : fiabilité moyenne des informations principales du lieu. */
function generalConfidence(attrs: Attr[], now: Date, openReports: ReportType[]) {
  const keys = ['ENTRANCE_STEP_FREE', 'ACCESSIBLE_TOILET', 'DOOR_WIDTH_CM', 'ELEVATOR'] as const;
  const by = new Map(attrs.map((a) => [a.key, a]));
  return Math.round((keys.reduce((s, k) => s + RELIABILITY_VALUE[effective(by.get(k), now, openReports).status], 0) / keys.length) * 100);
}
