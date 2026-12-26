import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import type { AccessKey, InfoStatus, PlaceCategory, ReportType } from '@prisma/client';
import { prisma } from '../src/lib/prisma';
import { addLocalDays, atLocalTime, localParts } from '../src/lib/tz';
import { NETWORKS } from '../src/modules/move/networks';
import { buildSnapshot, earliestArrival, freshness, latestDepartureBefore, missingNetworks, setTransitSnapshots, transitSnapshot, type RawSnapshot, type Snapshot } from '../src/modules/move/transit';
import { buildPlan, type BuildOptions, type PlanContent } from '../src/modules/planner/engine';
import { findFallbacks } from '../src/modules/planner/fallback';
import { withoutNeeds } from '../src/modules/profile/consent';
import { EMPTY_SENSITIVE, getFullProfile, type FullProfile, type Sensitive } from '../src/modules/profile/service';
import { newUser, needsConsent, type TestUser } from './helpers';

/**
 * Vague 8 : scénarios du quotidien, constats et plan de repli (docs/SCENARIOS_VAGUE8.md).
 * Lieux, événements et réseau « tcl » ENTIÈREMENT FICTIFS. L'API suit l'horloge réelle : dates relatives à aujourd'hui.
 */
const TZ = 'Europe/Paris';
const TAG = `w8-${Date.now()}`;
const CITY = `Replyville ${TAG}`;
const PLANS = '/api/v1/planner/plans';
const day = (n: number, time = '19:00') => atLocalTime(addLocalDays(new Date(), n, TZ), time, TZ);
const ymd = (d: Date) => { const p = localParts(d, TZ); return `${p.year}${String(p.month).padStart(2, '0')}${String(p.day).padStart(2, '0')}`; };
const JOURS = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi'];
/** « jeudi », pour la date à n jours : jamais aujourd'hui ni demain. */
const wd = (n: number) => JOURS[localParts(day(n), TZ).weekday];

const stop = (id: string, lat: number, lon: number) => ({ id, name: `Arrêt ${id} fictif`, lat, lon, parent: null, gtfsWheelchair: 'yes' as const, osmWheelchair: null, osmId: null });
/** Une ligne fictive, toutes les 20 min de 5 h à 23 h. */
function fictif(dates: string[]): Snapshot {
  const trips: RawSnapshot['trips'] = [];
  for (let m = 5 * 60; m <= 23 * 60; m += 20) trips.push([0, 0, 0, 'yes', 0, [m * 60, 600, 0]], [0, 0, 0, 'yes', 1, [m * 60, 600, 0]]);
  return buildSnapshot(
    {
      source: { name: 'Réseau fictif', agency: 'Test', agencyUrl: 'https://exemple.invalid', agencyPhone: null, licence: 'test', url: 'https://exemple.invalid', feedVersion: null, validFrom: dates[0], validTo: dates.at(-1)!, sha256: '', osmMatchedStops: 0, gtfsWheelchairStops: 0, gtfsWheelchairTrips: 0 },
      stops: [stop('A', 45.75, 4.83), stop('B', 45.77, 4.86)],
      routes: [{ id: 'L1', short: 'L1', long: 'L1', type: 3, color: null }],
      services: [dates], headsigns: ['Direction fictive'], patterns: [[0, 1], [1, 0]], trips, transfers: [],
    },
    NETWORKS.find((n) => n.id === 'tcl')!,
  );
}
const span = (from: number, to: number) => Array.from({ length: to - from + 1 }, (_, i) => ymd(day(from + i)));
const net = fictif(span(-2, 40));
const HOME = 'tcl:A';
const NEAR_B = { lat: 45.7701, lon: 4.8601 };

type A3 = [AccessKey, string, InfoStatus?, object?];
const GOOD: A3[] = [['ENTRANCE_STEP_FREE', 'yes'], ['ACCESSIBLE_TOILET', 'yes']];
const placeIds: string[] = [];
async function place(name: string, o: { category?: PlaceCategory; attrs?: A3[]; city?: string; pos?: { lat: number; lon: number }; reports?: ReportType[]; phone?: string } = {}) {
  const pos = o.pos ?? NEAR_B;
  const p = await prisma.place.create({
    data: {
      name, category: o.category ?? 'RESTAURANT', address: '1 rue Fictive', city: o.city ?? CITY, latitude: pos.lat, longitude: pos.lon, origin: 'COMMUNITY', phone: o.phone,
      attributes: { create: (o.attrs ?? GOOD).map(([key, value, status = 'VERIFIED', extra]) => ({ key, value, status, verifiedAt: status === 'VERIFIED' ? new Date(Date.now() - 20 * 86400_000) : null, collectedAt: new Date(Date.now() - 20 * 86400_000), ...extra })) },
      ...(o.reports ? { reports: { create: o.reports.map((type) => ({ type, userId: u.userId })) } } : {}),
    },
  });
  placeIds.push(p.id);
  return p.id;
}

