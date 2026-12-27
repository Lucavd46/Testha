import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import type { PlaceCategory } from '@prisma/client';
import { prisma } from '../src/lib/prisma';
import { budgetOf, publishedCents, type Costs } from '../src/modules/ideas/budget';
import { isHoliday, openingAt, parseHours } from '../src/modules/ideas/hours';
import { searchIdeas, type IdeasInput } from '../src/modules/ideas/search';
import { NETWORKS } from '../src/modules/move/networks';
import { buildSnapshot, setTransitSnapshots, transitSnapshot, type RawSnapshot, type Snapshot } from '../src/modules/move/transit';
import { EMPTY_SENSITIVE, getFullProfile, type FullProfile, type Sensitive } from '../src/modules/profile/service';
import { newUser, needsConsent, type TestUser } from './helpers';

/**
 * F12 « Trouver une sortie qui rentre dans ma journée » : recette déterministe du fichier de vagues.
 * Ville, lieux, lignes et prix ENTIÈREMENT FICTIFS, Europe/Paris. Samedi 16 janvier 2027, 10 h.
 */
const CITY = `Idéeville ${Date.now()}`;
const NOW = new Date('2027-01-16T10:00:00+01:00');
const at = (hm: string, day = '2027-01-16') => new Date(`${day}T${hm}:00+01:00`);
const HOME = { lat: 45.75, lon: 4.83 };
const VENUE = { lat: 45.77, lon: 4.86 };
const stop = (id: string, p: { lat: number; lon: number }) => ({ id, name: id === 'A' ? 'Arrêt Maison' : 'Arrêt Salle', ...p, parent: null, gtfsWheelchair: 'yes' as const, osmWheelchair: null, osmId: null });

/** Aller et retour toutes les 30 min de 9 h à 22 h ; `lastReturn` coupe les retours. */
function network(lastReturn = 22 * 60): Snapshot {
  const patterns = [[0, 1], [1, 0]];
  const trips: RawSnapshot['trips'] = [];
  for (let m = 9 * 60; m <= 22 * 60; m += 30) trips.push([0, 0, 0, 'yes', 0, [m * 60, 15 * 60, 0]]);
  for (let m = 9 * 60; m <= lastReturn; m += 30) trips.push([0, 0, 0, 'yes', 1, [m * 60, 15 * 60, 0]]);
  return buildSnapshot({
    source: { name: 'Réseau fictif', agency: 'Test', agencyUrl: 'https://exemple.invalid', agencyPhone: null, licence: 'test', url: 'https://exemple.invalid', feedVersion: null, validFrom: '20270101', validTo: '20270430', sha256: '', osmMatchedStops: 0, gtfsWheelchairStops: 0, gtfsWheelchairTrips: 0 },
    stops: [stop('A', HOME), stop('B', VENUE)], routes: [{ id: 'N1', short: 'N1', long: 'N1', type: 3, color: null }],
    services: [['20270116', '20270117']], headsigns: ['Direction fictive'], patterns, trips, transfers: [],
  }, NETWORKS.find((n) => n.id === 'tcl')!);
}

let u: TestUser;
let base: FullProfile;
const who = (s: Partial<Sensitive> = {}, o: Partial<FullProfile> = {}): FullProfile => ({
  ...base, city: CITY, mobilityModes: ['electric_wheelchair'], transportPrefs: ['public_transport'], interests: [], ...o,
  sensitive: { ...EMPTY_SENSITIVE, accessNeeds: ['step_free_entrance'], homeStopId: 'tcl:A', maxWalkMinutes: 15, returnBy: '21:00', prepTimeMinutes: 0, ...s },
});
/** 28 € de billet publiés ; aller 4 €, retour 8 €, frais 2 €. */
const COSTS = { outbound: 400, inbound: 800, fees: 200 };
const search = (i: Partial<IdeasInput> = {}, p = who()) => searchIdeas(u.userId, { window: 'now', budgetCents: 4500, costs: COSTS, ...i }, NOW, p);

