import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import type { AccessKey, InfoStatus, PlaceCategory, ReportType } from '@prisma/client';
import { prisma } from '../src/lib/prisma';
import { NETWORKS } from '../src/modules/move/networks';
import { buildSnapshot, earliestArrival, latestDepartureBefore, setTransitSnapshots, transitSnapshot, type RawSnapshot, type Snapshot } from '../src/modules/move/transit';
import { journeyOptions } from '../src/modules/move/service';
import { accessLevel, checkNeeds, serializeAttributes } from '../src/modules/places/accessibility';
import { freedomScore } from '../src/modules/places/score';
import { buildPlan, type BuildOptions, type PlanContent } from '../src/modules/planner/engine';
import { EMPTY_SENSITIVE, getFullProfile, type FullProfile, type Sensitive } from '../src/modules/profile/service';
import { classifySensitivity } from '../src/modules/assistant/sensitivity';
import { newUser, needsConsent, type TestUser } from './helpers';

/**
 * Matrice des sorties en fauteuil roulant (docs/SCENARIOS_FAUTEUIL.md).
 * Lieux, réseau et horaires ENTIÈREMENT FICTIFS, dates fixées au lundi 11 janvier 2027.
 * Règle d'or vérifiée partout : sans donnée, ni lieu ni trajet n'est présenté comme accessible.
 */
const TAG = `w7-${Date.now()}`;
const CITY = `Rouleville ${TAG}`;
const NOW = new Date('2027-01-08T10:00:00+01:00');
const paris = (s: string) => new Date(`2027-01-${s}+01:00`).toISOString();
const min = (a: string, b: string) => (new Date(b).getTime() - new Date(a).getTime()) / 60_000;

// ── Réseau fictif ────────────────────────────────────────────────────────────
const S = { A: 0, B: 1, C: 2, X: 3, E: 4, Y: 5 } as const;
const stop = (id: string, name: string, lat: number, lon: number, gtfsWheelchair: 'yes' | 'no' | null) => ({ id, name, lat, lon, parent: null, gtfsWheelchair, osmWheelchair: null, osmId: null });
function fictif(dates: string[]): Snapshot {
  const patterns: number[][] = [];
  const trips: RawSnapshot['trips'] = [];
  const run = (route: number, stops: number[], start: number, mins: number[], wheelchair: 'yes' | 'no' | null = null) => {
    patterns.push(stops);
    const t = [start * 60];
    mins.forEach((m) => t.push(m * 60, 0));
    trips.push([route, 0, 0, wheelchair, patterns.length - 1, t]);
  };
  // L1 : domicile ↔ quartier des sorties, toutes les 20 min de 5 h à 22 h 40. Dernier retour à 22 h 50.
  for (let m = 5 * 60; m <= 22 * 60 + 40; m += 20) (run(0, [S.A, S.B], m, [10]), run(0, [S.B, S.A], m + 10, [10]));
  // L2 : plus rapide, mais son arrêt est déclaré NON accessible.
  for (let m = 5 * 60; m <= 23 * 60; m += 20) (run(1, [S.A, S.C], m + 2, [5]), run(1, [S.C, S.A], m + 12, [5]));
  // L3 puis L4 : correspondance de 5 min, puis de 25 min pour la course suivante.
  for (let m = 6 * 60; m <= 20 * 60; m += 60) (run(2, [S.A, S.X], m, [10]), run(3, [S.X, S.E], m + 15, [10]), run(3, [S.X, S.E], m + 35, [10]));
  // L5 : véhicule déclaré non accessible, seule desserte de Y.
  for (let m = 6 * 60; m <= 22 * 60; m += 30) (run(4, [S.A, S.Y], m, [10], 'no'), run(4, [S.Y, S.A], m + 12, [10], 'no'));
  const raw: RawSnapshot = {
    source: { name: 'Réseau fictif', agency: 'Test', agencyUrl: 'https://exemple.invalid', agencyPhone: null, licence: 'test', url: 'https://exemple.invalid', feedVersion: null, validFrom: dates[0], validTo: dates.at(-1)!, sha256: '', osmMatchedStops: 0, gtfsWheelchairStops: 0, gtfsWheelchairTrips: 0 },
    stops: [stop('A', 'Domicile fictif', 45.75, 4.83, 'yes'), stop('B', 'Sorties fictif', 45.77, 4.86, 'yes'), stop('C', 'Escalier fictif', 45.771, 4.86, 'no'), stop('X', 'Correspondance fictif', 45.76, 4.845, null), stop('E', 'Terminus fictif', 45.78, 4.9, null), stop('Y', 'Colline fictif', 45.74, 4.79, 'yes')],
    routes: ['L1', 'L2', 'L3', 'L4', 'L5'].map((s) => ({ id: s, short: s, long: s, type: 3, color: null })),
    services: [dates],
    headsigns: ['Direction fictive'],
    patterns,
    trips,
    transfers: [],
  };
  return buildSnapshot(raw, NETWORKS.find((n) => n.id === 'tcl')!);
}
const net = fictif(['20270111', '20270112', '20270113']);
const HOME = 'tcl:A';
const A = { lat: 45.75, lon: 4.83, label: 'Domicile' };
const NEAR_BC = { lat: 45.7712, lon: 4.8602 }; // à 25 m de l'arrêt non accessible, 135 m de l'arrêt accessible
const NEAR_E = { lat: 45.7802, lon: 4.9002 };
const NEAR_Y = { lat: 45.7401, lon: 4.7901 };
const FAR = { lat: 45.7, lon: 4.95 };

