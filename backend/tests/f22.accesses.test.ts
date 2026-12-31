import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { route, type Content, type Door } from '../src/modules/accesses/calc';
import { between, feedFor, type Feed } from '../src/modules/accesses/feed';
import { newUser, needsConsent, type TestUser } from './helpers';

/** F22 « Relier l'arrêt à la bonne porte ». Salle, portes, arrêts et chemins ENTIÈREMENT FICTIFS. */
const day = (n: number) => new Date(Date.now() + n * 864e5).toISOString().slice(0, 10);
const D = day(10), ALL = [1, 2, 3, 4, 5, 6, 7];
let u: TestUser, other: TestUser, hall: string, demo: string;
beforeAll(async () => {
  [u, other] = [await newUser(), await newUser()];
  for (const x of [u, other]) await x.patch('/api/v1/me/profile', { ...needsConsent, mobilityModes: ['electric_wheelchair'], sensitive: { maxStepCm: 2 } });
  const base = { category: 'CONCERT_VENUE' as const, address: '1 rue Fictive', city: 'Lyonfictif', latitude: 45.7, longitude: 4.8, isDemo: true, origin: 'DEMO' as const };
  [hall, demo] = [(await prisma.place.create({ data: { ...base, name: 'Salle Fictive' } })).id, (await prisma.place.create({ data: { ...base, name: 'Le Transbordeur Imaginaire' } })).id];
});
afterAll(async () => { await prisma.place.deleteMany({ where: { id: { in: [hall, demo] } } }); });

const at = (q: string, id = hall) => `/api/v1/accesses/${id}${q}`;
const Q = `?date=${D}&out=20:00&back=23:00`;
const look = async (q = Q, who = u, id = hall) => (await who.get(at(q, id))).body;
const send = (v: any, change: object, who = u, id = hall) => who.post(`/api/v1/accesses/${id}/changes${Q}`, { version: v.version, change });
async function ok(v: any, change: object, who = u, id = hall) {
  const r = await send(v, change, who, id);
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return r.body;
}
const door = (label: string, o: object = {}) => ({ op: 'door', door: { label, use: 'both', hours: [], steps: 0, source: 'phone', ...o } });
const id = (v: any, label: string) => v.doors.find((d: any) => d.label === label).id;
const path = (v: any, label: string, end: string, o: object = {}) => ({ op: 'leg', doorId: id(v, label), end, way: 'both', source: 'seen', sections: [{ text: 'Suivre le trottoir de droite', minutes: 4, stepFree: 'yes', landmark: 'Kiosque fictif' }], ...o });
const opt = (r: any, label: string) => r.options.find((o: any) => o.door === label);
/** A avec marches, B sans marche fermée à 22 h, C sans information ; chemins connus. */
async function abc(who = u, place = hall) {
  let v = await look(Q, who, place);
  v = await ok(v, { op: 'addStop', label: 'Arrêt Fictif' }, who, place);
  v = await ok(v, door('Entrée A', { steps: 6 }), who, place);
  v = await ok(v, door('Entrée B', { hours: [{ days: ALL, from: '18:00', to: '22:00' }] }), who, place);
  v = await ok(v, door('Entrée C', { hours: null, steps: null, source: 'website' }), who, place);
  const stop = v.stops[0].id;
  for (const x of ['Entrée A', 'Entrée B']) for (const end of [stop, 'inside']) v = await ok(v, path(v, x, end), who, place);
  return v;
}

