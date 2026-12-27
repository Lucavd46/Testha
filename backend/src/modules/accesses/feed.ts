import { DEMO_FEED } from './feed.demo';
import type { Content, Door, Leg, Section } from './calc';

/**
 * Adaptateur pour une source externe d'accès, au format GTFS-Pathways (nœuds et passages), complété par les portes.
 * Aucune source réelle n'est branchée : seul un jeu FICTIF, pour un lieu de démonstration, passe par ici.
 */
export interface Pathway { from_stop_id: string; to_stop_id: string; pathway_mode: number; is_bidirectional: number; traversal_time?: number | null; length?: number | null; stair_count?: number | null; signposted_as?: string | null }
export interface Feed {
  isDemo: boolean;
  placeName: string;
  collectedOn: string;
  stop: { node: string; label: string };
  inside: string;
  names: Record<string, string>;
  doors: (Pick<Door, 'label' | 'use' | 'hours' | 'steps' | 'sillCm' | 'widthCm' | 'slopePct' | 'worksUntil' | 'meeting'> & { node: string })[];
  pathways: Pathway[];
}

const MODE: Record<number, string> = { 1: 'Continuer', 2: 'Escalier', 3: 'Tapis roulant', 4: 'Escalator', 5: 'Ascenseur', 6: 'Portique', 7: 'Portique' };
/** Marches connues seulement par le type de passage. Un couloir sans précision reste inconnu. */
const stepFree = (p: Pathway): Section['stepFree'] => (p.pathway_mode === 2 || p.pathway_mode === 4 || (p.stair_count ?? 0) !== 0 ? 'no' : p.pathway_mode === 5 || p.pathway_mode === 3 || p.stair_count === 0 ? 'yes' : null);

/** Chemin le plus sûr puis le plus court : sans marche, sinon inconnu, sinon avec marches. null : pas relié. */
export function between(f: Feed, from: string, to: string): Section[] | null {
  const edges = f.pathways.flatMap((p) => [{ a: p.from_stop_id, b: p.to_stop_id, p }, ...(p.is_bidirectional === 1 ? [{ a: p.to_stop_id, b: p.from_stop_id, p }] : [])]);
  const cost = (p: Pathway) => ({ yes: 0, null: 1e5, no: 1e8 })[String(stepFree(p)) as 'yes' | 'null' | 'no'] + (p.traversal_time ?? 600);
  const best = new Map<string, { cost: number; via: { from: string; p: Pathway } | null }>([[from, { cost: 0, via: null }]]);
  const todo = new Set([from]);
  while (todo.size) {
    const at = [...todo].reduce((x, y) => (best.get(x)!.cost <= best.get(y)!.cost ? x : y));
    todo.delete(at);
    for (const e of edges) {
      if (e.a !== at) continue;
      const next = best.get(at)!.cost + cost(e.p);
      if (next < (best.get(e.b)?.cost ?? Infinity)) { best.set(e.b, { cost: next, via: { from: at, p: e.p } }); todo.add(e.b); }
    }
  }
  if (!best.has(to) || from === to) return null;
  const out: Section[] = [];
  for (let n = to; best.get(n)!.via; n = best.get(n)!.via!.from) {
    const { p } = best.get(n)!.via!;
    out.unshift({ text: `${MODE[p.pathway_mode] ?? 'Passage'} jusqu’à ${f.names[n] ?? 'un point sans nom'}`, minutes: p.traversal_time == null ? null : Math.max(1, Math.ceil(p.traversal_time / 60)), stepFree: stepFree(p), landmark: p.signposted_as ? `Panneau « ${p.signposted_as} »` : null, indoor: true });
  }
  return out;
}

export function fromFeed(f: Feed): Content {
  const proof = { source: 'feed' as const, on: f.collectedOn, validUntil: null, note: f.isDemo ? 'Données fictives de démonstration' : null, readOnly: true };
  const doors = f.doors.map(({ node, ...d }): Door => ({ id: `feed:${node}`, ...d, ...proof }));
  const legs = f.doors.flatMap(({ node }): Leg[] => ([[f.stop.node, `feed:${f.stop.node}`], [f.inside, 'inside']] as const).flatMap(([other, end]) => (['out', 'back'] as const).flatMap((way): Leg[] => {
    const toDoor = (way === 'out') === (end !== 'inside');
    const sections = toDoor ? between(f, other, node) : between(f, node, other);
    return sections ? [{ id: `feed:${node}:${end}:${way}`, doorId: `feed:${node}`, end, way, sections, ...proof }] : [];
  })));
  return { stops: [{ id: `feed:${f.stop.node}`, label: f.stop.label, readOnly: true }], doors, legs };
}

/** Un lieu réel ne reçoit jamais de données de démonstration. */
export const feedFor = (place: { name: string; isDemo: boolean }, today: string): Content | null => (place.isDemo && place.name === DEMO_FEED.placeName ? fromFeed({ ...DEMO_FEED, collectedOn: today }) : null);