// ── Lieux fictifs ────────────────────────────────────────────────────────────
type A3 = [AccessKey, string | null, InfoStatus?, object?];
const placeIds: string[] = [];
async function place(name: string, attrs: A3[], o: { pos?: { lat: number; lon: number }; category?: PlaceCategory; city?: string; reports?: ReportType[]; userId?: string } = {}) {
  const pos = o.pos ?? NEAR_BC;
  const p = await prisma.place.create({
    data: {
      name, category: o.category ?? 'RESTAURANT', address: '1 rue Fictive', city: o.city ?? CITY, latitude: pos.lat, longitude: pos.lon, origin: 'COMMUNITY',
      attributes: { create: attrs.map(([key, value, status = 'VERIFIED', extra]) => ({ key, value, status, verifiedAt: status === 'VERIFIED' ? new Date('2026-12-01') : null, collectedAt: new Date('2026-12-01'), ...extra })) },
      ...(o.reports ? { reports: { create: o.reports.map((type) => ({ type, userId: o.userId ?? u.userId })) } } : {}),
    },
  });
  placeIds.push(p.id);
  return p.id;
}
const GOOD: A3[] = [['ENTRANCE_STEP_FREE', 'yes'], ['DOOR_WIDTH_CM', '95'], ['ACCESSIBLE_TOILET', 'yes']];

let u: TestUser;
let base: FullProfile;
const who = (o: Partial<FullProfile> = {}, s: Partial<Sensitive> = {}): FullProfile => ({
  ...base, city: CITY, mobilityModes: ['manual_wheelchair'], transportPrefs: ['public_transport'], ...o,
  sensitive: { ...EMPTY_SENSITIVE, accessNeeds: ['step_free_entrance'], homeStopId: HOME, ...s },
});
const plan = (p: FullProfile, text = 'restaurant lundi 19h', o: BuildOptions = {}) => buildPlan(u.userId, text, p, { now: NOW, ...o });
const at = (id: string, p = who(), text?: string, o: BuildOptions = {}) => plan(p, text, { forcePlaceId: id, ...o });
const step = (c: PlanContent, id: string) => c.steps.find((s) => s.id === id)!;
const why = (c: PlanContent) => c.feasibilityReasons.join(' | ');
const rides = (j: any) => j.legs.filter((l: any) => l.kind === 'ride');

let good = '';
beforeAll(async () => {
  setTransitSnapshots([transitSnapshot('stan')!, net]);
  u = await newUser();
  base = await getFullProfile(u.userId);
  good = await place('Bon Accueil', GOOD);
});
afterAll(async () => {
  setTransitSnapshots();
  await prisma.place.deleteMany({ where: { id: { in: placeIds } } });
  await prisma.place.deleteMany({ where: { city: { startsWith: 'Rouleville', endsWith: TAG } } });
  await prisma.cultureEvent.deleteMany({ where: { source: TAG } });
});

describe('Entrée et marches', () => {
  it('L01 entrée avec marches : plan bloqué, aucun horaire à valider', async () => {
    const c = await at(await place('Trois Marches', [['ENTRANCE_STEP_FREE', 'no'], ['STEPS_COUNT', '3']]));
    expect(c.feasibility).toBe('blocked');
    expect(why(c)).toMatch(/entrée sans marche/);
    expect(c.window).toBeNull();
  });

  const attr = (key: string, value: string, extra = {}) => ({ key, value, status: 'DECLARED', verifiedAt: null, source: null, ...extra }) as any;
  const need = { accessNeeds: ['step_free_entrance'], minDoorWidthCm: null } as any;

  it('L02 marches renseignées, entrée inconnue : besoin non satisfait, jamais « inconnu »', () => {
    const attrs = [attr('STEPS_COUNT', '3')];
    expect(checkNeeds(attrs, need)[0]).toMatchObject({ result: 'unmet', status: 'DECLARED' });
    expect(accessLevel(attrs)).toBe('not_accessible');
    expect(freedomScore(attrs, checkNeeds(attrs, need))).toMatchObject({ compatibility: 'incompatible', compatibilityScore: 0 });
    // Zéro marche ne prouve pas une entrée de plain-pied (seuil, pente) : cela reste inconnu.
    expect(checkNeeds([attr('STEPS_COUNT', '0')], need)[0].result).toBe('unknown');
    expect(accessLevel([attr('STEPS_COUNT', '0')])).toBe('unknown');
  });

  it('L03 « de plain-pied » mais des marches renseignées : contradiction, à revérifier', () => {
    const attrs = [attr('ENTRANCE_STEP_FREE', 'yes'), attr('STEPS_COUNT', '2'), attr('ACCESSIBLE_TOILET', 'yes')];
    expect(checkNeeds(attrs, need)[0]).toMatchObject({ result: 'unknown', reason: 'contested' });
    expect(accessLevel(attrs)).toBe('unknown');
    const s = freedomScore(attrs, checkNeeds(attrs, need));
    expect(s.compatibility).toBe('uncertain');
    expect(s.factors[0].reliability).toBe('unknown');
    expect(serializeAttributes(attrs).find((a) => a.key === 'ENTRANCE_STEP_FREE')).toMatchObject({ value: null, status: 'UNKNOWN', contested: true });
  });

  it('L04 des marches contestées n’annulent pas une entrée déclarée ; une entrée contestée reste inconnue', () => {
    expect(checkNeeds([attr('ENTRANCE_STEP_FREE', 'yes'), attr('STEPS_COUNT', '2', { contested: true })], need)[0].result).toBe('met');
    expect(checkNeeds([attr('ENTRANCE_STEP_FREE', 'yes', { contested: true }), attr('STEPS_COUNT', '0')], need)[0]).toMatchObject({ result: 'unknown', reason: 'contested' });
  });
});