describe('F22 — recette', () => {
  it('à 23 h aucun retour confirmé ; une sortie D documentée le rend possible ; sa preuve expire', async () => {
    let v = await abc();
    expect(v.out).toMatchObject({ state: 'ok', title: 'Aller confirmé à 20 h', best: { door: 'Entrée B', minutes: 8 } });
    expect(v.back).toMatchObject({ state: 'unknown', title: 'Aucun retour confirmé à 23 h', best: null });
    expect([opt(v.back, 'Entrée A').state, opt(v.back, 'Entrée B').state, opt(v.back, 'Entrée C').state]).toEqual(['no', 'no', 'unknown']);
    expect(opt(v.back, 'Entrée A').reasons).toEqual(['6 marches']);
    expect(opt(v.back, 'Entrée B').reasons).toEqual(['Fermée depuis 22 h']);
    expect(opt(v.back, 'Entrée C').reasons).toEqual(expect.arrayContaining(['Horaires inconnus', 'Marches : inconnu', 'Chemin non renseigné entre « Entrée C » et la salle']));

    // La porte D seule ne suffit pas : il faut aussi le chemin jusqu'à l'arrêt.
    v = await ok(v, door('Sortie D', { use: 'out', validUntil: day(12) }));
    expect(v.back.state).toBe('unknown');
    v = await ok(v, path(v, 'Sortie D', 'inside'));
    expect(v.back.best).toBeNull();
    v = await ok(v, path(v, 'Sortie D', v.stops[0].id, { way: 'back', sections: [{ text: 'Longer le parc fictif', minutes: 3, stepFree: 'yes' }, { text: 'Traverser au feu', minutes: 2, stepFree: 'yes' }] }));
    expect(v.back).toMatchObject({ state: 'ok', title: 'Retour confirmé à 23 h', best: { door: 'Sortie D', minutes: 9 } });
    expect(v.back.best.lines.map((l: any) => l.text)).toEqual(['En sens inverse : Suivre le trottoir de droite', 'Sortie D : toujours ouverte, sans marche', 'Longer le parc fictif', 'Traverser au feu']);
    // L'aller, lui, n'a pas bougé et n'utilise pas une sortie.
    expect(v.out.best.door).toBe('Entrée B');
    expect(opt(v.out, 'Sortie D').reasons[0]).toBe('Sortie seulement');

    // Même sortie trois jours plus tard : la preuve de D a expiré.
    const later = await look(`?date=${day(13)}&out=20:00&back=23:00`);
    expect(later.back).toMatchObject({ state: 'unknown', best: null });
    expect(opt(later.back, 'Sortie D').reasons[0]).toContain('Information à redemander');
  });
  it('travaux, seuil, sens et chemin avec marches', async () => {
    let v = await abc(other);
    v = await ok(v, { op: 'door', door: { id: id(v, 'Entrée B'), label: 'Entrée B', use: 'both', hours: [], steps: 0, sillCm: 3, source: 'seen', worksUntil: null } }, other);
    expect(opt(v.out, 'Entrée B').reasons).toEqual(['Seuil de 3 cm']);
    v = await ok(v, { op: 'door', door: { id: id(v, 'Entrée B'), label: 'Entrée B', use: 'both', hours: [], steps: 1, sillCm: 2, source: 'seen', worksUntil: day(9) } }, other);
    // Une marche mesurée, dans la limite de la personne ; travaux finis la veille.
    expect(opt(v.out, 'Entrée B').state).toBe('ok');
    v = await ok(v, path(v, 'Entrée B', 'inside', { sections: [{ text: 'Couloir', minutes: 1, stepFree: 'yes' }, { text: 'Escalier', minutes: 1, stepFree: 'no' }] }), other);
    expect([v.out.state, opt(v.out, 'Entrée B').reasons]).toEqual(['unknown', ['Escalier (marches)']]);
    v = await ok(v, path(v, 'Entrée B', 'inside', { sections: [{ text: 'Couloir', minutes: null, stepFree: null }] }), other);
    expect(opt(v.out, 'Entrée B')).toMatchObject({ state: 'unknown', minutes: null, reasons: ['Couloir (marches : inconnu)'] });
    expect((await send(v, door('entrée b'), other)).body.error.code).toBe('door_exists');
    expect((await send(v, door('X', { on: day(2) }), other)).body.error.code).toBe('future_fact');
    expect((await send(v, door('X', { sillCm: 12 }), other)).body.error.code).toBe('bad_steps');
    v = await ok(v, { op: 'removeStop', stopId: v.stops[0].id }, other);
    expect(v.doors.flatMap((d: any) => d.legs).every((l: any) => l.end === 'inside')).toBe(true);
    expect(v.message).toContain('Entrée C : horaires');
    expect(v.message).not.toMatch(/fauteuil|handicap/i);
  });
});