let u: TestUser;
let base: FullProfile;
const who = (o: Partial<FullProfile> = {}, s: Partial<Sensitive> = {}): FullProfile => ({
  ...base, city: CITY, mobilityModes: ['manual_wheelchair'], transportPrefs: ['public_transport'], ...o,
  sensitive: { ...EMPTY_SENSITIVE, accessNeeds: ['step_free_entrance'], homeStopId: HOME, ...s },
});
const plan = (text: string, p = who(), o: BuildOptions = {}) => buildPlan(u.userId, text, p, o);
const step = (c: PlanContent, id: string) => c.steps.find((s) => s.id === id)!;
const why = (c: PlanContent) => c.feasibilityReasons.join(' | ');
const of = (c: PlanContent, state: string) => c.findings!.filter((f) => f.state === state).map((f) => `${f.topic} : ${f.text}`).join(' | ');
const hm = (iso: string) => new Date(iso).toLocaleTimeString('fr-FR', { timeZone: TZ, hour: '2-digit', minute: '2-digit' });

/** Compte réel (API), avec profil et plan. */
async function account(sensitive: object = {}, profile: object = {}) {
  const v = await newUser();
  const r = await v.patch('/api/v1/me/profile', { ...needsConsent, city: CITY, mobilityModes: ['manual_wheelchair'], transportPrefs: ['public_transport'], onboardingCompleted: true, ...profile, sensitive: { accessNeeds: ['step_free_entrance'], essentialNeeds: ['step_free_entrance'], homeStopId: HOME, ...sensitive } });
  if (r.status !== 200) throw new Error(JSON.stringify(r.body));
  return v;
}
async function planned(v: TestUser, placeId = good, intent = `restaurant ${wd(3)} à 19h`) {
  const d = (await v.post(PLANS, { intent })).body;
  if (d.content.place.placeId === placeId) return d;
  const r = await v.post(`${PLANS}/${d.id}/replan`, { placeId });
  expect(r.status).toBe(200);
  return r.body;
}
const confirm = (v: TestUser, id: string) => v.post(`${PLANS}/${id}/confirm`, { acknowledgeWarnings: true });
const ask = async (v: TestUser, id: string, issues: string[]) => {
  const r = await v.post(`${PLANS}/${id}/fallbacks`, { issues });
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return r.body as { solutions: any[]; excluded: string[]; note: string; placeGone: boolean };
};
const apply = (v: TestUser, id: string, issues: string[], solutionId: string) => v.post(`${PLANS}/${id}/fallbacks/apply`, { issues, solutionId });
const events = (v: TestUser) => prisma.calendarEvent.findMany({ where: { userId: v.userId }, orderBy: { startAt: 'asc' } });

let good = '';
beforeAll(async () => {
  setTransitSnapshots([transitSnapshot('stan')!, net]);
  u = await newUser();
  base = await getFullProfile(u.userId);
  good = await place('Bon Accueil', { phone: '01 00 00 00 00' });
  await place('Deuxième Table');
});
afterAll(async () => {
  setTransitSnapshots();
  await prisma.place.deleteMany({ where: { id: { in: placeIds } } });
  await prisma.cultureEvent.deleteMany({ where: { source: TAG } });
});