describe('Porte, toilettes, ascenseur, fraîcheur des données', () => {
  it('L05 fauteuil électrique, 85 cm : une porte de 80 cm est refusée, 95 cm acceptée', async () => {
    const p = who({ mobilityModes: ['electric_wheelchair'] }, { accessNeeds: ['step_free_entrance', 'wide_door'], minDoorWidthCm: 85 });
    const narrow = await place('Porte 80', [['ENTRANCE_STEP_FREE', 'yes'], ['DOOR_WIDTH_CM', '80'], ['ACCESSIBLE_TOILET', 'yes']]);
    expect((await at(narrow, p)).feasibility).toBe('blocked');
    expect((await at(good, p)).place!.needs.every((n) => n.result === 'met')).toBe(true);
  });

  it('L06 largeur saisie sans cocher « Portes larges » : elle compte quand même, et elle est indispensable', async () => {
    const p = who({ mobilityModes: ['electric_wheelchair'] }, { accessNeeds: ['step_free_entrance'], essentialNeeds: ['step_free_entrance'], minDoorWidthCm: 85 });
    const c = await at(await place('Porte 70', [['ENTRANCE_STEP_FREE', 'yes'], ['DOOR_WIDTH_CM', '70'], ['ACCESSIBLE_TOILET', 'yes']]), p);
    expect(c.feasibility).toBe('blocked');
    expect(why(c)).toMatch(/≥ 85 cm/);
    // Déclaré secondaire par la personne : son choix est respecté.
    expect(checkNeeds([], { accessNeeds: ['wide_door'], essentialNeeds: [], minDoorWidthCm: 85 })[0].essential).toBe(false);
  });

  it('L07 toilettes inconnues : à confirmer, avec l’action correspondante', async () => {
    const c = await at(await place('Toilettes Inconnues', [['ENTRANCE_STEP_FREE', 'yes']]), who({}, { accessNeeds: ['step_free_entrance', 'accessible_toilet'] }));
    expect(c.feasibility).toBe('needs_confirmation');
    expect(step(c, 'accessibility').userActions.join(' ')).toMatch(/toilettes adaptées/);
  });

  it('L08 ascenseur signalé en panne : besoin inconnu, et le signalement est écrit dans le plan', async () => {
    const id = await place('Ascenseur En Panne', [...GOOD, ['ELEVATOR', 'yes']], { reports: ['ELEVATOR_OUT_OF_ORDER'] });
    const c = await at(id, who({}, { accessNeeds: ['step_free_entrance', 'elevator'] }));
    expect(c.place!.needs.find((n) => n.need === 'elevator')).toMatchObject({ result: 'unknown', reason: 'reported_issue' });
    expect(why(c)).toMatch(/ascenseur en panne/);
    // Sans besoin d'ascenseur coché, le signalement est montré aussi.
    expect(why(await at(id))).toMatch(/ascenseur en panne/);
  });

  it('L09 un signalement de panne ne transforme pas « pas d’ascenseur » en « inconnu »', () => {
    const a = [{ key: 'ELEVATOR', value: 'no', status: 'DECLARED', verifiedAt: null, source: null }] as any;
    expect(checkNeeds(a, { accessNeeds: ['elevator'], minDoorWidthCm: null }, NOW, ['ELEVATOR_OUT_OF_ORDER'])[0].result).toBe('unmet');
  });

  it('L10 lieu signalé fermé ou en travaux : le plan le dit et n’est pas « prêt »', async () => {
    const c = await at(await place('Fermé Signalé', GOOD, { reports: ['CLOSED', 'WORKS'] }), who({ mobilityModes: ['walking'], transportPrefs: ['car'] }));
    expect(c.feasibility).toBe('needs_confirmation');
    expect(why(c)).toMatch(/lieu fermé, travaux/);
    expect(why(c)).toMatch(/non vérifié/);
  });

  it('L11 info contestée ou périmée : jamais comptée comme satisfaite, y compris parking et places PMR', async () => {
    const id = await place('Infos Contestées', [['ENTRANCE_STEP_FREE', 'yes', 'DECLARED', { collectedAt: new Date('2023-01-01') }], ['ACCESSIBLE_TOILET', 'yes', 'VERIFIED', { contested: true }], ['PMR_SEATING', 'yes', 'VERIFIED', { contested: true }], ['PMR_PARKING', 'yes', 'VERIFIED', { contested: true }]]);
    const c = await at(id, who({ transportPrefs: ['car'] }, { accessNeeds: ['step_free_entrance', 'accessible_toilet'] }));
    expect(c.place!.needs.map((n) => n.reason)).toEqual(['outdated', 'contested']);
    expect(c.feasibility).toBe('needs_confirmation');
    expect(step(c, 'tickets').details.join(' ')).not.toMatch(/Places PMR : oui/);
    expect(step(c, 'transport').details.join(' ')).toMatch(/Stationnement PMR à proximité : information inconnue/);
  });

  it('L12 vérification ancienne : libellé lisible, pas un nom technique', async () => {
    const c = await at(await place('Vérifié Jadis', [['ENTRANCE_STEP_FREE', 'yes', 'VERIFIED', { verifiedAt: new Date('2025-01-01') }], ['ACCESSIBLE_TOILET', 'yes']]));
    const d = step(c, 'accessibility').details.join(' ');
    expect(d).toMatch(/Entrée de plain-pied.*revérifier/);
    expect(d).not.toMatch(/ENTRANCE_STEP_FREE/);
  });

  it('L13 besoin d’ascenseur sans information : à confirmer, jamais supposé', async () => {
    const c = await at(good, who({}, { accessNeeds: ['elevator'] }));
    expect(c.place!.needs[0].result).toBe('unknown');
    expect(c.feasibility).toBe('needs_confirmation');
  });

  it('L14 accompagné : place de l’accompagnant à réserver, refus du lieu signalé', async () => {
    const p = who({}, { needsCompanion: true });
    expect(step(await at(good, p), 'tickets').userActions[0]).toMatch(/accompagnant/);
    const c = await at(await place('Sans Accompagnant', [...GOOD, ['COMPANION_POLICY', 'non']]), p);
    expect(why(c)).toMatch(/Accompagnant·e non accepté/);
  });
});