describe('F22 — calcul et adaptateur', () => {
  const TZ = 'Europe/Paris';
  const d = (o: Partial<Door>): Door => ({ id: 'd', label: 'Porte', use: 'both', hours: [], steps: 0, sillCm: null, widthCm: null, slopePct: null, worksUntil: null, meeting: null, source: 'seen', on: '2027-03-01', validUntil: null, note: null, ...o });
  const c = (o: Partial<Door>): Content => ({ stops: [], doors: [d(o)], legs: [] });
  const need = { stepFree: true, maxStepCm: null, minDoorWidthCm: 80 };
  const reasons = (o: Partial<Door>, when: string) => route(c(o), 'back', new Date(when), TZ, need).options[0].reasons;
  it('horaires après minuit, jour fermé, information de plus de six mois', () => {
    // Vendredi 12 mars 2027, ouvert de 20 h à 2 h.
    const night = { widthCm: 90, hours: [{ days: [5], from: '20:00', to: '02:00' }] };
    expect(reasons(night, '2027-03-12T22:00:00Z')).not.toContain('Fermée ce jour-là');
    expect(reasons(night, '2027-03-13T00:30:00Z').some((r) => /ferm/i.test(r))).toBe(false);
    expect(reasons(night, '2027-03-13T01:00:00Z')).toContain('Fermée ce jour-là');
    // Dimanche : jour 7 dans une plage. Et la nuit du dimanche au lundi reste ouverte.
    const sunday = { widthCm: 90, hours: [{ days: [7], from: '18:00', to: '02:00' }] };
    expect(reasons(sunday, '2027-03-14T19:00:00Z').some((r) => /ferm/i.test(r))).toBe(false);
    expect(reasons(sunday, '2027-03-15T00:30:00Z').some((r) => /ferm/i.test(r))).toBe(false);
    expect(reasons(sunday, '2027-03-15T19:00:00Z')).toContain('Fermée ce jour-là');
    expect(reasons({ widthCm: 90 }, '2027-09-15T20:00:00Z')[0]).toContain('Information à redemander');
    expect(reasons({}, '2027-03-12T20:00:00Z')).toContain('Largeur inconnue');
    expect(reasons({ widthCm: 75 }, '2027-03-12T20:00:00Z')).toContain('Passage de 75 cm');
  });
  it('une personne sans besoin d’entrée sans marche : les marches sont dites, pas bloquantes', () => {
    const r = route(c({ steps: 6 }), 'back', new Date('2027-03-12T20:00:00Z'), TZ, { stepFree: false, maxStepCm: null, minDoorWidthCm: null });
    expect(r.options[0].lines.find((l) => l.kind === 'door')).toMatchObject({ state: 'ok', text: expect.stringContaining('6 marches') });
  });
  it('GTFS-Pathways : évite l’escalier, garde l’inconnu, respecte le sens unique', () => {
    const f = { names: { b: 'B', c: 'C' }, pathways: [
      { from_stop_id: 'a', to_stop_id: 'c', pathway_mode: 2, is_bidirectional: 1, traversal_time: 20 },
      { from_stop_id: 'a', to_stop_id: 'b', pathway_mode: 5, is_bidirectional: 1, traversal_time: 100 },
      { from_stop_id: 'b', to_stop_id: 'c', pathway_mode: 1, is_bidirectional: 0 },
    ] } as unknown as Feed;
    expect(between(f, 'a', 'c')!.map((s) => [s.text, s.stepFree, s.minutes])).toEqual([['Ascenseur jusqu’à B', 'yes', 2], ['Continuer jusqu’à C', null, null]]);
    expect(between(f, 'c', 'a')!.map((s) => s.stepFree)).toEqual(['no']);
    expect(between(f, 'a', 'z')).toBeNull();
  });
  it('données fictives : seulement pour le lieu de démonstration, jamais pour un lieu réel', async () => {
    expect(feedFor({ name: 'Le Transbordeur Imaginaire', isDemo: false }, D)).toBeNull();
    const v = await look(Q, u, demo);
    expect(v.version).toBe(0);
    expect(v.doors.every((x: any) => x.readOnly && x.note === 'Données fictives de démonstration')).toBe(true);
    expect(v.out).toMatchObject({ state: 'ok', best: { door: 'Entrée Sud' } });
    expect(v.back.state).toBe('no');
    expect((await send(v, { op: 'removeDoor', doorId: v.doors[0].id }, u, demo)).status).toBe(400);
    // La personne complète la source externe sans la modifier.
    const w = await ok(v, { op: 'leg', doorId: v.doors[1].id, end: 'inside', way: 'out', source: 'phone', sections: [{ text: 'Ascenseur en panne : escalier', minutes: 2, stepFree: 'no' }] }, u, demo);
    expect([w.out.state, opt(w.out, 'Entrée Sud').reasons]).toEqual(['no', ['Ascenseur en panne : escalier (marches)']]);
  });
});