async function venue(name: string, o: { category?: PlaceCategory; hours?: string | null; step?: 'yes' | 'no' | null; isDemo?: boolean } = {}) {
  const step = o.step === undefined ? 'yes' : o.step;
  const p = await prisma.place.create({ data: {
    name, category: o.category ?? 'CONCERT_VENUE', address: '1 rue Fictive', city: CITY, latitude: VENUE.lat, longitude: VENUE.lon, origin: 'COMMUNITY', isDemo: o.isDemo ?? false, openingHours: o.hours ?? null,
    ...(step ? { attributes: { create: [{ key: 'ENTRANCE_STEP_FREE', value: step, status: 'VERIFIED', verifiedAt: new Date('2026-12-20'), collectedAt: new Date('2026-12-20') }] } } : {}),
  } });
  return p.id;
}
async function show(title: string, placeId: string, start: Date, end: Date, priceText: string | null = '28 €', o: object = {}) {
  const e = await prisma.cultureEvent.create({ data: { source: 'test', sourceId: randomUUID(), license: 'test', title, types: ['Concert'], startDate: start, endDate: end, allDay: false, venueName: title + ' (salle)', city: CITY, lat: VENUE.lat, lon: VENUE.lon, placeId, priceText, ...o } });
  return `culture:${e.id}`;
}
const clear = async () => {
  await prisma.cultureEvent.deleteMany({ where: { city: CITY } });
  await prisma.place.deleteMany({ where: { city: CITY } });
  await prisma.ideaNote.deleteMany({ where: { userId: u.userId } });
  await prisma.calendarEvent.deleteMany({ where: { userId: u.userId } });
};
type Result = Awaited<ReturnType<typeof searchIdeas>>;
const titles = (r: Result) => r.ideas.map((i) => i.title);
const why = (r: Result, title: string) => r.excluded.find((e) => e.title === title)?.reasons.map((x) => x.filter);

beforeAll(async () => {
  u = await newUser();
  await u.patch('/api/v1/me/profile', { ...needsConsent, city: 'Paris' });
  base = await getFullProfile(u.userId);
});
beforeEach(async () => {
  setTransitSnapshots([transitSnapshot('stan')!, network()]);
  await clear();
});
afterAll(async () => {
  await clear();
  setTransitSnapshots();
});

describe('F12 — budget en centimes', () => {
  const b = (o: { cap?: number | null; companion?: number | null; costs?: Costs; ticket?: number | null; reserve?: number } = {}) =>
    budgetOf({ capCents: o.cap === undefined ? 4500 : o.cap, reserveCents: o.reserve ?? null, withCompanion: o.companion !== undefined, usual: { ...COSTS, ...(o.companion !== undefined ? { companion: o.companion } : {}), ...o.costs }, ticketPublished: o.ticket === undefined ? 2800 : o.ticket });

  it('45 € − (28 + 4 + 8 + 2) = 3 € ; 6 € d’accompagnant donnent 3 € de dépassement', () => {
    expect(b()).toMatchObject({ state: 'within', knownCents: 4200, leftCents: 300, overCents: null });
    expect(b({ companion: 600 })).toMatchObject({ state: 'over', knownCents: 4800, leftCents: null, overCents: 300, text: '3 € de dépassement.' });
  });
  it('sans tarif retour, le total est incomplet, jamais compté à zéro', () => {
    const r = b({ costs: { inbound: null } });
    expect(r).toMatchObject({ state: 'incomplete', leftCents: null, missing: ['Trajet retour'] });
    expect(r.text).toContain('34 € connus');
    // 0 est une réponse.
    expect(b({ costs: { inbound: 0 } })).toMatchObject({ state: 'within', leftCents: 1100 });
  });
  it('montants connus déjà au-dessus : dépassement dit, même incomplet ; réserve comptée ; accompagnant inconnu signalé', () => {
    expect(b({ ticket: 5000, costs: { inbound: null } })).toMatchObject({ state: 'over', overCents: 1100, missing: ['Trajet retour'] });
    expect(b({ reserve: 500 })).toMatchObject({ state: 'over', overCents: 200 });
    expect(b({ companion: null })).toMatchObject({ state: 'incomplete', missing: ['Accompagnant·e'] });
    expect(b({ cap: null })).toMatchObject({ state: 'no_cap', leftCents: null });
  });
  it('tarif publié : un seul montant ou gratuit ; une fourchette reste inconnue', () => {
    expect([publishedCents('28 €'), publishedCents('Tarif unique : 12,5 €'), publishedCents('Entrée libre'), publishedCents('Gratuit')]).toEqual([2800, 1250, 0, 0]);
    expect([publishedCents('de 10 à 28 €'), publishedCents('Gratuit - 12 ans, 8 €'), publishedCents('Plein tarif 20 €, réduit 15 €'), publishedCents(null)]).toEqual([null, null, null, null]);
  });
});