describe('Fauteuil choisi sans besoin renseigné', () => {
  const p = () => who({}, { accessNeeds: [] });
  it('L15 l’application prévient et ne dit pas « prêt »', async () => {
    const c = await at(good, p());
    expect(c.feasibility).toBe('needs_confirmation');
    expect(why(c)).toMatch(/fauteuil.*« Entrée sans marche »/);
    expect(step(c, 'accessibility').status).toBe('action_required');
  });

  it('L16 lieu avec marches et aucun besoin : jamais « prêt », pour personne', async () => {
    const id = await place('Marches Sans Besoin', [['ENTRANCE_STEP_FREE', 'no'], ['ACCESSIBLE_TOILET', 'yes']]);
    for (const prof of [p(), who({ mobilityModes: [], transportPrefs: ['car'] }, { accessNeeds: [] })]) {
      const c = await at(id, prof);
      expect(c.feasibility).toBe('needs_confirmation');
      expect(why(c)).toMatch(/non accessible/);
      expect(step(c, 'accessibility').status).toBe('warning');
    }
  });

  it('L17 accessibilité inconnue : une raison est toujours affichée', async () => {
    const c = await at(await place('Rien De Connu', []), who({ mobilityModes: [], transportPrefs: ['car'] }, { accessNeeds: [] }));
    expect(c.feasibility).toBe('needs_confirmation');
    expect(why(c)).toMatch(/Accessibilité inconnue/);
  });

  it('L18 Copilot : « je suis en fauteuil, trouve-moi un restaurant »', async () => {
    const city = `Rouleville Copilot ${TAG}`;
    await place('Copilot Marches', [['ENTRANCE_STEP_FREE', 'no']], { city });
    await place('Copilot Plain-pied', GOOD, { city });
    const v = await newUser();
    await v.patch('/api/v1/me/profile', { city });
    let conversationId: string | undefined;
    const ask = async (message: string) => {
      const r = await v.post('/api/v1/assistant/messages', { message, conversationId });
      conversationId = r.body.conversationId;
      return r.body;
    };
    const names = (r: any) => JSON.stringify(r);
    const r = await ask('Je suis en fauteuil, trouve-moi un restaurant');
    expect(names(r)).toContain('Copilot Plain-pied');
    expect(names(r)).not.toContain('Copilot Marches');
    expect(names(r)).toMatch(/entrée sans marche/);
    expect(names(r)).toMatch(/Besoins et routines/);
    // Cette phrase révèle un handicap : la conversation ne part plus vers un modèle externe.
    expect(classifySensitivity('Je suis en fauteuil, trouve-moi un restaurant').sensitive).toBe(true);
    // La conversation s'en souvient, sans rien écrire dans le profil.
    const again = await ask('Trouve un restaurant');
    expect(names(again)).not.toContain('Copilot Marches');
    expect((await v.get('/api/v1/me/profile')).body.sensitive.accessNeeds).toEqual([]);
    // Un plan demandé en une phrase prévient aussi.
    const planned = await ask('Je suis en fauteuil, organise un restaurant samedi soir');
    expect(names(planned)).toMatch(/fauteuil.*« Entrée sans marche »/);
  });
});