describe('Constats : vérifié, incertain, manquant, obstacle', () => {
  it('F01 chaque état de besoin va sous le bon titre ; « déclaré » n’est jamais « vérifié »', async () => {
    const id = await place('Quatre États', { attrs: [['ENTRANCE_STEP_FREE', 'yes'], ['ACCESSIBLE_TOILET', 'yes', 'DECLARED'], ['ELEVATOR', 'no', 'DECLARED']] });
    const p = who({}, { accessNeeds: ['step_free_entrance', 'accessible_toilet', 'elevator', 'quiet_space'], essentialNeeds: ['step_free_entrance'] });
    const c = await plan(`restaurant ${wd(3)} 19h`, p, { forcePlaceId: id });
    expect(of(c, 'verified')).toMatch(/Entrée sans marche : Oui, vérifié sur place/);
    expect(of(c, 'uncertain')).toMatch(/Toilettes.*pas vérifié sur place/);
    expect(of(c, 'obstacle')).toMatch(/Ascenseur/);
    expect(c.findings!.filter((f) => f.state === 'missing' && f.text === 'Aucune information.')).toHaveLength(1);
    expect(c.findings!.every((f) => ['verified', 'uncertain', 'missing', 'obstacle'].includes(f.state) && f.text && f.topic)).toBe(true);
  });

  it('F02 information indispensable manquante : dite en tête, jamais « accessible garanti »', async () => {
    const id = await place('Rien de Connu', { attrs: [] });
    const c = await plan(`restaurant ${wd(3)} 19h`, who(), { forcePlaceId: id });
    expect(c.headline).toMatch(/Information indispensable manquante : entrée sans marche/);
    expect(JSON.stringify(c)).not.toMatch(/accessible garanti|garantie? accessible/i);
    expect(c.feasibility).not.toBe('ready');
  });

  it('F03 ancien, contesté, signalé : incertain ou obstacle, avec la raison', async () => {
    const old = await place('Vieille Fiche', { attrs: [['ENTRANCE_STEP_FREE', 'yes', 'DECLARED', { collectedAt: new Date('2019-01-01') }]] });
    const a = await plan(`restaurant ${wd(3)} 19h`, who(), { forcePlaceId: old });
    expect(of(a, 'uncertain')).toMatch(/Entrée sans marche/);
    expect(a.headline).toMatch(/à revérifier/);
    const works = await place('Travaux', { reports: ['WORKS'] });
    const b = await plan(`restaurant ${wd(3)} 19h`, who(), { forcePlaceId: works });
    expect(b.findings!.find((f) => f.topic === 'Signalement')).toMatchObject({ state: 'obstacle', source: 'Signalé par une personne, non vérifié' });
  });

  it('F04 trajet calculé = horaires théoriques (incertain) ; réservation et ouverture = manquant', async () => {
    const c = await plan(`restaurant ${wd(3)} 19h`, who(), { forcePlaceId: good });
    expect(c.travel!.method).toBe('calculated');
    expect(of(c, 'uncertain')).toMatch(/Horaires du trajet/);
    expect(c.findings!.filter((f) => f.state === 'verified').map((f) => f.topic)).toEqual(['Entrée sans marche', 'Votre planning']);
    expect(of(c, 'missing')).toMatch(/Horaires d’ouverture/);
    expect(c.findings!.find((f) => f.topic === 'Place sur place')!.action).toEqual({ label: 'Appeler le lieu', phone: '01 00 00 00 00' });
  });

  it('F05 retrait de l’accord : constats, phrase de tête et choix de repli effacés', async () => {
    const v = await account();
    const p = await planned(v);
    expect(p.content.findings.length).toBeGreaterThan(0);
    // Un soin cité dans l'étape « Contraintes horaires » ne doit pas survivre au retrait.
    await v.post('/api/v1/calendar', { title: 'Soin secret fictif', category: 'CARE', startAt: day(3, '20:00'), endAt: day(3, '20:30') });
    const cited = (await v.post(PLANS, { intent: `restaurant ${wd(3)} à 19h` })).body;
    expect(JSON.stringify(cited.content)).toContain('Soin secret fictif');
    const { solutions } = await ask(v, p.id, ['transport']);
    const draft = (await apply(v, p.id, ['transport'], solutions[0].id)).body;
    expect(draft.content.adjustments).toBeTruthy();
    expect((await v.del('/api/v1/me/consents/needs')).status).toBe(200);
    for (const row of await prisma.plan.findMany({ where: { userId: v.userId } })) {
      expect(Object.keys(row.content as object)).not.toEqual(expect.arrayContaining(['findings']));
      expect(JSON.stringify(row.content)).not.toContain('Soin secret fictif');
      expect(row.content).not.toHaveProperty('headline');
      expect(row.content).not.toHaveProperty('adjustments');
      expect(row.content).not.toHaveProperty('newRuleReasons');
    }
    // Un plan sans constats reste lisible, et l'imprévu répond encore.
    expect((await v.get(`${PLANS}/${p.id}`)).status).toBe(200);
    expect((await v.post(`${PLANS}/${p.id}/fallbacks`, { issues: ['place'] })).status).toBe(200);
  });

  it('F06 ancien plan validé, sans constats : lisible, aucune fausse alerte due aux nouveaux textes', async () => {
    const v = await account();
    const id = await place('Ancien Format', { reports: ['WORKS'], category: 'CONCERT_VENUE' });
    const p = await planned(v, id, `concert ${wd(3)} à 20h`);
    expect((await confirm(v, p.id)).status).toBe(200);
    const row = await prisma.plan.findUniqueOrThrow({ where: { id: p.id } });
    const { findings: _f, headline: _h, newRuleReasons, ...c } = row.content as any;
    expect(newRuleReasons).toHaveLength(1);
    c.feasibilityReasons = c.feasibilityReasons.filter((r: string) => !newRuleReasons.includes(r)).map((r: string) => r.replace('Signalement en cours sur ce lieu, non vérifié', 'Signalement(s) en cours sur ce lieu, non vérifié(s)'));
    expect(JSON.stringify(c.feasibilityReasons)).toContain('(s)');
    await prisma.plan.update({ where: { id: p.id }, data: { content: c } });
    const g = await v.get(`${PLANS}/${p.id}`);
    expect(g.body.alerts).toEqual([]);
    expect(withoutNeeds(c)).toBeTruthy();
  });
});

