/**
 * Comparer des logements : lecture de ce qui est connu, avec les critères de la personne.
 *
 *  - les verdicts d'une mesure sont ceux des fiches de chambres (`lodgings/calc`) : un seul calcul ;
 *  - un indispensable non respecté bloque, quel que soit le prix, et des travaux envisagés ne le lèvent pas ;
 *  - un indispensable inconnu, ou dit seulement par l'annonce, n'est jamais présenté comme acquis ;
 *  - des charges inconnues ne valent pas zéro.
 */
import { CATALOG as ROOM, cell, cm, TO_ASK, wantText, type Cell, type Content as RoomContent, type Criterion as RoomCriterion, type Fact as RoomFact, type Side } from '../lodgings/calc';

export type Level = 'must' | 'wish' | 'ignored';
export type Group = 'building' | 'home';
export type Criterion = Pick<RoomCriterion, 'key' | 'kind' | 'label' | 'question' | 'range' | 'profile'> & { group: Group; /** Sans objet au rez-de-chaussée. */ lift?: boolean };
const from = (key: string, group: Group, label?: string, question?: string): Criterion => {
  const { scope: _s, ...k } = ROOM.find((x) => x.key === key)!;
  return { ...k, group, label: label ?? k.label, question: question ?? k.question };
};
/** Dans l'ordre où on les rencontre en visitant, de la rue à la salle d'eau. */
export const CATALOG: Criterion[] = [
  from('street_path', 'building', 'Chemin sans marche depuis la rue', 'peut-on aller de la rue à la porte du logement sans aucune marche ?'),
  from('entrance_width', 'building', 'Largeur de l’entrée de l’immeuble'),
  from('entrance_sill', 'building', 'Seuil de l’entrée de l’immeuble'),
  { ...from('lift', 'building', undefined, 'l’ascenseur est-il en service, et dessert-il l’étage du logement ?'), lift: true },
  { ...from('lift_door', 'building'), lift: true },
  { ...from('lift_depth', 'building'), lift: true },
  from('door_width', 'home', 'Passage de la porte du logement', 'quelle est la largeur de passage de la porte du logement, une fois ouverte, en cm ?'),
  from('door_sill', 'home', 'Seuil de la porte du logement', 'quelle est la hauteur du seuil de la porte du logement, en cm ?'),
  { key: 'inner_door', group: 'home', kind: 'min', label: 'Porte intérieure la plus étroite', question: 'quelle est la largeur de passage de la porte intérieure la plus étroite, en cm ?', range: [300, 2500], profile: 'door' },
  from('turning', 'home', 'Place pour tourner dans la pièce principale', 'quel est le diamètre libre au sol dans la pièce principale, en cm ?'),
  { key: 'kitchen_space', group: 'home', kind: 'min', label: 'Passage dans la cuisine', question: 'quelle est la largeur libre dans la cuisine, entre les meubles, en cm ?', range: [300, 5000] },
  from('bath_width', 'home'),
  from('bath_sill', 'home'),
  from('shower', 'home'),
];

export const SOURCES = { measured: 'Mesuré par vous', seen: 'Vu pendant la visite', phone: 'Bailleur ou agence, à l’oral', email: 'Bailleur ou agence, par écrit', ad: 'Annonce', photo: 'Photo seule' } as const;
export type Source = keyof typeof SOURCES;
export type Fact = Omit<RoomFact, 'source' | 'roomId'> & { source: Source };
export interface Setting { level: Level; want: number | Side | null }
export interface Destination { id: string; label: string; maxMinutes: number | null; must: boolean }
export interface Travel { minutes: number | null; stepFree: 'yes' | 'no' | null; how: string | null; on: string }
export interface Work { id: string; label: string; key: string | null; costCents: number | null; ask: boolean }
export interface Search {
  /** Montant mensuel, charges comprises, en centimes. */
  budget: { maxCents: number | null; must: boolean };
  moveIn: string | null;
  marginMm: number;
  settings: Record<string, Setting>;
  custom: Criterion[];
  destinations: Destination[];
}
export interface Money { rentCents: number | null; /** null : inconnues ; 0 : comprises. */ chargesCents: number | null; depositCents: number | null }
export interface Home {
  /** Texte collé par la personne. Une adresse web y reste du texte : elle n'est jamais ouverte. */
  ad: string | null;
  area: string | null;
  floor: number | null;
  money: Money;
  availableFrom: string | null;
  status: 'open' | 'taken' | 'dropped';
  facts: Fact[];
  travels: Record<string, Travel>;
  works: Work[];
  notes: string | null;
  /** Notes prises pendant une visite, par critère. */
  remarks: Record<string, string>;
  visits: { id: string; on: string; answers: number }[];
}
export const EMPTY_SEARCH: Search = { budget: { maxCents: null, must: false }, moveIn: null, marginMm: 0, settings: {}, custom: [], destinations: [] };
export const EMPTY_HOME: Home = { ad: null, area: null, floor: null, money: { rentCents: null, chargesCents: null, depositCents: null }, availableFrom: null, status: 'open', facts: [], travels: {}, works: [], notes: null, remarks: {}, visits: [] };