describe('Trajet', () => {
  it('T01 arrêt accessible préféré à un arrêt déclaré non accessible, même plus rapide', async () => {
    const c = await at(good);
    const t = c.travel as any;
    expect(t.method).toBe('calculated');
    expect([...rides(t.outbound), ...rides(t.inbound)].map((r: any) => r.line)).toEqual(['L1', 'L1']);
    expect(step(c, 'transport').status).not.toBe('ok');
  });

  it('T02 aucune autre desserte : le trajet est montré, avec l’alerte en raison principale', async () => {
    const id = await place('Colline', GOOD, { pos: NEAR_Y });
    const c = await at(id);
    expect(rides((c.travel as any).outbound)[0]).toMatchObject({ line: 'L5', vehicleAccessibility: 'declared_not_accessible' });
    expect((c.travel as any).outbound.accessibility).toBe('not_confirmed');
    expect(c.feasibility).toBe('needs_confirmation');
    expect(why(c)).toMatch(/déclaré.*non accessible.*L5/);
    expect(step(c, 'transport').status).toBe('warning');
  });

  it('T03 trajet non confirmé : un fauteuil n’obtient jamais « prêt », un piéton oui', async () => {
    const c = await at(good);
    expect(c.feasibility).toBe('needs_confirmation');
    expect(why(c)).toMatch(/Accessibilité du trajet non confirmée/);
    const w = await at(good, who({ mobilityModes: ['walking'] }, { accessNeeds: [] }));
    expect(w.feasibility).toBe('ready');
  });

  it('T04 obstacle publié près du trajet, à l’aller comme au retour, même sans itinéraire calculé', async () => {
    const o = await prisma.obstacleReport.create({ data: { userId: u.userId, kind: 'STOP_INACCESSIBLE', lat: 45.77, lon: 4.86, status: 'PUBLISHED', expiresAt: new Date(Date.now() + 400 * 86400_000) } });
    try {
      expect(why(await at(good))).toMatch(/1 obstacle signalé près du trajet : arrêt inaccessible/);
      const c = await at(good, who({ transportPrefs: ['taxi'] }));
      expect(c.travel).toMatchObject({ method: 'fixed_estimate' });
      expect((c.travel as any).obstacles).toHaveLength(1);
      expect(why(c)).toMatch(/obstacle/);
    } finally {
      await prisma.obstacleReport.delete({ where: { id: o.id } });
    }
  });

  it('T05 distance de roulage maximale respectée, sinon forfait annoncé', async () => {
    const id = await place('Un Peu Loin', GOOD, { pos: { lat: 45.7735, lon: 4.8635 } });
    const short = await at(id, who({}, { maxWalkMinutes: 5 }));
    expect(short.travel?.method).toBe('fixed_estimate');
    expect((short.travel as any).reason).toMatch(/marche maximale 5 min/);
    const long = await at(id, who({}, { maxWalkMinutes: 20 }));
    expect(long.travel?.method).toBe('calculated');
    for (const l of (long.travel as any).outbound.legs) if (l.kind === 'walk') expect(l.minutes).toBeLessThanOrEqual(20);
  });

  it('T06 correspondance de 5 min : manquée en fauteuil (marge 6 min), pas à pied (4 min)', () => {
    const to = { ...NEAR_E, label: 'Terminus' };
    const go = (p: FullProfile) => rides(earliestArrival(net, A, to, new Date(paris('11T14:00:00')), journeyOptions(p)))[1].departure;
    expect(go(who({ mobilityModes: ['walking'] }))).toBe(paris('11T14:15:00'));
    expect(go(who())).toBe(paris('11T14:35:00'));
    // Une marge choisie par la personne est respectée.
    expect(journeyOptions(who({}, { transferBufferMinutes: 12 })).transferBufferS).toBe(720);
    expect(journeyOptions(who({}, { transferBufferMinutes: 3 })).transferBufferS).toBe(180);
  });

  it('T07 marge aussi au premier arrêt : jamais arriver à la seconde du départ', async () => {
    const t = (await at(good, who(), 'restaurant lundi 19h05')).travel as any;
    for (const j of [t.outbound, t.inbound]) {
      const i = j.legs.findIndex((l: any) => l.kind === 'ride');
      expect(min(j.legs[i - 1].arrival, j.legs[i].departure)).toBeGreaterThanOrEqual(6);
    }
  });

  it('T08 lieu hors de portée des arrêts, et sans arrêt habituel : forfait, dit et à confirmer', async () => {
    const c = await at(await place('Hors Réseau', GOOD, { pos: FAR }));
    expect(c.travel?.method).toBe('fixed_estimate');
    expect(c.feasibility).toBe('needs_confirmation');
    expect(why(c)).toMatch(/forfaitaire \(45 min\)/);
    const n = await at(good, who({}, { homeStopId: null }));
    expect((n.travel as any).reason).toMatch(/arrêt de départ habituel/);
    expect(why(n)).toMatch(/forfaitaire/);
  });

  it('T09 transport adapté ou taxi seul : à réserver, aucun véhicule supposé', async () => {
    for (const pref of ['adapted_transport', 'taxi']) {
      const c = await at(good, who({ transportPrefs: [pref] }));
      expect(c.travel?.method).toBe('fixed_estimate');
      expect(c.feasibility).toBe('needs_confirmation');
      expect(why(c)).toMatch(/à réserver/);
      expect(step(c, 'transport').userActions.join(' ')).toMatch(/Réserver/);
    }
  });

  it('T10 Lyon sans horaires TCL : forfait et explication exacte, pas « choisissez un arrêt »', async () => {
    setTransitSnapshots([transitSnapshot('stan')!]);
    try {
      const c = await at(good, who({}, { homeStopId: null }));
      expect(c.travel?.method).toBe('fixed_estimate');
      expect((c.travel as any).reason).toMatch(/Horaires du réseau TCL non disponibles/);
      expect(c.travel!.alternatives.map((a) => a.id)).toEqual(['optibus', 'tcl_info']);
      expect(c.feasibility).toBe('needs_confirmation');
      const stan = transitSnapshot('stan')!.stops[0].id;
      expect(((await at(good, who({}, { homeStopId: stan }))).travel as any).reason).toMatch(/TCL non disponibles/);
      const r = await u.post('/api/v1/move/journeys', { from: { lat: 45.75, lon: 4.83 }, to: { placeId: good }, departAt: paris('11T14:00:00') });
      expect(r.status).toBe(503);
    } finally {
      setTransitSnapshots([transitSnapshot('stan')!, net]);
    }
  });
});

