import type { PlanContent } from '../planner/engine';
import { lastDay, SOURCES, type Source } from '../accesses/calc';

/** Équipements déclarés par la personne. Aucune valeur n'est mesurée par l'app, et aucune autonomie n'est garantie. */
export const KINDS = { electric_wheelchair: 'Fauteuil électrique', manual_wheelchair: 'Fauteuil manuel', scooter: 'Scooter', walking_aid: 'Aide à la marche', other: 'Autre équipement' } as const;
export type Kind = keyof typeof KINDS;
export interface Item {
  id: string;
  kind: Kind;
  name: string;
  model: string | null;
  /** Dimensions en configuration de transport. null : non renseigné. */
  widthCm: number | null;
  lengthCm: number | null;
  heightCm: number | null;
  weightKg: number | null;
  /** Passage nécessaire et marche franchissable : les deux critères qui jugent les lieux. */
  passageCm: number | null;
  stepCm: number | null;
  /** Distance que la personne fait d'habitude, dite par elle. */
  rangeKm: number | null;
  accessories: string[];
  charger: string | null;
  documents: { label: string; where: string | null }[];
  provider: { name: string; phone: string | null; hours: string | null } | null;
  dates: { label: string; on: string }[];
}
/** « guess » : prise supposée. Elle ne compte jamais. */
export type ChargeSource = Exclude<Source, 'feed'> | 'guess';
export interface Charge { id: string; placeId: string; label: string; available: 'yes' | 'no' | null; compatible: 'yes' | 'no' | null; source: ChargeSource; on: string; validUntil: string | null; note: string | null }
export type KitType = 'short' | 'evening' | 'trip';
export interface OutingNote { planId: string; kit: KitType | null; done: string[]; homeKm: number | null; tripKm: number | null; siteKm: number | null; marginKm: number | null }
export interface Content { items: Item[]; currentId: string | null; kits: Partial<Record<KitType, string[]>>; outings: OutingNote[]; charges: Charge[] }
export const EMPTY: Content = { items: [], currentId: null, kits: {}, outings: [], charges: [] };

export const KIT_LABEL: Record<KitType, string> = { short: 'Sortie courte', evening: 'Soirée', trip: 'Voyage' };
export const KIT_DEFAULT: Record<KitType, string[]> = {
  short: ['Téléphone chargé', 'Titre de transport', 'Numéro du prestataire'],
  evening: ['Téléphone chargé', 'Titre de transport', 'Numéro du prestataire', 'Éclairage ou réflecteurs', 'Vêtement chaud'],
  trip: ['Téléphone chargé et chargeur', 'Titres de transport', 'Numéro du prestataire', 'Dimensions et poids de l’équipement', 'Documents de l’équipement', 'Adaptateur ou rallonge'],
};
/** Liste du type de sortie, puis ce qui va avec l'équipement utilisé. */
export function kitLines(c: Content, type: KitType, item: Item | null) {
  const base = c.kits[type] ?? KIT_DEFAULT[type], extra = item ? [item.charger ? `Chargeur : ${item.charger}` : null, ...item.accessories].filter((x): x is string => !!x) : [];
  return [...new Set([...base, ...extra])];
}

export const num = (n: number) => String(Math.round(n * 10) / 10).replace('.', ',');
export const km = (n: number) => `${num(n)} km`;

export type DistanceField = 'homeKm' | 'tripKm' | 'siteKm';
interface Part { label: string; km: number | null; field: DistanceField | null; estimated: boolean }
export function distance(plan: Pick<PlanContent, 'travel'>, n: OutingNote, item: Item | null) {
  const t = plan.travel, parts: Part[] = [];
  const said = (field: DistanceField, label: string) => parts.push({ label, km: n[field], field, estimated: false });
  const walked = t?.method === 'calculated' ? [t.outbound, t.inbound].map((j) => (j ? j.legs.reduce((s, l) => s + (l.kind === 'walk' ? l.distanceM : 0), 0) / 1000 : null)) : [];
  if (t?.method === 'calculated' && walked[0] != null) {
    parts.push({ label: 'À rouler ou à marcher à l’aller', km: walked[0], field: null, estimated: true });
    if (walked[1] != null) parts.push({ label: 'À rouler ou à marcher au retour', km: walked[1], field: null, estimated: true });
    else said('tripKm', 'Retour, hors véhicule');
    said('homeKm', 'Entre chez vous et l’arrêt, aller et retour');
  } else said('tripKm', 'Trajet aller et retour, hors véhicule');
  said('siteKm', 'Sur place');
  const known = Math.round(parts.reduce((s, p) => s + (p.km ?? 0), 0) * 10) / 10, missing = parts.filter((p) => p.km === null);
  const range = item?.rangeKm ?? null, over = range === null ? null : Math.round((known + (n.marginKm ?? 0) - range) * 10) / 10;
  const [state, title]: ['ok' | 'no' | 'unknown', string] =
    over !== null && over > 0 ? ['no', `Dépasse de ${km(over)} la distance que vous avez notée`]
    : range === null ? ['unknown', 'Distance habituelle non notée']
    : missing.length ? ['unknown', `Distance incomplète : ${missing.length === 1 ? 'il manque une partie' : `il manque ${missing.length} parties`}`]
    : n.marginKm === null ? ['unknown', 'Marge à choisir']
    : ['ok', 'Tient dans la distance que vous avez notée'];
  return {
    state, title, parts, knownKm: known, missing: missing.map((p) => p.label), marginKm: n.marginKm, rangeKm: range,
    note: 'Le froid, les pentes et l’âge de la batterie changent la distance réelle. Rien n’est garanti, et un pourcentage de batterie ne dit pas une distance.',
  };
}

/** Une prise ne compte que si elle est documentée, encore valable ce jour-là et compatible avec le chargeur. */
export function judgeCharge(c: Charge, day: string, item: Item | null) {
  const no: string[] = [], unknown: string[] = [];
  if (c.available === 'no') no.push('Recharge refusée ou impossible');
  if (c.compatible === 'no') no.push('Incompatible avec votre chargeur');
  if (c.source === 'guess') unknown.push('Supposée : personne ne l’a confirmée');
  if (c.available === null) unknown.push('Accord du lieu inconnu');
  if (c.compatible === null) unknown.push('Compatibilité inconnue');
  if (item && !item.charger) unknown.push('Votre chargeur n’est pas décrit');
  if (c.source !== 'guess' && day > lastDay({ ...c, source: c.source })) unknown.push('Information à redemander');
  const state = no.length ? 'no' as const : unknown.length ? 'unknown' as const : 'ok' as const;
  return { ...c, state, reasons: [...no, ...unknown], sourceText: c.source === 'guess' ? 'Supposition' : SOURCES[c.source] };
}

export const sizeText = (i: Item) => {
  const d = [['largeur', i.widthCm], ['longueur', i.lengthCm], ['hauteur', i.heightCm]].filter((x) => x[1] != null).map(([l, v]) => `${l} ${num(v as number)} cm`);
  return [...d, ...(i.weightKg != null ? [`poids ${num(i.weightKg)} kg`] : [])].join(', ') || null;
};
