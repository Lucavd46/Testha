/**
 * Vérifier une chambre avant de la réserver : lecture ligne par ligne de ce qui est connu.
 *
 *  - ce qui vaut pour l'immeuble (rue, entrée, ascenseur) est commun aux chambres ; une mesure de chambre ne sert qu'à elle ;
 *  - les seuils sont ceux de la personne. Sans seuil, une mesure est montrée sans verdict ;
 *  - une photo ne donne jamais une mesure, et ce qu'on y voit reste à confirmer ;
 *  - deux informations qui se contredisent ne se départagent pas toutes seules.
 */
export type Scope = 'building' | 'room';
export type Kind = 'min' | 'max' | 'yes' | 'side';
export interface Criterion {
  key: string;
  scope: Scope;
  kind: Kind;
  label: string;
  /** Question neutre : elle ne dit rien de la personne. */
  question: string;
  /** Mesure plausible, en millimètres : au-delà, l'unité est sans doute fausse. */
  range?: [number, number];
  /** Repère du profil repris par défaut. */
  profile?: 'door' | 'step';
}
const DOOR: [number, number] = [300, 2500];
const SILL: [number, number] = [0, 500];
export const CATALOG: Criterion[] = [
  { key: 'street_path', scope: 'building', kind: 'yes', label: 'Chemin sans marche depuis la rue', question: 'peut-on aller de la rue à la réception sans aucune marche ?' },
  { key: 'entrance_width', scope: 'building', kind: 'min', label: 'Largeur de l’entrée', question: 'quelle est la largeur de passage de l’entrée, porte ouverte, en cm ?', range: DOOR, profile: 'door' },
  { key: 'entrance_sill', scope: 'building', kind: 'max', label: 'Seuil de l’entrée', question: 'quelle est la hauteur du seuil de l’entrée, en cm ?', range: SILL, profile: 'step' },
  { key: 'lift', scope: 'building', kind: 'yes', label: 'Ascenseur utilisable', question: 'l’ascenseur est-il en service, et va-t-il de la réception aux chambres ?' },
  { key: 'lift_door', scope: 'building', kind: 'min', label: 'Largeur de porte de l’ascenseur', question: 'quelle est la largeur de passage de la porte de l’ascenseur, en cm ?', range: DOOR, profile: 'door' },
  { key: 'lift_depth', scope: 'building', kind: 'min', label: 'Profondeur de l’ascenseur', question: 'quelle est la profondeur intérieure de l’ascenseur, en cm ?', range: [300, 5000] },
  { key: 'door_width', scope: 'room', kind: 'min', label: 'Passage utile de la porte', question: 'quelle est la largeur de passage de la porte, une fois ouverte, en cm ?', range: DOOR, profile: 'door' },
  { key: 'door_sill', scope: 'room', kind: 'max', label: 'Seuil de la porte', question: 'quelle est la hauteur du seuil de la porte, en cm ?', range: SILL, profile: 'step' },
  { key: 'turning', scope: 'room', kind: 'min', label: 'Place pour tourner', question: 'quel est le diamètre libre au sol, sans déplacer de meuble, en cm ?', range: [300, 5000] },
  { key: 'bed_side', scope: 'room', kind: 'side', label: 'Côté libre du lit', question: 'quel côté du lit est libre quand on y est allongé sur le dos : gauche, droit, ou les deux ?' },
  { key: 'bed_space', scope: 'room', kind: 'min', label: 'Largeur libre à côté du lit', question: 'quelle largeur est libre à côté du lit, en cm ?', range: [0, 5000] },
  { key: 'under_bed', scope: 'room', kind: 'min', label: 'Espace sous le lit', question: 'quelle est la hauteur libre sous le lit, en cm ?', range: [0, 1000] },
  { key: 'bath_width', scope: 'room', kind: 'min', label: 'Largeur de porte de la salle d’eau', question: 'quelle est la largeur de passage de la porte de la salle d’eau, en cm ?', range: DOOR, profile: 'door' },
  { key: 'bath_sill', scope: 'room', kind: 'max', label: 'Seuil de la salle d’eau', question: 'quelle est la hauteur du seuil de la salle d’eau, en cm ?', range: SILL, profile: 'step' },
  { key: 'shower', scope: 'room', kind: 'yes', label: 'Douche sans marche', question: 'la douche est-elle de plain-pied, sans marche ni rebord ?' },
  { key: 'socket', scope: 'room', kind: 'yes', label: 'Prise accessible près du lit', question: 'y a-t-il une prise libre et atteignable depuis le lit ?' },
];