describe('F22 — confidentialité', () => {
  it('heures reprises du plan, chiffré, isolé, exporté, effacé avec l’accord', async () => {
    const x = await newUser();
    await x.patch('/api/v1/me/profile', { ...needsConsent });
    let v = await look(Q, x);
    expect([v.version, v.doors, v.out.text]).toEqual([0, [], 'Ajoutez les portes que vous connaissez.']);
    v = await ok(v, door('Porte secrète fictive'), x);
    expect((await send({ version: 0 }, door('Autre'), x)).body.error.code).toBe('access_changed');
    const [raw] = await prisma.$queryRaw<{ content: object }[]>`SELECT content FROM "AccessMap" WHERE "placeId" = ${hall} ORDER BY "createdAt" DESC LIMIT 1`;
    expect(Object.keys(raw.content)).toEqual(['enc']);
    expect((await look()).doors.some((d: any) => d.label === 'Porte secrète fictive')).toBe(false);
    expect((await x.get('/api/v1/me/export')).body.accesses[0].content.doors[0].label).toBe('Porte secrète fictive');
    expect((await x.get(at(`?planId=${hall}`))).status).toBe(404);
    // Heures du plan : début et fin de la sortie, retour le lendemain compris.
    const userId = (await prisma.accessMap.findFirstOrThrow({ where: { placeId: hall }, orderBy: { createdAt: 'desc' } })).userId;
    const plan = await prisma.plan.create({ data: { userId, intent: 'x', title: 'Soirée fictive', date: new Date(`${D}T20:30:00Z`), content: { window: { start: `${D}T20:30:00Z`, end: `${day(11)}T00:30:00Z` } } } });
    expect(await look(`?planId=${plan.id}`, x)).toMatchObject({ date: D, out: { at: `${D}T20:30:00.000Z` }, back: { at: `${day(11)}T00:30:00.000Z` } });
    await prisma.plan.delete({ where: { id: plan.id } });
    expect((await x.del('/api/v1/me/consents/needs')).status).toBeLessThan(300);
    expect((await look(Q, x)).doors).toEqual([]);
    expect((await send({ version: 0 }, door('Autre'), x)).body.error.code).toBe('needs_consent_required');
  });
  it.runIf(process.env.FIXTURES === '1')('écrit la fixture de l’application', async () => {
    const w = await newUser();
    await w.patch('/api/v1/me/profile', { ...needsConsent, mobilityModes: ['electric_wheelchair'], sensitive: { maxStepCm: 2 } });
    const empty = await look(Q, w);
    const blocked = await abc(w);
    let v = await ok(blocked, door('Sortie D', { use: 'out', meeting: 'Devant la borne fictive', validUntil: day(12) }), w);
    v = await ok(v, path(v, 'Sortie D', 'inside'), w);
    const found = await ok(v, path(v, 'Sortie D', v.stops[0].id, { way: 'back' }), w);
    const ids: [string, string][] = [[hall, 'x'], [found.stops[0].id, 's'], ...found.doors.map((d: any) => [d.id, d.label.slice(-1)] as [string, string])];
    writeFileSync('../mobile/test/fixtures/accesses.json', ids.reduce((s, [a, b]) => s.replaceAll(a, b), JSON.stringify({ empty, blocked, found, demo: await look(Q, w, demo) }, null, 1)));
  });
});