export const criteriaOf = (s: Search) => [...CATALOG, ...s.custom];
export const settingOf = (s: Search, key: string): Setting => s.settings[key] ?? { level: 'wish', want: null };
export const euros = (cents: number) => `${(cents / 100).toLocaleString('fr-FR', { minimumFractionDigits: cents % 100 ? 2 : 0, maximumFractionDigits: 2 }).replace(/[\u202f\u00a0]/g, ' ')} €`;

/** Montant mensuel. Sans les charges, c'est un minimum, jamais un total. */
export function monthly(m: Money): { cents: number | null; complete: boolean; text: string } {
  if (m.rentCents == null) return { cents: null, complete: false, text: 'Loyer inconnu' };
  if (m.chargesCents == null) return { cents: m.rentCents, complete: false, text: `${euros(m.rentCents)} par mois, charges inconnues` };
  return { cents: m.rentCents + m.chargesCents, complete: true, text: `${euros(m.rentCents + m.chargesCents)} par mois, charges comprises` };
}
export type Price = 'in' | 'over' | 'unknown';
/** Face à un maximum. Un loyer qui dépasse déjà seul dépasse, même si les charges manquent. */
export function priceFor(m: Money, max: number): Price {
  const t = monthly(m);
  return t.cents == null ? 'unknown' : t.cents > max ? 'over' : t.complete ? 'in' : 'unknown';
}

export type HomeState = Cell['state'] | 'ad' | 'none';
export type HomeCell = Omit<Cell, 'state'> & { state: HomeState };
const OPEN = new Set<HomeState>([...TO_ASK, 'ad']);
export function homeCell(s: Search, h: Home, k: Criterion, today: string, age: (a: string, b: string) => number): HomeCell {
  if (k.lift && h.floor === 0) return { state: 'none', text: 'Sans objet', why: 'Logement au rez-de-chaussée.', factIds: [] };
  const content = { settings: { [k.key]: { ignored: false, want: settingOf(s, k.key).want } }, marginMm: s.marginMm } as unknown as RoomContent;
  const facts = h.facts.map((f) => ({ ...f, roomId: null })) as unknown as RoomFact[];
  const c: HomeCell = cell(content, { ...k, scope: 'building' }, null, facts, today, age);
  // Un défaut annoncé est retenu ; un avantage annoncé se vérifie.
  const onlyAd = h.facts.filter((f) => c.factIds.includes(f.id)).every((f) => f.source === 'ad' || f.source === 'photo');
  return c.factIds.length && onlyAd && (c.state === 'ok' || c.state === 'tight') ? { ...c, state: 'ad', why: 'Dit par l’annonce seulement : à vérifier sur place.' } : c;
}