describe('Retour du soir, minuit, changement d’heure', () => {
  it('H01 retour : premier départ utile après la fin, pas le dernier avant l’heure limite', async () => {
    const c = await at(good, who({}, { returnBy: '23:30' }));
    const inbound = (c.travel as any).inbound;
    expect(c.window!.end).toBe(paris('11T21:00:00'));
    expect(min(c.window!.end, inbound.departure)).toBeLessThan(45);
    expect(new Date(inbound.arrival).getTime()).toBeLessThan(new Date(paris('11T23:30:00')).getTime());
    expect(step(c, 'transport').details.join(' ')).toMatch(/Retour avant votre heure limite/);
  });

  it('H02 dernier retour de la soirée : dit clairement', async () => {
    const c = await at(good, who(), 'restaurant lundi 20h15'); // fin 22 h 15, dernier passage 22 h 50
    expect(rides((c.travel as any).inbound)[0].departure).toBe(paris('11T22:50:00'));
    expect((c.travel as any).lastReturn).toBe(true);
    expect(why(c)).toMatch(/Dernier retour/);
    expect(((await at(good)).travel as any).lastReturn).toBe(false);
  });

  it('H03 sortie finissant après minuit : jamais d’attente jusqu’au premier bus du matin', async () => {
    const c = await at(good, who(), 'restaurant lundi 22h30'); // fin 0 h 30, premier bus à 5 h 10
    const t = c.travel as any;
    expect(t.inbound).toBeNull();
    expect(t.inboundReason).toMatch(/Plus de transport en commun utilisable.*05:00/);
    expect(why(c)).toMatch(/Pas de retour en transports en commun/);
    expect(step(c, 'transport').status).toBe('warning');
  });

  it('H04 heure limite déjà passée au début de la sortie : dépassée, pas reportée au lendemain', async () => {
    const c = await at(good, who({}, { returnBy: '18:00' }));
    expect(c.returnDeadline).toBe(paris('11T18:00:00'));
    expect(why(c)).toMatch(/heure limite/);
    expect(step(c, 'transport').details.join(' ')).not.toMatch(/Retour avant votre heure limite/);
  });

  it('H05 heure limite « 01:00 » : la nuit suivante ; sans retour trouvé, aucune promesse', async () => {
    const c = await at(good, who({}, { returnBy: '01:00' }));
    expect(c.returnDeadline).toBe(paris('12T01:00:00'));
    const late = await at(good, who({}, { returnBy: '02:00' }), 'restaurant lundi 22h30');
    expect((late.travel as any).inbound).toBeNull();
    expect(step(late, 'transport').details.join(' ')).not.toMatch(/Retour avant votre heure limite/);
  });

  it('H06 changement d’heure : les horaires publiés gardent leur heure locale', () => {
    const o = journeyOptions(who());
    const first = (d: string, iso: string) => {
      const j = earliestArrival(fictif([d]), A, { ...NEAR_BC, label: 'B' }, new Date(iso), { ...o, avoidInaccessible: false });
      return j && rides(j)[0].departure;
    };
    // Dernière course fictive : 23 h 02. Une heure de décalage l'inventerait après minuit ou la ferait disparaître.
    expect(first('20270328', '2027-03-28T23:30:00+02:00')).toBeNull();
    expect(first('20270328', '2027-03-28T22:55:00+02:00')).toBe('2027-03-28T21:02:00.000Z');
    expect(first('20271031', '2027-10-31T22:55:00+01:00')).toBe('2027-10-31T22:02:00.000Z');
  });

  it('H07 fuseau du profil différent : les bus roulent à l’heure du réseau', () => {
    const o = journeyOptions(who({ timeZone: 'America/Martinique' }));
    expect(earliestArrival(net, A, { ...NEAR_BC, label: 'B' }, new Date(paris('11T23:30:00')), o)).toBeNull();
  });

  it('H08 heure de départ déjà passée : dit dans le plan', async () => {
    const c = await at(good, who({ mobilityModes: ['walking'], transportPrefs: ['car'] }), 'restaurant ce soir 19h', { now: new Date(paris('11T18:30:00')) });
    expect(why(c)).toMatch(/déjà passé/);
    expect(c.feasibility).toBe('needs_confirmation');
  });

  it('H09 dernier départ avant une heure : jamais un arrêt non accessible s’il existe une autre solution', () => {
    const o = journeyOptions(who());
    const j = latestDepartureBefore(net, A, { ...NEAR_BC, label: 'B' }, new Date(paris('11T15:00:00')), new Date(paris('11T18:30:00')), o)!;
    expect(rides(j)[0].line).toBe('L1');
  });
});