export const SOURCES = { measured: 'Mesuré par vous', seen: 'Vu sur place', phone: 'Hôtel, par téléphone', email: 'Hôtel, par écrit', website: 'Site de l’hôtel', review: 'Avis d’un client', photo: 'Photo seule', place: 'Fiche Explorer', other: 'Autre source' } as const;
export type Source = keyof typeof SOURCES;
export type Side = 'left' | 'right' | 'both';
export interface Fact {
  id: string;
  key: string;
  /** null : vaut pour l'immeuble. */
  roomId: string | null;
  /** Millimètres, « yes », « no », ou un côté. */
  value: number | 'yes' | 'no' | Side;
  /** Telle que donnée : 82,5 cm ou 825 mm. */
  given: { value: number; unit: 'cm' | 'mm' } | null;
  source: Source;
  /** Qui l'a dit : « Accueil, Claire ». */
  by: string | null;
  note: string | null;
  /** Jour de l'information (AAAA-MM-JJ). */
  on: string;
  /** Écartée par la personne : gardée, mais plus utilisée. */
  aside: boolean;
}
export interface Setting {
  ignored: boolean;
  /** Seuil en millimètres, ou côté voulu. null : pas de seuil. */
  want: number | Side | null;
}
export interface Content {
  rooms: { id: string; label: string }[];
  chosenId: string | null;
  /** Dernière relecture : chambre et verdicts vus. */
  reviewed: { roomId: string; seen: string; at: string } | null;
  marginMm: number;
  settings: Record<string, Setting>;
  custom: Criterion[];
  facts: Fact[];
}
export type State = 'ok' | 'tight' | 'no' | 'noted' | 'unknown' | 'old' | 'photo' | 'opposed';
export interface Cell {
  state: State;
  text: string;
  why: string | null;
  factIds: string[];
}

/** Au-delà, une information ancienne est à redemander. */
export const VALID_DAYS = 180;
/** Deux mesures plus éloignées que cela ne décrivent pas la même chose. */
export const SAME_MM = 20;

const num = (n: number) => String(Math.round(n * 10) / 10).replace('.', ',');
export const cm = (mm: number) => `${num(mm / 10)} cm`;
const sideText = { left: 'Côté gauche', right: 'Côté droit', both: 'Les deux côtés' } as const;
export function valueText(f: Pick<Fact, 'value' | 'given'>) {
  if (typeof f.value === 'number') return f.given?.unit === 'mm' ? `${num(f.given.value)} mm (${cm(f.value)})` : cm(f.value);
  return f.value === 'yes' ? 'Oui' : f.value === 'no' ? 'Non' : sideText[f.value];
}
export const criteriaOf = (c: Content) => [...CATALOG, ...c.custom];
export const settingOf = (c: Content, key: string): Setting => c.settings[key] ?? { ignored: false, want: null };
export function wantText(k: Criterion, s: Setting, marginMm: number) {
  if (typeof s.want === 'number') return k.kind === 'min' ? `Au moins ${cm(s.want)}${marginMm ? `, plus ${cm(marginMm)} de marge` : ''}` : `Au plus ${cm(s.want)}`;
  return s.want ? sideText[s.want as Side] : null;
}

/** Verdict d'une seule information, sans regarder les autres. */
function judge(k: Criterion, s: Setting, marginMm: number, v: Fact['value']): 'ok' | 'tight' | 'no' | 'noted' {
  if (k.kind === 'yes') return v === 'yes' ? 'ok' : 'no';
  if (s.want == null) return 'noted';
  if (k.kind === 'side') return v === 'both' || v === s.want ? 'ok' : 'no';
  const mm = v as number, want = s.want as number;
  if (k.kind === 'max') return mm <= want ? 'ok' : 'no';
  return mm < want ? 'no' : mm < want + marginMm ? 'tight' : 'ok';
}