describe('F12 — horaires publiés', () => {
  const tz = 'Europe/Paris';
  const o = (h: string, a: string, b: string, day?: string) => openingAt(h, at(a, day), at(b, day), tz).state;
  it('formes simples, nuit, jours fériés, texte non compris', () => {
    expect(o('Mo-Fr 09:00-18:00; Sa 10:00-12:00', '10:30', '11:30')).toBe('open');
    expect(o('Mo-Fr 09:00-18:00; Sa 10:00-12:00', '11:30', '13:00')).toBe('closes_during');
    expect(o('Mo-Fr 09:00-18:00; Sa 10:00-12:00', '12:00', '13:00')).toBe('closed');
    expect(o('Fr-Sa 18:00-02:00', '01:00', '01:30')).toBe('open');
    expect(o('Mo-Su 10:00-18:00; Sa off', '11:00', '12:00')).toBe('closed');
    expect(o('Mo-Fr 09:00-18:00', '11:00', '12:00')).toBe('unknown');
    expect(o('24/7', '03:00', '04:00')).toBe('open');
    expect(o('Apr-Oct: Mo-Su 10:00-18:00', '11:00', '12:00')).toBe('unknown');
    expect(o('10:00-18:00', '11:00', '12:00', '2027-01-01')).toBe('unknown');
    expect(parseHours('sur rendez-vous')).toBeNull();
    expect(isHoliday(new Date('2027-03-29T12:00:00+02:00'), tz)).toBe(true); // lundi de Pâques
    expect(isHoliday(new Date('2027-05-06T12:00:00+02:00'), tz)).toBe(true); // Ascension
    expect(isHoliday(new Date('2027-05-07T12:00:00+02:00'), tz)).toBe(false);
  });
});