describe('Choix du lieu et changements après coup', () => {
  it('C01 plus de 200 lieux du même type : le lieu choisi n’est jamais remplacé, le meilleur est trouvé', async () => {
    const city = `Rouleville Grande ${TAG}`;
    await prisma.place.createMany({ data: Array.from({ length: 320 }, (_, i) => ({ name: `Resto ${i}`, category: 'RESTAURANT' as const, address: 'rue Fictive', city, latitude: 45.77, longitude: 4.86, origin: 'COMMUNITY' as const })) });
    const best = await place('ZZ Le Seul Connu', GOOD, { city });
    const many = await prisma.place.findMany({ where: { city, name: { startsWith: 'Resto' } }, select: { id: true } });
    const p = who({ city });
    expect((await plan(p)).place!.placeId).toBe(best);
    // Le dernier est dans une autre ville que celle du profil.
    for (const id of [many[0].id, many[150].id, many[319].id, good]) expect((await at(id, p)).place!.placeId).toBe(id);
  });

  it('C02 lieu imposé disparu : dit, jamais remplacé en silence', async () => {
    const gone = await place('Bientôt Supprimé', GOOD);
    await prisma.place.delete({ where: { id: gone } });
    const c = await at(gone);
    expect(c.place).toBeNull();
    expect(c.feasibility).toBe('blocked');
    expect(why(c)).toMatch(/n’est plus disponible/);
  });

  it('C03 soin qui chevauche : signalé, non déplacé', async () => {
    const v = await newUser();
    await v.patch('/api/v1/me/profile', needsConsent);
    await v.post('/api/v1/calendar', { title: 'Infirmier', category: 'CARE', startAt: paris('11T20:00:00'), endAt: paris('11T20:30:00') });
    const c = await buildPlan(v.userId, 'restaurant lundi 19h', who(), { now: NOW, forcePlaceId: good });
    expect(step(c, 'timing').status).toBe('warning');
    expect(why(c)).toMatch(/non déplaçable/);
  });

  /** Validation par l'API : l'horloge réelle s'applique, d'où des dates relatives. */
  async function confirmed(id: string) {
    const v = await newUser();
    await v.patch('/api/v1/me/profile', { ...needsConsent, city: CITY, mobilityModes: ['electric_wheelchair'], transportPrefs: ['adapted_transport'], sensitive: { accessNeeds: ['step_free_entrance', 'elevator'], minDoorWidthCm: 85 } });
    const d = (await v.post('/api/v1/planner/plans', { intent: 'restaurant demain à 20h' })).body;
    const r = await v.post(`/api/v1/planner/plans/${d.id}/replan`, { placeId: id });
    expect(r.body.content.place.placeId).toBe(id);
    return { v, id: d.id as string };
  }

  it('C04 données changées entre l’affichage et la validation : relecture demandée', async () => {
    const id = await place('Change Avant', [...GOOD, ['ELEVATOR', 'yes']]);
    const { v, id: pid } = await confirmed(id);
    await prisma.report.create({ data: { placeId: id, userId: u.userId, type: 'WORKS' } });
    const r = await v.post(`/api/v1/planner/plans/${pid}/confirm`, { acknowledgeWarnings: true });
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe('plan_changed');
    expect(JSON.stringify(r.body.error.details.plan.content.feasibilityReasons)).toMatch(/travaux/);
  });

  it('C05 données changées APRÈS la validation : le plan validé affiche une alerte', async () => {
    const id = await place('Change Après', [...GOOD, ['ELEVATOR', 'yes']]);
    const { v, id: pid } = await confirmed(id);
    expect((await v.post(`/api/v1/planner/plans/${pid}/confirm`, { acknowledgeWarnings: true })).status).toBe(200);
    expect((await v.get(`/api/v1/planner/plans/${pid}`)).body.alerts).toEqual([]);
    await prisma.report.create({ data: { placeId: id, userId: u.userId, type: 'ELEVATOR_OUT_OF_ORDER' } });
    const a = (await v.get(`/api/v1/planner/plans/${pid}`)).body;
    expect(a.status).toBe('CONFIRMED');
    expect(a.alerts.join(' ')).toMatch(/Ascenseur.*à confirmer/);
    expect(a.alerts.join(' ')).toMatch(/ascenseur en panne/);
    await prisma.accessibilityAttribute.updateMany({ where: { placeId: id, key: 'ENTRANCE_STEP_FREE' }, data: { value: 'no' } });
    expect((await v.get(`/api/v1/planner/plans/${pid}`)).body.alerts.join(' ')).toMatch(/Entrée sans marche.*non satisfait/);
    await prisma.place.delete({ where: { id } });
    expect((await v.get(`/api/v1/planner/plans/${pid}`)).body.alerts.join(' ')).toMatch(/n’est plus disponible/);
  });

  it('C06 annulation : tout est retiré du planning, plus aucune alerte', async () => {
    const id = await place('Annulé', [...GOOD, ['ELEVATOR', 'yes']]);
    const { v, id: pid } = await confirmed(id);
    await v.post(`/api/v1/planner/plans/${pid}/confirm`, { acknowledgeWarnings: true });
    expect((await v.post(`/api/v1/planner/plans/${pid}/cancel`)).body.status).toBe('CANCELLED');
    expect(await prisma.calendarEvent.count({ where: { planId: pid } })).toBe(0);
    await prisma.report.create({ data: { placeId: id, userId: u.userId, type: 'CLOSED' } });
    expect((await v.get(`/api/v1/planner/plans/${pid}`)).body.alerts).toEqual([]);
  });

  it('C07 événement du lieu déprogrammé : dit dans la nouvelle version du plan', async () => {
    const id = await place('Salle Fictive', GOOD, { category: 'CONCERT_VENUE' });
    const e = await prisma.venueEvent.create({ data: { placeId: id, title: 'Concert fictif', startsAt: new Date(paris('11T20:30:00')) } });
    const shown = await at(id, who(), 'concert lundi soir');
    expect(shown.place!.event!.id).toBe(e.id);
    await prisma.venueEvent.delete({ where: { id: e.id } });
    const c = await at(id, who(), 'concert lundi soir', { forceEventId: e.id });
    expect(why(c)).toMatch(/n’est plus programmé/);
    expect(c.feasibility).not.toBe('ready');
  });

  it('C08 événement Freedom Night : daté par l’horloge du plan, accessibilité non publiée dite, puis disparition', async () => {
    const e = await prisma.cultureEvent.create({ data: { source: TAG, license: 'test', sourceId: '1', title: 'Expo fictive', types: ['Exposition'], city: CITY, lat: 45.77, lon: 4.86, startDate: new Date(paris('04T00:00:00')), endDate: new Date(paris('20T00:00:00')), allDay: true, venueName: 'Halle fictive' } });
    const c = await plan(who(), 'sortie', { cultureEventId: e.id });
    expect(c.place!.accessLevel).toBe('unknown');
    expect(c.feasibility).toBe('needs_confirmation');
    expect(c.window!.start).toBe(paris('08T20:00:00'));
    // À 21 h, l'horaire du jour est passé : le lendemain est proposé tant que l'événement dure.
    expect((await plan(who(), 'sortie', { cultureEventId: e.id, now: new Date(paris('08T21:00:00')) })).window!.start).toBe(paris('09T20:00:00'));
    await prisma.cultureEvent.delete({ where: { id: e.id } });
    // Comme à la validation : le lieu affiché est imposé, mais c'est bien l'événement qui a disparu.
    const g = await plan(who(), 'sortie', { cultureEventId: e.id, forcePlaceId: c.place!.placeId });
    expect(g.feasibility).toBe('blocked');
    expect(why(g)).toMatch(/Cet événement n’est plus disponible/);
  });
});