export function cell(c: Content, k: Criterion, roomId: string | null, facts: Fact[], today: string, ageDays: (from: string, to: string) => number): Cell {
  const mine = facts.filter((f) => f.key === k.key && !f.aside && f.roomId === (k.scope === 'room' ? roomId : null));
  const factIds = mine.map((f) => f.id);
  if (!mine.length) return { state: 'unknown', text: 'Inconnu', why: null, factIds };
  const s = settingOf(c, k.key);
  const solid = mine.filter((f) => f.source !== 'photo');
  if (!solid.length) return { state: 'photo', text: valueText(mine[0]), why: 'Vu en photo seulement : à confirmer.', factIds };
  const fresh = solid.filter((f) => ageDays(f.on, today) <= VALID_DAYS);
  if (!fresh.length) return { state: 'old', text: valueText(solid[0]), why: 'Information trop ancienne : à redemander.', factIds };
  const verdicts = new Set(fresh.map((f) => judge(k, s, c.marginMm, f.value)));
  const n = fresh.map((f) => f.value).filter((v): v is number => typeof v === 'number');
  const apart = n.length ? Math.max(...n) - Math.min(...n) > SAME_MM : new Set(fresh.map((f) => f.value)).size > 1;
  if (apart || verdicts.size > 1) return { state: 'opposed', text: [...new Set(fresh.map(valueText))].join(' ou '), why: 'Les informations se contredisent : redemandez, ou écartez celle qui est fausse.', factIds };
  // Mesures voisines : la moins favorable compte.
  const worst = n.length ? fresh.reduce((a, b) => (k.kind === 'max' ? (b.value > a.value ? b : a) : b.value < a.value ? b : a)) : fresh[0];
  const state = [...verdicts][0];
  const gap = typeof worst.value === 'number' && typeof s.want === 'number' ? worst.value - s.want : 0;
  const why = state === 'noted' ? 'Pas de repère choisi : à vous de juger.' : state === 'tight' ? `Passe avec ${cm(gap)}, moins que votre marge.` : state === 'no' && k.kind === 'min' ? `Il manque ${cm(-gap)}.` : state === 'no' && k.kind === 'max' ? `${cm(gap)} de trop.` : null;
  return { state, text: valueText(worst), why, factIds };
}

export const TO_ASK = new Set<State>(['unknown', 'old', 'photo', 'opposed']);
export function board(c: Content, extra: Fact[], today: string, ageDays: (from: string, to: string) => number) {
  const facts = [...c.facts, ...extra];
  const rows = criteriaOf(c).map((k) => {
    const s = settingOf(c, k.key);
    const cells: Record<string, Cell> = k.scope === 'building' ? { building: cell(c, k, null, facts, today, ageDays) } : Object.fromEntries(c.rooms.map((r) => [r.id, cell(c, k, r.id, facts, today, ageDays)]));
    return { key: k.key, scope: k.scope, kind: k.kind, label: k.label, question: k.question, custom: c.custom.some((x) => x.key === k.key), ignored: s.ignored, want: s.want, wantText: wantText(k, s, c.marginMm), cells };
  });
  const used = rows.filter((r) => !r.ignored);
  const at = (r: (typeof rows)[number], roomId: string) => r.cells[r.scope === 'building' ? 'building' : roomId];
  const rooms = c.rooms.map((r) => {
    const states = used.map((x) => ({ row: x, cell: at(x, r.id) }));
    return {
      ...r,
      problems: states.filter((x) => x.cell.state === 'no').map((x) => x.row.label),
      tight: states.filter((x) => x.cell.state === 'tight').map((x) => x.row.label),
      toAsk: states.filter((x) => TO_ASK.has(x.cell.state)).map((x) => x.row.label),
      /** Ce que la personne a vu : si un verdict change, la relecture ne vaut plus. */
      seen: states.map((x) => `${x.row.key}:${x.cell.state}:${x.cell.text}`).join('|'),
    };
  });
  const chosen = rooms.find((r) => r.id === c.chosenId) ?? null;
  const review = !chosen ? null : c.reviewed?.roomId === chosen.id && c.reviewed.seen === chosen.seen ? ('done' as const) : ('to_do' as const);
  return { rows, rooms, chosen, review };
}