describe('Scénarios', () => {
  it('S01 concert sans événement connu : dit, au lieu d’un horaire présenté comme sûr', async () => {
    const id = await place('Salle Vide', { category: 'CONCERT_VENUE' });
    const c = await plan(`concert ${wd(3)} soir`, who(), { forcePlaceId: id });
    expect(why(c)).toMatch(/Aucun événement connu dans ce lieu ce jour-là/);
    expect(hm(c.window!.start)).toBe('20:00');
    await prisma.venueEvent.create({ data: { placeId: id, title: 'Concert fictif', startsAt: day(3, '20:30') } });
    const d = await plan(`concert ${wd(3)} soir`, who(), { forcePlaceId: id });
    expect(why(d)).not.toMatch(/Aucun événement connu/);
    expect(hm(d.window!.start)).toBe('20:30');
  });

  it('S02 cinéma, shopping, musée : jamais « une table »', async () => {
    const table = (c: PlanContent) => /table/.test(step(c, 'tickets').userActions.join(' '));
    const cine = await plan(`cinéma ${wd(3)} soir`, who(), { forcePlaceId: await place('Ciné Fictif', { category: 'CINEMA' }) });
    expect(table(cine)).toBe(false);
    expect(step(cine, 'tickets').userActions[0]).toMatch(/séance/);
    expect(of(cine, 'missing')).toMatch(/Séance et heure exacte inconnues/);
    const shop = await plan(`shopping ${wd(3)} après-midi`, who(), { forcePlaceId: await place('Boutique Fictive', { category: 'SHOP' }) });
    expect(table(shop)).toBe(false);
    expect(step(shop, 'tickets').summary).toMatch(/Rien à réserver/);
    expect(hm(shop.window!.start)).toBe('15:00');
    expect(table(await plan(`musée ${wd(3)}`, who(), { forcePlaceId: await place('Musée Fictif', { category: 'MUSEUM' }) }))).toBe(false);
    expect(table(await plan(`restaurant ${wd(3)} 19h`, who(), { forcePlaceId: good }))).toBe(true);
  });

  it('S03 soirée étudiante : reconnue, 21 h à 1 h, retour de nuit sans bus signalé', async () => {
    const id = await place('Bar du Campus', { category: 'BAR' });
    const c = await plan(`soirée étudiante ${wd(3)}`, who(), { forcePlaceId: id });
    expect(c.intent.activityLabel).toBe('soirée étudiante');
    expect([hm(c.window!.start), hm(c.window!.end)]).toEqual(['21:00', '01:00']);
    expect(why(c)).toMatch(/Pas de retour en transports en commun trouvé/);
    expect(of(c, 'obstacle')).toMatch(/Retour/);
    expect(c.headline ?? '').not.toMatch(/accessible/);
  });

  it('S04 sortie entre amis : groupe compris dans la réservation, pas un hôtel', async () => {
    await place('Bar des Amis', { category: 'BAR' });
    const c = await plan('sortie entre amis ce week-end', who());
    expect(['BAR', 'RESTAURANT']).toContain(c.place!.category);
    expect(c.intent.withOthers).toBe(true);
    expect(step(c, 'tickets').userActions[0]).toMatch(/pour le groupe/);
    expect(step(c, 'preparation').details.join(' ')).toMatch(/groupe/);
  });

  it('S05 nuit sur place : retour le lendemain, durée selon la distance, ni chambre ni train promis', async () => {
    const id = await place('Hôtel Fictif', { category: 'HOTEL', city: `Loinville ${TAG}`, pos: { lat: 48.85, lon: 2.35 } });
    const c = await plan(`une nuit sur place ${wd(3)}`, who({}, { returnBy: '23:00' }), { forcePlaceId: id });
    const nights = (new Date(c.window!.end).getTime() - new Date(c.window!.start).getTime()) / 3600_000;
    expect(nights).toBeGreaterThan(15);
    expect(hm(c.window!.end)).toBe('11:00');
    expect(why(c)).toMatch(/1 nuit sur place : hébergement adapté à trouver et à réserver vous-même/);
    expect(why(c)).toMatch(/Train, car ou route à organiser et à vérifier vous-même/);
    expect(why(c)).not.toMatch(/heure limite/);
    expect((c.travel as any).minutes).toBeGreaterThan(300);
    expect(c.returnDeadline).toBeNull();
    // Trajet compris dans la fenêtre, et non un forfait de 45 min.
    expect(new Date(c.window!.start).getTime() - new Date(c.window!.departure).getTime()).toBeGreaterThan(5 * 3600_000);
  });

  it('S06 voyage à la journée : aller et retour le même jour', async () => {
    const id = await place('Musée Voisin', { category: 'MUSEUM' });
    const c = await plan(`excursion d’une journée ${wd(3)}`, who(), { forcePlaceId: id });
    expect(c.intent.nights).toBeUndefined();
    expect([hm(c.window!.start), hm(c.window!.end)]).toEqual(['10:00', '17:00']);
  });

  it('S07 minuit : le bon jour, préparation la veille au soir', async () => {
    const c = await plan(`restaurant ${wd(3)} soir à minuit`, who({ transportPrefs: ['taxi'] }), { forcePlaceId: good });
    expect(c.window!.start).toBe(day(4, '00:00').toISOString());
    expect(new Date(c.window!.prepStart) < day(4, '00:00')).toBe(true);
    expect(c.intent.dateLabel).toMatch(/^nuit du /);
    expect(of(c, 'uncertain')).toMatch(/Retour de nuit/);
  });

  it('S08 accompagnement : présence à confirmer, deux places demandées', async () => {
    const id = await place('Ciné à Deux', { category: 'CINEMA' });
    const c = await plan(`cinéma ${wd(3)} soir`, who({}, { needsCompanion: true }), { forcePlaceId: id });
    expect(step(c, 'tickets').userActions[0]).toMatch(/accompagnant·e/);
    expect(of(c, 'missing')).toMatch(/Votre accompagnant·e : Présence à confirmer/);
  });

  it('S09 aucun « (s) » dans un plan, et un titre daté plutôt que « demain »', async () => {
    const id = await place('Beaucoup de Réserves', { attrs: [], reports: ['WORKS', 'OBSTACLE'] });
    const c = await plan('restaurant demain à 20h', who({}, { accessNeeds: ['step_free_entrance', 'accessible_toilet', 'elevator'], routines: [{ label: 'Routine fictive', days: [0, 1, 2, 3, 4, 5, 6], startTime: '20:00', endTime: '20:15', fixed: false }] as any }), { forcePlaceId: id });
    expect(JSON.stringify(c)).not.toContain('(s)');
    expect(why(c)).toMatch(/3 informations d'accessibilité à confirmer/);
    expect(why(c)).toMatch(/Signalements en cours sur ce lieu, non vérifiés/);
    const v = await account();
    expect((await v.post(PLANS, { intent: 'restaurant demain à 20h' })).body.title).not.toMatch(/demain/);
  });
});

describe('Un imprévu ? Plan de repli', () => {
  it('R01 transport indisponible : autre mode et autre départ réels, plan d’origine intact', async () => {
    const v = await account({}, { transportPrefs: ['public_transport', 'taxi'] });
    const p = await planned(v);
    expect(p.content.travel.method).toBe('calculated');
    const before = await prisma.plan.findUniqueOrThrow({ where: { id: p.id } });
    const { solutions, note } = await ask(v, p.id, ['transport']);
    const titles = solutions.map((s) => s.title);
    expect(titles).toEqual(expect.arrayContaining(['Prendre un taxi accessible', 'Partir plus tôt à l’aller', 'Prendre le retour suivant', 'Réserver le transport adapté']));
    expect(titles).not.toContain('Prendre les transports en commun');
    expect(solutions.find((s) => s.title === 'Réserver le transport adapté').contacts[0].phone).toBe('04 37 25 24 24');
    expect(solutions.every((s) => Array.isArray(s.toConfirm) && s.changes.length)).toBe(true);
    const earlier = solutions.find((s) => s.title === 'Partir plus tôt à l’aller');
    expect(new Date(earlier.window.departure) < new Date(p.content.window.departure)).toBe(true);
    const later = solutions.find((s) => s.title === 'Prendre le retour suivant');
    expect(new Date(later.window.homeArrival) > new Date(p.content.window.homeArrival)).toBe(true);
    expect(note).toMatch(/Rien n’est changé/);
    // Le contenu interne ne sort pas de l'API, et rien n'est écrit.
    expect(solutions.some((s) => 'content' in s || 'options' in s)).toBe(false);
    expect(await prisma.plan.findUniqueOrThrow({ where: { id: p.id } })).toEqual(before);
    expect(await prisma.plan.count({ where: { userId: v.userId } })).toBe(1);
  });

  it('R02 imprévu après validation : rien ne bouge avant la validation du remplaçant, puis tout bascule d’un coup', async () => {
    const v = await account();
    const p = await planned(v);
    expect((await confirm(v, p.id)).status).toBe(200);
    const planning = await events(v);
    const { solutions } = await ask(v, p.id, ['place']);
    const other = solutions.find((s) => s.kind === 'place');
    expect(other.title).toBe('Autre lieu : Deuxième Table');
    const r = await apply(v, p.id, ['place'], other.id);
    expect(r.status).toBe(201);
    expect(r.body).toMatchObject({ status: 'DRAFT', replacesId: p.id });
    expect(r.body.content.place.name).toBe('Deuxième Table');
    // Le plan d'origine n'est pas compté comme un conflit du remplaçant.
    expect(r.body.content.conflictKeys).toEqual([]);
    expect((await v.get(`${PLANS}/${p.id}`)).body.status).toBe('CONFIRMED');
    expect(await events(v)).toEqual(planning);
    // Un deuxième choix remplace le brouillon précédent.
    const again = await apply(v, p.id, ['place'], other.id);
    expect(await prisma.plan.count({ where: { userId: v.userId, status: 'DRAFT' } })).toBe(1);
    const done = await confirm(v, again.body.id);
    expect(done.status, JSON.stringify(done.body)).toBe(200);
    expect((await v.get(`${PLANS}/${p.id}`)).body.status).toBe('CANCELLED');
    const after = await events(v);
    expect(after).toHaveLength(3);
    expect(after.every((e) => e.planId === again.body.id)).toBe(true);
  });

  it('R03 deux imprévus en même temps : une solution combinée, ou rien d’incomplet', async () => {
    const v = await account({}, { transportPrefs: ['public_transport', 'taxi'] });
    const p = await planned(v);
    const { solutions } = await ask(v, p.id, ['transport', 'place']);
    const now = solutions.filter((s) => s.kind !== 'postpone');
    expect(now.length).toBeGreaterThan(0);
    expect(now.every((s) => s.kind === 'combined')).toBe(true);
    expect(now.some((s) => s.title === 'Autre lieu : Deuxième Table, et prendre un taxi accessible')).toBe(true);
    const pick = now.find((s) => s.title.endsWith('taxi accessible'));
    const d = (await apply(v, p.id, ['transport', 'place'], pick.id)).body;
    expect(d.content.place.name).toBe('Deuxième Table');
    expect(d.content.travel).toMatchObject({ method: 'fixed_estimate' });
    // Le choix du taxi survit au recalcul de la validation, sans modifier le profil.
    expect((await confirm(v, d.id)).status).toBe(200);
    expect((await v.get('/api/v1/me/profile')).body.transportPrefs).toEqual(['public_transport', 'taxi']);
  });

  it('R04 aide indisponible : version sans aide seulement si elle n’est pas dite indispensable', async () => {
    const id = await place('Avec Aide', { attrs: [...GOOD, ['COMPANION_POLICY', 'yes']] });
    const strict = await account({ needsCompanion: true, accessNeeds: ['step_free_entrance', 'companion_allowed'], essentialNeeds: ['step_free_entrance', 'companion_allowed'] });
    const a = await ask(strict, (await planned(strict, id)).id, ['companion']);
    expect(a.solutions.every((s) => s.kind === 'postpone')).toBe(true);
    expect(a.excluded.join(' ')).toMatch(/vous avez indiqué que cette aide est indispensable/);
    const unsaid = await account({ needsCompanion: true, essentialNeeds: null });
    expect((await ask(unsaid, (await planned(unsaid, id)).id, ['companion'])).excluded.join(' ')).toMatch(/vous n’avez pas indiqué si cette aide est indispensable/);
    const free = await account({ needsCompanion: true, accessNeeds: ['step_free_entrance', 'companion_allowed'], essentialNeeds: ['step_free_entrance'] });
    const c = await ask(free, (await planned(free, id)).id, ['companion']);
    const alone = c.solutions.find((s) => s.kind === 'without_companion');
    expect(alone.toConfirm.join(' ')).toMatch(/seulement si vous pouvez faire cette sortie sans cette aide/);
  });

  it('R05 soin qui chevauche : solution écartée et dite, soin jamais déplacé', async () => {
    const v = await account({}, { transportPrefs: ['public_transport', 'taxi'] });
    const p = await planned(v);
    const care = (await v.post('/api/v1/calendar', { title: 'Soin fictif', category: 'CARE', startAt: day(3, '20:00'), endAt: day(3, '20:30') })).body;
    const { solutions, excluded } = await ask(v, p.id, ['transport']);
    expect(solutions.every((s) => s.kind === 'postpone')).toBe(true);
    expect(excluded.join(' ')).toMatch(/solutions écartées : elles tombaient pendant un soin, une aide ou un engagement non déplaçable/);
    expect(JSON.stringify({ solutions, excluded })).not.toContain('Soin fictif');
    expect((await prisma.calendarEvent.findUniqueOrThrow({ where: { id: care.id } })).startAt.toISOString()).toBe(care.startAt);
  });

  it('R06 report : même heure, un jour sans conflit, jamais sur un soin', async () => {
    const v = await account();
    const p = await planned(v);
    await v.post('/api/v1/calendar', { title: 'Soin fictif', category: 'CARE', startAt: day(4, '19:30'), endAt: day(4, '20:00') });
    const { solutions } = await ask(v, p.id, ['place']);
    const later = solutions.filter((s) => s.kind === 'postpone');
    expect(later.map((s) => s.window.start)).toEqual([day(5).toISOString(), day(6).toISOString()]);
    const d = await apply(v, p.id, ['place'], later[0].id);
    expect(d.body.content.window.start).toBe(day(5).toISOString());
    expect(d.body.content.place.placeId).toBe(good);
  });

  it('R07 lieu supprimé : traité comme indisponible, un autre lieu est proposé', async () => {
    const v = await account();
    const id = await place('Bientôt Fermé');
    const p = await planned(v, id);
    await confirm(v, p.id);
    await prisma.place.delete({ where: { id } });
    const r = await ask(v, p.id, ['transport']);
    expect(r.placeGone).toBe(true);
    expect(r.solutions.some((s) => s.kind === 'postpone')).toBe(false);
    expect(r.solutions.every((s) => !s.title.includes('Bientôt Fermé'))).toBe(true);
    expect((await ask(v, p.id, ['place'])).solutions.map((s) => s.title)).toContain('Autre lieu : Bon Accueil');
  });

  it('R08 aucune solution : dit simplement, avec reporter ou annuler', async () => {
    const v = await account();
    const id = await place('Seul au Monde', { category: 'SPORT' });
    const p = await planned(v, id, `piscine ${wd(3)} à 15h`);
    await prisma.place.delete({ where: { id } });
    const r = await ask(v, p.id, ['place']);
    expect(r.solutions).toEqual([]);
    expect(r.note).toMatch(/Aucune solution trouvée.*reporter.*annuler/);
  });

  it('R09 plan passé, annulé, d’un autre compte, demande invalide', async () => {
    const v = await account();
    const p = await planned(v);
    const issues = ['transport'];
    const w = await account();
    for (const path of ['fallbacks', 'fallbacks/apply']) {
      expect((await w.post(`${PLANS}/${p.id}/${path}`, { issues, solutionId: '0123456789ab' })).status).toBe(404);
    }
    expect((await v.post(`${PLANS}/${p.id}/fallbacks`, { issues: [] })).status).toBe(400);
    expect((await v.post(`${PLANS}/${p.id}/fallbacks`, { issues: ['autre'] })).status).toBe(400);
    expect((await apply(v, p.id, issues, '0123456789ab')).body.error.code).toBe('solution_gone');
    const row = await prisma.plan.findUniqueOrThrow({ where: { id: p.id } });
    await expect(findFallbacks(v.userId, row, ['transport'], day(3, '19:05'))).rejects.toMatchObject({ code: 'plan_expired' });
    await v.post(`${PLANS}/${p.id}/cancel`);
    expect((await v.post(`${PLANS}/${p.id}/fallbacks`, { issues })).status).toBe(409);
  });

  it('R10 concert : autre événement réel le même soir, jamais « reporter le concert »', async () => {
    const v = await account();
    const mk = (n: string, title: string) => prisma.cultureEvent.create({ data: { source: TAG, license: 'test', sourceId: n, title, types: ['Concert'], city: CITY, lat: 45.7701, lon: 4.8601, startDate: day(3, '20:00'), endDate: day(3, '22:00'), venueName: `Salle ${n}` } });
    const one = await mk('a', 'Concert un');
    await mk('b', 'Concert deux');
    const p = (await v.post(PLANS, { cultureEventId: one.id })).body;
    const { solutions } = await ask(v, p.id, ['place']);
    expect(solutions[0].title).toBe('Aller voir « Concert deux »');
    // Que des lieux où un événement est connu ce soir-là, et aucun report.
    expect(solutions.every((s) => s.kind === 'place' && s.title.includes('«'))).toBe(true);
    const d = await apply(v, p.id, ['place'], solutions[0].id);
    expect(d.body).toMatchObject({ intent: 'Organiser ma sortie : Concert deux', replacesId: p.id });
    expect(d.body.content.cultureEvent.title).toBe('Concert deux');
  });

  it('R11 repli d’un repli : seul le dernier plan validé reste', async () => {
    const v = await account({}, { transportPrefs: ['public_transport', 'taxi'] });
    const p = await planned(v);
    await confirm(v, p.id);
    const one = (await ask(v, p.id, ['place'])).solutions.find((s) => s.kind === 'place');
    const d1 = (await apply(v, p.id, ['place'], one.id)).body;
    const two = (await ask(v, d1.id, ['transport'])).solutions.find((s) => s.title === 'Prendre un taxi accessible');
    const d2 = (await apply(v, d1.id, ['transport'], two.id)).body;
    expect(d2.content.place.placeId).toBe(d1.content.place.placeId);
    expect((await confirm(v, d2.id)).status).toBe(200);
    const rows = await prisma.plan.findMany({ where: { userId: v.userId } });
    expect(rows.filter((r) => r.status !== 'CANCELLED').map((r) => r.id)).toEqual([d2.id]);
    expect((await events(v)).every((e) => e.planId === d2.id)).toBe(true);
  });

  it('R12 export et suppression du compte : le lien entre plans suit', async () => {
    const v = await account();
    const p = await planned(v);
    const s = (await ask(v, p.id, ['place'])).solutions[0];
    const d = (await apply(v, p.id, ['place'], s.id)).body;
    const x = (await v.get('/api/v1/me/export')).body;
    expect(x.plans.find((y: any) => y.id === d.id).replacesId).toBe(p.id);
    expect((await v.del('/api/v1/me', { password: v.password })).status).toBe(204);
    expect(await prisma.plan.count({ where: { userId: v.userId } })).toBe(0);
  });
});

describe('Accueil', () => {
  it('H01 « Ensuite » : la sortie validée, son départ, puis les points ouverts', async () => {
    const v = await account({ needsCompanion: true });
    const p = await planned(v, await place('Bon Accueil', { attrs: [['ENTRANCE_STEP_FREE', 'yes', 'DECLARED'], ['ACCESSIBLE_TOILET', 'yes', 'DECLARED']], reports: ['WORKS'] }));
    await confirm(v, p.id);
    const h = (await v.get('/api/v1/home')).body;
    expect(h.next).toMatchObject({ category: 'OUTING', planId: p.id, route: `/plans/${p.id}`, location: 'Bon Accueil', ongoing: false, startAt: p.content.window.start, departAt: p.content.window.departure });
    const kinds = h.toConfirm.map((t: any) => t.kind);
    expect(kinds).toEqual(expect.arrayContaining(['plan_open', 'companion']));
    expect(JSON.stringify(h)).not.toContain('(s)');
    // La sortie n'est pas en conflit avec ses propres trajets.
    expect(kinds).not.toContain('conflict');
  });

  it('H02 changement du lieu depuis la validation, conflit, aide sans personne, brouillon', async () => {
    const v = await account();
    const id = await place('Change Accueil');
    const p = await planned(v, id);
    await confirm(v, p.id);
    expect((await v.get('/api/v1/home')).body.toConfirm.some((t: any) => t.kind === 'plan_changed')).toBe(false);
    await prisma.report.create({ data: { placeId: id, userId: u.userId, type: 'CLOSED' } });
    await v.post('/api/v1/calendar', { title: 'Aide fictive', category: 'HUMAN_AID', startAt: day(2, '09:00'), endAt: day(2, '10:00') });
    await v.post('/api/v1/calendar', { title: 'Rendez-vous fictif', category: 'APPOINTMENT', startAt: day(2, '09:30'), endAt: day(2, '10:30') });
    await v.post(PLANS, { intent: `restaurant ${wd(5)} à 19h` });
    const t = (await v.get('/api/v1/home')).body.toConfirm;
    expect(t.map((x: any) => x.kind)).toEqual(expect.arrayContaining(['plan_changed', 'conflict', 'helper', 'plan_draft']));
    expect(t.find((x: any) => x.kind === 'plan_changed')).toMatchObject({ planId: p.id, detail: 'Nouveau signalement, non vérifié : lieu fermé.' });
    await prisma.place.delete({ where: { id } });
    expect((await v.get('/api/v1/home')).body.toConfirm.find((x: any) => x.kind === 'plan_changed').detail).toMatch(/n’est plus disponible/);
  });

  it('H03 rien de prévu : pas de faux « Ensuite » ; réseau absent dit pour Lyon', async () => {
    const v = await newUser();
    const h = (await v.get('/api/v1/home')).body;
    expect(h.next).toBeNull();
    expect(h.toConfirm.map((t: any) => t.kind)).toEqual(['profile']);
    setTransitSnapshots([transitSnapshot('stan')!]);
    try {
      await v.patch('/api/v1/me/profile', { city: 'Lyon' });
      expect((await v.get('/api/v1/home')).body.transit).toMatchObject({ state: 'missing' });
      expect((await v.get('/api/v1/home')).body.transit.label).toMatch(/TCL \(Lyon\) non disponibles/);
    } finally {
      setTransitSnapshots([transitSnapshot('stan')!, net]);
    }
  });
});

describe('Horaires : fraîcheur et non-régression', () => {
  it('T01 à jour, expire bientôt, périmé, pas encore valable', () => {
    const s = transitSnapshot('stan')!;
    const at = (d: string) => freshness(s, new Date(`${d}T12:00:00+01:00`));
    expect(at('2027-01-10').state).toBe('current');
    expect(at('2027-02-15')).toMatchObject({ state: 'expiring' });
    expect(at('2027-02-24').label).toMatch(/expirent ce soir/);
    expect(at('2027-02-25')).toMatchObject({ state: 'expired', label: expect.stringMatching(/périmés depuis le 24\/02\/2027 : aucun trajet n’est calculé/) });
    expect(at('2026-10-01').state).toBe('not_started');
  });

  it('T02 fichier périmé : durée forfaitaire, aucun horaire présenté comme réel', async () => {
    setTransitSnapshots([transitSnapshot('stan')!, fictif(span(-30, -1))]);
    try {
      const c = await plan(`restaurant ${wd(3)} 19h`, who(), { forcePlaceId: good });
      expect(c.travel).toMatchObject({ method: 'fixed_estimate' });
      expect((c.travel as any).reason).toMatch(/périmés depuis le/);
      expect(c.timeline.some((t) => /calculé/.test(t.label))).toBe(false);
      const v = await account();
      expect((await v.get('/api/v1/home')).body.transit).toMatchObject({ state: 'expired' });
      const src = (await v.get('/api/v1/move/source')).body;
      expect(JSON.stringify(src)).toMatch(/expired/);
    } finally {
      setTransitSnapshots([transitSnapshot('stan')!, net]);
    }
  });

  it('T03 fin de période proche de la sortie : à revérifier', async () => {
    setTransitSnapshots([transitSnapshot('stan')!, fictif(span(-2, 8))]);
    try {
      const c = await plan(`restaurant ${wd(3)} 19h`, who(), { forcePlaceId: good });
      expect(c.travel!.method).toBe('calculated');
      expect(of(c, 'uncertain')).toMatch(/Fraîcheur des horaires/);
    } finally {
      setTransitSnapshots([transitSnapshot('stan')!, net]);
    }
  });

  it('T04 TCL absent : dit dans la source des horaires', async () => {
    setTransitSnapshots([transitSnapshot('stan')!]);
    try {
      expect(missingNetworks().map((m) => m.network)).toEqual(['TCL']);
      expect((await u.get('/api/v1/move/source')).body.missing[0].label).toMatch(/non disponibles/);
    } finally {
      setTransitSnapshots([transitSnapshot('stan')!, net]);
    }
  });

  it('T05 STAN : 40 trajets identiques à ceux calculés avant la vague 8', () => {
    const sample = JSON.parse(readFileSync(join(__dirname, 'fixtures/stan-sample.json'), 'utf8'));
    const s = transitSnapshot('stan')!;
    // Nouveau fichier d'horaires importé : refaire l'échantillon, sans quoi la comparaison n'a pas de sens.
    expect(s.raw.source.sha256).toBe(sample.feed);
    const byId = new Map(s.stops.map((x) => [x.id, x]));
    const sum = (j: any) => j && [j.departure, j.arrival, j.transfers, j.accessibility, j.declaredInaccessible.join('|'), ...j.legs.map((l: any) => (l.kind === 'ride' ? `${l.line}>${l.headsign}:${l.from.id}@${l.departure}-${l.to.id}@${l.arrival}` : `${l.kind}:${l.minutes}`))].join(' ; ');
    for (const r of sample.rows) {
      const pt = (id: string, label: string) => ({ lat: byId.get(id)!.lat, lon: byId.get(id)!.lon, label });
      const when = new Date(r.at);
      const j = r.mode === 'depart' ? earliestArrival(s, pt(r.from, 'A'), pt(r.to, 'B'), when, sample.options) : latestDepartureBefore(s, pt(r.from, 'A'), pt(r.to, 'B'), new Date(+when - 3 * 3600_000), when, sample.options);
      expect(sum(j) ?? null, `${r.from} → ${r.to}`).toEqual(r.journey);
    }
    expect(sample.rows.filter((r: any) => r.journey?.includes('@'))).toHaveLength(36);
  });
});