describe('Parcours émulateur (mobile/integration_test/wheelchair_journey_test.dart)', () => {
  it('E01 les libellés cherchés sur l’émulateur existent dans les réponses réelles', async () => {
    const v = await newUser();
    const { version } = (await v.get('/api/v1/me/consents/needs')).body;
    await v.patch('/api/v1/me/profile', {
      needsConsent: version, city: 'Paris', mobilityModes: ['electric_wheelchair'], transportPrefs: ['adapted_transport'], onboardingCompleted: true,
      sensitive: { accessNeeds: ['step_free_entrance', 'accessible_toilet', 'wide_door'], minDoorWidthCm: 85, returnBy: '23:30' },
    });
    const p = (await v.post('/api/v1/planner/plans', { intent: 'restaurant samedi prochain à 19h' })).body;
    expect(p.content.place.name).toBe('Chez Margot');
    expect(p.content.feasibility).toBe('needs_confirmation');
    expect(p.content.feasibilityReasons.filter((r: string) => r.includes('Durée de trajet forfaitaire (45 min), non calculée'))).toHaveLength(1);
    // Constats et phrase de tête affichés à la place des raisons (vague 8).
    expect(p.content.headline).toContain('Information indispensable manquante : transport à réserver');
    expect(p.content.findings.map((f: any) => f.text)).toContain('Transport adapté : disponibilité non vérifiée.');
    expect(step(p.content, 'accessibility')).toMatchObject({ title: "Vérification de l'accessibilité", status: 'ok' });
    expect(step(p.content, 'accessibility').details.filter((d) => d.includes('Porte assez large (≥ 85 cm)'))).toHaveLength(1);
    expect(step(p.content, 'transport').title).toBe('Organisation du transport');
    expect(step(p.content, 'transport').userActions[0]).toContain('Réserver le transport adapté aller et retour');
    expect((await v.post(`/api/v1/planner/plans/${p.id}/confirm`, { acknowledgeWarnings: true })).status).toBe(200);
    const items = (await v.get('/api/v1/planner/plans')).body.items;
    expect(items).toHaveLength(1);
    expect((await v.get('/api/v1/home')).body.upcomingPlans.map((x: any) => x.title)).toContain(p.title);
    const report = await v.post(`/api/v1/places/${p.content.place.placeId}/reports`, { type: 'WORKS', description: 'Signalement fictif E2E' });
    expect(report.status).toBe(201);
    try {
      expect((await v.get(`/api/v1/planner/plans/${p.id}`)).body.alerts).toEqual(['Signalement en cours sur ce lieu, non vérifié : travaux.']);
    } finally {
      await prisma.report.delete({ where: { id: report.body.id } });
    }
  });
});