describe('F12 — recette : « J’ai du temps maintenant »', () => {
  it('45 € : reste 3 € ; avec 6 € d’accompagnant, écartée pour 3 € et budget à relever proposé, jamais appliqué', async () => {
    await show('Concert A', await venue('Salle A'), at('14:00'), at('16:00'));
    const r = await search();
    expect(titles(r)).toEqual(['Concert A']);
    expect(r.ideas[0].budget).toMatchObject({ state: 'within', leftCents: 300 });
    expect(r.ideas[0].tripMinutes).toBeGreaterThan(14);
    expect(r.ideas[0].home).toBeNull(); // De l'arrêt à chez soi : inconnu, donc jamais inventé.

    const more = await search({ withCompanion: true, costs: { ...COSTS, companion: 600 } });
    expect(more.ideas).toEqual([]);
    expect(more.excluded[0].reasons[0].text).toContain('3 € de dépassement');
    expect(more.blockers).toEqual([expect.objectContaining({ filter: 'budget', count: 1, aloneCount: 1, relax: { label: 'Monter le budget à 48 €', change: { budgetCents: 4800 } } })]);
    expect(titles(await search({ withCompanion: true, costs: { ...COSTS, companion: 600 }, budgetCents: 4800 }))).toEqual(['Concert A']);
  });

  it('un tarif retour inconnu fait reculer l’idée et reste à vérifier', async () => {
    const a = await show('Concert A', await venue('Salle A'), at('14:00'), at('16:00'));
    await show('Concert B', await venue('Salle B'), at('14:30'), at('16:00'));
    expect(titles(await search())).toEqual(['Concert A', 'Concert B']);
    expect((await u.put('/api/v1/ideas/costs', { key: a, title: 'Concert A', costs: { inbound: null } })).status).toBe(204);
    const r = await search();
    expect(titles(r)).toEqual(['Concert B', 'Concert A']);
    expect(r.ideas[1]).toMatchObject({ verdict: 'to_confirm', budget: { state: 'incomplete', leftCents: null } });
    expect(r.ideas[1].toCheck.join(' ')).toContain('Total incomplet');
  });

  it('fermeture avant l’arrivée : écartée ; fermeture pendant : à vérifier, derrière un lieu ouvert', async () => {
    const m = { category: 'MUSEUM' as const };
    await venue('Musée ouvert', { ...m, hours: 'Mo-Su 10:00-20:00' });
    await venue('Musée court', { ...m, hours: 'Mo-Su 10:00-13:00' });
    await venue('Musée fermé', { ...m, hours: 'Mo-Su 08:00-10:30' });
    await venue('Musée sans horaires', m);
    const r = await search();
    expect(titles(r)).toEqual(['Musée ouvert', 'Musée sans horaires', 'Musée court']);
    expect(why(r, 'Musée fermé')).toEqual(['closed']);
    expect(r.ideas[2].opening).toMatchObject({ state: 'closes_during', text: 'Ferme à 13 h 00, avant la fin prévue.' });
    expect(r.blockers.find((b) => b.filter === 'closed')).toMatchObject({ relax: null });
  });

  it('une routine à heure fixe change le classement et n’est jamais déplacée', async () => {
    await show('Concert A', await venue('Salle A'), at('14:00'), at('16:00'));
    await show('Concert B', await venue('Salle B'), at('11:30'), at('12:30'));
    expect(titles(await search())).toHaveLength(2);
    const care = { label: 'Passage infirmier', days: [6], startTime: '14:30', endTime: '15:00', fixed: true };
    await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { routines: [care] } });
    const r = await search({}, who({ routines: [care] } as Partial<Sensitive>));
    expect(titles(r)).toEqual(['Concert B']);
    expect(why(r, 'Concert A')).toContain('engagement');
    expect(r.until?.title).toBe('Passage infirmier');
    const b = r.blockers.find((x) => x.filter === 'engagement')!;
    expect(b.relax).toBeNull();
    expect(b.fixedText).toContain('jamais déplacé');
    await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { routines: [] } });
  });

  it('retour manquant : écartée, puis heure limite à choisir quand un retour existe plus tard', async () => {
    await show('Concert tardif', await venue('Salle A'), at('14:00'), at('20:30'));
    expect((await search({}, who({ returnBy: null }))).ideas).toHaveLength(1);
    // Rentrer à 21 h n'est plus possible : 21 h 15 au mieux.
    const late = await search();
    expect(late.ideas).toEqual([]);
    const b = late.blockers.find((x) => x.filter === 'return')!;
    expect(b.relax?.change.returnBy).toMatch(/^21:/);
    expect((await search(b.relax!.change)).ideas).toHaveLength(1);
    // Plus aucun bus après 18 h.
    setTransitSnapshots([transitSnapshot('stan')!, network(18 * 60)]);
    const none = await search({}, who({ returnBy: null }));
    expect(none.ideas).toEqual([]);
    expect(why(none, 'Concert tardif')).toEqual(['return']);
  });

  it('trajet trop long, événement commencé et doublon de source', async () => {
    const a = await venue('Salle A');
    await show('Concert A', a, at('14:00'), at('16:00'));
    await show('Concert  à', a, at('14:00'), at('16:00'));
    await show('Déjà commencé', await venue('Salle C'), at('09:00'), at('11:00'));
    const r = await search();
    expect(r.ideas).toHaveLength(1);
    expect(why(r, 'Déjà commencé')).toEqual(['time']);
    const short = await search({ maxTripMinutes: 10 });
    expect(short.ideas).toEqual([]);
    const relax = short.blockers.find((b) => b.filter === 'trip')!.relax!;
    expect(relax.change.maxTripMinutes).toBeGreaterThanOrEqual(r.ideas[0].tripMinutes!);
    expect((await search(relax.change)).ideas).toHaveLength(1);
  });

  it('un besoin indispensable non satisfait écarte, sans jamais proposer de l’assouplir', async () => {
    await show('Concert marche', await venue('Salle avec marche', { step: 'no' }), at('14:00'), at('16:00'));
    await show('Concert inconnu', await venue('Salle sans info', { step: null }), at('14:00'), at('16:00'));
    const r = await search();
    expect(titles(r)).toEqual(['Concert inconnu']);
    expect(r.ideas[0].verdict).toBe('to_confirm');
    const b = r.blockers.find((x) => x.filter === 'access')!;
    expect(b).toMatchObject({ count: 1, relax: null });
    expect(b.fixedText).toContain('jamais assouplis');
  });

  it('aucune donnée fictive dans la liste réelle ; elle se demande à part', async () => {
    const demo = await venue('Musée fictif', { category: 'MUSEUM', isDemo: true });
    await show('Concert fictif', demo, at('14:00'), at('16:00'), '28 €', { isDemo: true });
    // Événement réel relié par erreur à un lieu fictif.
    await show('Concert mal relié', demo, at('14:00'), at('16:00'));
    const real = await search();
    expect(real.ideas).toEqual([]);
    const d = await search({ dataset: 'demo' });
    expect(d.ideas.length).toBeGreaterThan(0);
    expect(d.ideas.every((i) => i.isDemo)).toBe(true);
  });

  it('trois idées au plus ; départ à la main ; aide déclarée disponible ou non', async () => {
    for (const x of ['A', 'B', 'C', 'D']) await show(`Concert ${x}`, await venue(`Salle ${x}`), at('14:00'), at('16:00'));
    expect((await search()).ideas).toHaveLength(3);
    const late = await search({ departAt: '14:30' });
    expect(late.ideas).toEqual([]);
    expect(late.blockers.map((b) => b.filter)).toEqual(['time']);
    await expect(search({ departAt: '08:00' })).rejects.toMatchObject({ code: 'departure_passed' });
    const h = await prisma.helper.create({ data: { userId: u.userId, name: 'Samir', role: 'COMPANION', availabilities: { create: { weekday: 6, startTime: '09:00', endTime: '20:00' } } } });
    const helped = await search({ withCompanion: true, budgetCents: null });
    expect(helped.ideas[0].reasons.join(' ')).toContain('Samir est disponible');
    await prisma.helper.delete({ where: { id: h.id } });
  });
});