export interface Reason { kind: 'criterion' | 'budget' | 'travel'; key: string; label: string; why: string; works: string[] }
export function assess(s: Search, h: Home, today: string, age: (a: string, b: string) => number) {
  const rows = criteriaOf(s).map((k) => {
    const { level, want } = settingOf(s, k.key);
    const works = h.works.filter((w) => w.key === k.key).map((w) => (w.costCents == null ? w.label : `${w.label} (${euros(w.costCents)})`));
    return { key: k.key, group: k.group, kind: k.kind, label: k.label, question: k.question, range: k.range ?? null, custom: s.custom.some((x) => x.key === k.key), level, want, wantText: wantText({ ...k, scope: 'building' }, { ignored: false, want }, s.marginMm), cell: homeCell(s, h, k, today, age), remark: h.remarks[k.key] ?? null, works };
  });
  const travels = s.destinations.map((d) => {
    const t = h.travels[d.id] ?? null, late = t?.minutes != null && d.maxMinutes != null && t.minutes > d.maxMinutes;
    const state = !t ? ('unknown' as const) : late || t.stepFree === 'no' ? ('no' as const) : t.minutes == null || t.stepFree == null ? ('unknown' as const) : ('ok' as const);
    const text = !t ? 'Trajet inconnu' : [t.minutes == null ? 'Durée inconnue' : `${t.minutes} min`, t.stepFree === 'yes' ? 'sans marche' : t.stepFree === 'no' ? 'avec des marches' : 'marches inconnues'].join(', ');
    return { id: d.id, label: d.label, must: d.must, maxMinutes: d.maxMinutes, travel: t, state, text, why: late ? `${t!.minutes! - d.maxMinutes!} min de plus que votre maximum.` : null };
  });
  const month = monthly(h.money), { maxCents, must } = s.budget;
  const price = maxCents == null ? null : priceFor(h.money, maxCents);
  const blocked: Reason[] = [
    ...rows.filter((r) => r.level === 'must' && r.cell.state === 'no').map((r): Reason => ({ kind: 'criterion', key: r.key, label: r.label, why: [r.kind === 'yes' ? null : r.cell.text, r.cell.why].filter(Boolean).join('. ') || 'Non', works: r.works })),
    ...travels.filter((t) => t.must && t.state === 'no').map((t): Reason => ({ kind: 'travel', key: t.id, label: `Trajet : ${t.label}`, why: t.why ?? t.text, works: [] })),
    ...(must && price === 'over' ? [{ kind: 'budget' as const, key: 'budget', label: 'Budget', why: `${euros(month.cents! - maxCents!)} de plus que votre maximum${month.complete ? '' : ', sans compter les charges'}.`, works: [] }] : []),
  ];
  const toCheck = [
    ...rows.filter((r) => r.level === 'must' && OPEN.has(r.cell.state)).map((r) => r.label),
    ...travels.filter((t) => t.must && t.state === 'unknown').map((t) => `Trajet : ${t.label}`),
    ...(must && price === 'unknown' ? ['Montant mensuel'] : []),
  ];
  const less = [
    ...rows.filter((r) => r.level === 'wish' && r.cell.state === 'no').map((r) => r.label),
    ...rows.filter((r) => r.level !== 'ignored' && r.cell.state === 'tight').map((r) => `${r.label} (sous votre marge)`),
    ...travels.filter((t) => !t.must && t.state === 'no').map((t) => `Trajet : ${t.label}`),
    ...(!must && price === 'over' ? ['Budget dépassé'] : []),
    ...(s.moveIn && h.availableFrom && h.availableFrom > s.moveIn ? ['Libre après votre date'] : []),
  ];
  const verdict = blocked.length ? ('blocked' as const) : toCheck.length ? ('to_check' as const) : ('ok' as const);
  return { rows, travels, month, price, blocked, toCheck, less, verdict };
}
export type Assessment = ReturnType<typeof assess>;

/** Questions au bailleur : aucune ne dit un repère, une destination, un budget ni une note de la personne. */
export function questionsFor(h: Home, a: Assessment) {
  const list = [
    ...(h.money.rentCents == null ? [{ key: 'rent', question: 'quel est le montant du loyer ?' }] : []),
    ...(h.money.chargesCents == null ? [{ key: 'charges', question: 'quel est le montant mensuel des charges, et que comprennent-elles ?' }] : []),
    ...(h.availableFrom == null ? [{ key: 'available', question: 'à partir de quelle date le logement est-il libre ?' }] : []),
    ...(h.floor == null ? [{ key: 'floor', question: 'à quel étage se trouve le logement ?' }] : []),
    ...a.rows.filter((r) => r.level !== 'ignored' && OPEN.has(r.cell.state)).map((r) => ({ key: r.key, question: r.question })),
    ...h.works.filter((w) => w.ask).map((w) => ({ key: `work:${w.id}`, question: `accepteriez-vous ces travaux : ${w.label} ?` })),
  ];
  const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);
  const message = list.length ? `Bonjour,\n\nJe m’intéresse à votre logement. Pouvez-vous me préciser ${list.length > 1 ? 'ces points' : 'ce point'} ?\n\n${list.map((q, i) => `${i + 1}. ${cap(q.question)}`).join('\n')}\n\nMerci d’indiquer si une mesure a été prise sur place.` : null;
  return { questions: list, message };
}
export { cm };