describe('F12 — « Ce week-end », idées écartées, réglages, confidentialité', () => {
  it('samedi et dimanche seulement, avec l’heure habituelle du lieu', async () => {
    await show('Concert dimanche', await venue('Salle A'), at('15:00', '2027-01-17'), at('17:00', '2027-01-17'));
    await show('Concert lundi', await venue('Salle B'), at('15:00', '2027-01-18'), at('17:00', '2027-01-18'));
    await venue('Musée', { category: 'MUSEUM', hours: 'Sa off; Su 10:00-19:00' });
    const r = await search({ window: 'weekend' });
    expect(titles(r).sort()).toEqual(['Concert dimanche', 'Musée']);
    expect(r.ideas.find((i) => i.title === 'Musée')).toMatchObject({ date: '2027-01-17', startTime: '14:30' });
  });

  it('écarter avec une raison modifiable, revoir, reprendre', async () => {
    const key = await show('Concert A', await venue('Salle A'), at('14:00'), at('16:00'));
    const put = (reason: string) => u.put('/api/v1/ideas/dismissed', { key, title: 'Concert A', reason });
    expect((await put('TOO_FAR')).status).toBe(204);
    const r = await search();
    expect(r.ideas).toEqual([]);
    expect(r.blockers[0]).toMatchObject({ filter: 'dismissed', relax: { change: { includeDismissed: true } } });
    expect((await search({ includeDismissed: true })).ideas[0].dismissed).toBe(true);
    await put('TOO_EXPENSIVE');
    expect((await u.get('/api/v1/ideas/dismissed')).body.items).toEqual([expect.objectContaining({ key, reason: 'TOO_EXPENSIVE', reasonLabel: 'Trop cher' })]);
    expect((await u.del(`/api/v1/ideas/dismissed/${key}`)).status).toBe(204);
    expect((await search()).ideas).toHaveLength(1);
  });

  it('réglages gardés, chiffrés, exportés ; idées effacées au retrait de l’accord ; rien pour un autre compte', async () => {
    const v = await newUser();
    const s = { budgetCents: 4500, reserveCents: 500, maxTripMinutes: 40, costs: { outbound: 400, inbound: null }, quickMinutes: 90 };
    expect((await v.put('/api/v1/ideas/settings', s)).body).toEqual(s);
    expect((await v.get('/api/v1/ideas/settings')).body).toEqual(s);
    expect((await u.get('/api/v1/ideas/settings')).body.budgetCents).toBeNull();
    const key = `place:${randomUUID()}`;
    // La raison « pas adapté » parle des besoins : l'accord est demandé.
    expect((await v.put('/api/v1/ideas/dismissed', { key, title: 'Lieu', reason: 'NOT_ADAPTED' })).status).toBe(403);
    await v.patch('/api/v1/me/profile', needsConsent);
    expect((await v.put('/api/v1/ideas/dismissed', { key, title: 'Lieu', reason: 'NOT_ADAPTED', note: 'Trop de bruit' })).status).toBe(204);
    const raw = await prisma.$queryRaw<{ content: unknown }[]>`SELECT "content" FROM "IdeaNote" WHERE "userId" = ${v.userId}`;
    expect(JSON.stringify(raw)).not.toContain('bruit');
    expect((await v.get('/api/v1/me/export')).body.ideaNotes).toHaveLength(2);
    expect((await v.del('/api/v1/me/consents/needs')).status).toBeLessThan(300);
    expect((await v.get('/api/v1/ideas/dismissed')).body.items).toEqual([]);
    expect((await v.get('/api/v1/ideas/settings')).body.budgetCents).toBe(4500);
    expect((await v.post('/api/v1/ideas/search', { window: 'now' })).body.error.code).toBe('city_needed');
    expect((await v.put('/api/v1/ideas/settings', { ...s, budgetCents: 45.5 })).status).toBe(400);
  });

  it.runIf(process.env.FIXTURES)('fixtures de l’app', async () => {
    await show('Concert fictif de l’après-midi', await venue('Salle Fictive'), at('14:00'), at('16:00'));
    await venue('Musée Fictif', { category: 'MUSEUM', hours: 'Mo-Su 10:00-20:00' });
    await venue('Café Fictif', { category: 'BAR' });
    const found = await search();
    const empty = await search({ budgetCents: 1000, maxTripMinutes: 10 });
    writeFileSync('../mobile/test/fixtures/ideas.json', JSON.stringify({ found, empty, settings: { budgetCents: 4500, reserveCents: null, maxTripMinutes: null, costs: COSTS }, dismissed: (await u.get('/api/v1/ideas/dismissed')).body }, null, 1).replaceAll(CITY, 'Ville Fictive') + '\n');
  });
});
