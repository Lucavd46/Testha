import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { remindersFor } from '../src/modules/life/summary';
import type { NeedCheck } from '../src/modules/places/accessibility';
import { withAnswers, type Answer, type Topic } from '../src/modules/planner/answers';
import { newUser, needsConsent, type TestUser } from './helpers';

/** F9 « Lever les incertitudes avant de partir » : recette. Lieux ENTIÈREMENT FICTIFS. */
const TAG = `f9-${Date.now()}`;
const CITY = `Doutville ${TAG}`;
const dayOf = (n: number) => new Date(Date.now() + n * 86400_000).toLocaleDateString('en-CA', { timeZone: 'Europe/Paris' });
const D1 = dayOf(20);
const D2 = dayOf(27);
let u: TestUser;
let other: TestUser;
let hall = '';
let bare = '';

const attr = (key: 'ENTRANCE_STEP_FREE' | 'DOOR_WIDTH_CM' | 'ACCESSIBLE_TOILET', value: string, status: 'DECLARED' | 'VERIFIED' = 'DECLARED') => ({ key, value, status, collectedAt: new Date(), verifiedAt: status === 'VERIFIED' ? new Date() : null });
const plan = async (who: TestUser, placeId: string, date = D1, startTime = '20:00') => {
  const input = { placeId, date, startTime, door: { leaveAt: '22:00', tripMinutes: 20 } };
  const proposal = (await who.post('/api/v1/planner/outing-checks', input)).body.proposals[0];
  const r = await who.post('/api/v1/planner/outing-checks/save', { ...input, proposalId: proposal.id });
  expect([r.status, r.body.error]).toEqual([201, undefined]);
  return (r.body.plan ?? r.body).id as string;
};
const ask = async (id: string, who = u) => (await who.get(`/api/v1/planner/plans/${id}/questions`)).body;
const note = (id: string, body: object, who = u) => who.post(`/api/v1/planner/plans/${id}/answers`, body);
const findings = async (id: string) => (await u.get(`/api/v1/planner/plans/${id}`)).body.content.findings as { topic: string; state: string; text: string; essential: boolean; source: string | null }[];

beforeAll(async () => {
  u = await newUser();
  other = await newUser();
  for (const who of [u, other]) {
    const r = await who.patch('/api/v1/me/profile', { ...needsConsent, city: CITY, mobilityModes: ['manual_wheelchair'], transportPrefs: ['adapted_transport'], sensitive: { accessNeeds: ['step_free_entrance', 'wide_door', 'accessible_toilet'], minDoorWidthCm: 75 } });
    expect(r.status).toBe(200);
  }
  const mk = (name: string, phone: string | null, attributes: ReturnType<typeof attr>[]) =>
    prisma.place.create({ data: { name, category: 'CONCERT_VENUE', address: '1 rue Fictive', city: CITY, latitude: 45.7, longitude: 4.8, origin: 'COMMUNITY', phone, attributes: { create: attributes } } });
  hall = (await mk('Salle du Doute', '+33 1 99 00 00 00', [attr('ENTRANCE_STEP_FREE', 'yes')])).id;
  bare = (await mk('Salle Sans Contact', null, [])).id;
});
afterAll(async () => { await prisma.place.deleteMany({ where: { city: CITY } }); });

describe('Que demander au lieu ?', () => {
  it.runIf(process.env.FIXTURES)('fixture de l’application', async () => {
    const id = await plan(u, hall);
    const a = (await note(id, { topic: 'door_width', value: '72' })).body.answers[0];
    writeFileSync('../mobile/test/fixtures/plan_questions.json', `${JSON.stringify(await ask(id), null, 1).replaceAll(TAG, '')}\n`);
    await u.del(`/api/v1/planner/plans/${id}/answers/${a.id}`);
  });

  it('trois questions prioritaires, un texte neutre, le contact connu', async () => {
    const id = await plan(u, hall);
    const q = await ask(id);
    expect(q.questions).toHaveLength(3);
    expect(q.questions.map((x: { topic: string }) => x.topic)).toEqual(expect.arrayContaining(['door_width', 'toilet', 'entrance']));
    expect(q.contact).toMatchObject({ phone: '+33 1 99 00 00 00' });
    expect(q.message).toContain('Salle du Doute');
    // Ni seuil personnel, ni handicap dans le texte.
    expect(q.message).not.toMatch(/75|fauteuil|handicap/i);
    expect(q.bookings.map((b: { state: string }) => b.state)).toEqual(['todo', 'todo', 'todo']);
    expect(q.topics.length).toBeGreaterThan(10);
  });

  it('salle sans contact : le dit au lieu d’inventer', async () => {
    const q = await ask(await plan(u, bare));
    expect(q.contact).toBeNull();
    expect(q.questions[0].essential).toBe(true);
  });

  it('porte de 72 cm pour 75 demandés : blocage ; le retirer rend le point à confirmer', async () => {
    const id = await plan(u, hall);
    const r = await note(id, { topic: 'door_width', value: '72' });
    expect(r.status).toBe(201);
    let door = (await findings(id)).find((f) => f.source?.includes('72 cm'))!;
    expect(door).toMatchObject({ state: 'obstacle', essential: true });
    const seen = (await u.get(`/api/v1/planner/plans/${id}`)).body.content;
    expect(seen.feasibility).toBe('blocked');
    // L'obstacle connu passe avant ce qui manque.
    expect(seen.headline).toMatch(/^Obstacle connu : porte assez large/);
    const del = await u.del(`/api/v1/planner/plans/${id}/answers/${r.body.answers[0].id}`);
    expect(del.body.answers).toEqual([]);
    door = (await findings(id)).find((f) => /porte/i.test(f.topic))!;
    expect(door.state).toBe('missing');
    expect(await prisma.venueAnswer.count({ where: { userId: u.userId } })).toBe(0);
  });

  it('entrée secondaire confirmée : passe, avec ses propres conditions', async () => {
    const id = await plan(u, hall);
    await note(id, { topic: 'door_width', value: '72' });
    const access = 'Entrée des artistes';
    await note(id, { topic: 'entrance', access, value: 'yes', conditions: 'Sonner et demander l’accueil.' });
    // La seconde porte n'est pas encore mesurée : toujours bloqué.
    expect((await findings(id)).some((f) => f.state === 'obstacle' && f.essential)).toBe(true);
    const r = await note(id, { topic: 'door_width', access, value: '95' });
    const f = await findings(id);
    expect(f.some((x) => x.state === 'obstacle' && x.essential)).toBe(false);
    expect(f.filter((x) => x.text.includes(access) && x.text.includes('Sonner et demander'))).not.toHaveLength(0);
    // Une note n'est jamais « vérifiée ».
    expect(f.filter((x) => x.source?.startsWith('Votre note')).every((x) => x.state === 'uncertain')).toBe(true);
    for (const a of r.body.answers) await u.del(`/api/v1/planner/plans/${id}/answers/${a.id}`);
  });

  it('réponse pour samedi : ne vaut pas la semaine suivante ; réponse pour le lieu : expire', async () => {
    const id = await plan(u, hall);
    await note(id, { topic: 'door_width', value: '90' });
    const next = await plan(u, hall, D2);
    let q = await ask(next);
    expect(q.answers[0].status).toBe('other_day');
    expect(q.questions.map((x: { topic: string }) => x.topic)).toContain('door_width');
    await u.del(`/api/v1/planner/plans/${next}/answers/${q.answers[0].id}`);
    await note(id, { topic: 'door_width', value: '90', scope: 'PLACE', validUntil: dayOf(22) });
    q = await ask(id);
    expect(q.answers[0].status).toBe('valid');
    q = await ask(next);
    expect(q.answers[0].status).toBe('expired');
    expect((await findings(next)).find((f) => /porte/i.test(f.topic))!.state).toBe('missing');
    await u.del(`/api/v1/planner/plans/${id}/answers/${q.answers[0].id}`);
  });

  it('deux sources opposées : rien n’est tranché à la place de la personne', async () => {
    const id = await plan(u, hall);
    await note(id, { topic: 'toilet', value: 'yes', source: 'phone' });
    const r = await note(id, { topic: 'toilet', value: 'no', source: 'website' });
    expect(r.body.answers.every((a: { opposed: boolean }) => a.opposed)).toBe(true);
    const f = (await findings(id)).find((x) => /toilet/i.test(x.topic))!;
    expect(['uncertain', 'missing']).toContain(f.state);
    expect(f.text).toMatch(/contred|oppos/i);
    for (const a of r.body.answers) await u.del(`/api/v1/planner/plans/${id}/answers/${a.id}`);
  });

  it('réponse « en partie » : un « oui » déclaré ou noté redevient à confirmer, jamais satisfait', async () => {
    const id = await plan(u, hall);
    const ids: string[] = [];
    const add = async (body: object) => { const r = await note(id, body); expect(r.status).toBe(201); ids.splice(0, ids.length, ...r.body.answers.map((a: { id: string }) => a.id)); };
    const need = async (key: string) => (await u.get(`/api/v1/planner/plans/${id}`)).body.content.place.needs.find((n: { need: string }) => n.need === key);
    await add({ topic: 'door_width', value: '90' });
    await add({ topic: 'toilet', value: 'yes' });
    expect((await u.get(`/api/v1/planner/plans/${id}`)).body.content.place.needs.every((n: { result: string }) => n.result === 'met')).toBe(true);
    await add({ topic: 'entrance', value: 'partial', conditions: 'Rampe à demander' });
    expect(await need('step_free_entrance')).toMatchObject({ result: 'unknown', reason: 'partial' });
    const f = (await findings(id)).find((x) => /entrée/i.test(x.topic))!;
    expect(f).toMatchObject({ state: 'uncertain', essential: true });
    expect(f.text).toMatch(/En partie seulement.*Rampe à demander/);
    expect((await u.get(`/api/v1/planner/plans/${id}`)).body.content.feasibility).not.toBe('ready');
    await add({ topic: 'toilet', value: 'partial' });
    expect(await need('accessible_toilet')).toMatchObject({ result: 'unknown', reason: 'partial' });
    const q = (await ask(id)).questions.find((x: { topic: string }) => x.topic === 'toilet');
    expect(q.why).toMatch(/partielle/);
    for (const a of ids) await u.del(`/api/v1/planner/plans/${id}/answers/${a}`);
  });

  it('réponse « en partie » : n’efface pas un « non » connu ; une place confirmée à son nom la dépasse', () => {
    const say = (topic: Topic, value: string) => ({ content: { topic, value, access: null, conditions: null, source: 'phone' }, scope: 'PLACE', answeredOn: null }) as unknown as Answer;
    const need = (key: string, result: NeedCheck['result']): NeedCheck => ({ need: key, label: key, essential: true, result, status: 'DECLARED', reason: null });
    const judge = (n: NeedCheck, ...a: Answer[]) => withAnswers([n], a, { minDoorWidthCm: null })[0].result;
    expect(judge(need('elevator', 'unmet'), say('elevator', 'partial'))).toBe('unmet');
    expect(judge(need('elevator', 'met'), say('elevator', 'partial'), say('elevator', 'no'))).toBe('unknown');
    expect(judge(need('pmr_seating', 'unknown'), say('wheelchair_spot', 'partial'))).toBe('unknown');
    expect(judge(need('pmr_seating', 'unknown'), say('wheelchair_spot', 'partial'), say('pmr_confirmed', 'yes'))).toBe('met');
  });

  it('demande de place PMR envoyée : jamais une confirmation ; rappel sans nom de lieu', async () => {
    const id = await plan(u, hall);
    await note(id, { topic: 'ticket', value: 'yes' });
    await note(id, { topic: 'pmr_request', value: 'yes' });
    const remindAt = new Date(Date.now() + 2 * 86400_000);
    await note(id, { topic: 'pmr_confirmed', state: 'ASKED', remindAt: remindAt.toISOString() });
    const f = await findings(id);
    expect(f.find((x) => x.topic === 'Billet')!.state).toBe('uncertain');
    expect(f.find((x) => x.topic === 'Demande de place PMR')!.text).toContain('pas une confirmation');
    expect(f.find((x) => x.topic === 'Place PMR')!.state).toBe('missing');
    const q = await ask(id);
    expect(q.bookings.map((b: { state: string }) => b.state)).toEqual(['yes', 'yes', 'asked']);
    const rem = (await remindersFor(u.userId, new Date(), new Date(Date.now() + 3 * 86400_000))).reminders.filter((x) => x.kind === 'question');
    expect(rem).toHaveLength(1);
    expect(rem[0].publicText).not.toContain('Doute');
    for (const a of q.answers) await u.del(`/api/v1/planner/plans/${id}/answers/${a.id}`);
  });

  it('un second compte ne voit ni la note ni son effet, et ne peut pas l’effacer', async () => {
    const id = await plan(u, hall);
    const a = (await note(id, { topic: 'door_width', value: '72', note: 'Vu avec Camille' })).body.answers[0];
    const theirs = await plan(other, hall);
    const q = await ask(theirs, other);
    expect(q.answers).toEqual([]);
    expect(JSON.stringify(q)).not.toContain('72 cm'); // « 72 » seul se trouve parfois dans un identifiant.
    expect((await other.get(`/api/v1/planner/plans/${id}/questions`)).status).toBe(404);
    expect((await other.del(`/api/v1/planner/plans/${theirs}/answers/${a.id}`)).status).toBe(404);
    expect((await other.get(`/api/v1/places/${hall}`)).text).not.toContain('Camille');
    // Chiffrée au repos.
    const raw = await prisma.$queryRaw<{ t: string }[]>`SELECT content::text AS t FROM "VenueAnswer" WHERE id::text = ${a.id}`;
    expect(raw[0].t).not.toContain('Camille');
    expect((await u.get('/api/v1/me/export')).text).toContain('Vu avec Camille');
    await u.del(`/api/v1/planner/plans/${id}/answers/${a.id}`);
  });

  it('marche maximale : demandée si elle est inconnue, bloquante si elle est trop haute', async () => {
    await u.patch('/api/v1/me/profile', { sensitive: { maxStepCm: 3 } });
    const id = await plan(u, bare);
    expect([...(await ask(id)).questions, ...(await ask(id)).more].map((x: { topic: string }) => x.topic)).toContain('step_height');
    await note(id, { topic: 'step_height', value: '7' });
    expect((await findings(id)).some((f) => f.state === 'obstacle' && f.source?.includes('7 cm'))).toBe(true);
  });

  it('saisies refusées : mesure absente, date future, rappel passé', async () => {
    const id = await plan(u, hall);
    for (const b of [{ topic: 'door_width', value: 'large' }, { topic: 'toilet' }, { topic: 'toilet', value: 'yes', answeredOn: dayOf(2) }, { topic: 'toilet', state: 'ASKED', remindAt: '2020-01-01T10:00:00Z' }]) {
      const r = await note(id, b);
      expect([r.status, b, r.body]).toEqual([422, b, expect.anything()]);
    }
    expect((await note(id, { topic: 'autre', value: 'yes' })).status).toBe(400);
  });

  it('retrait de l’accord : toutes les notes sont effacées', async () => {
    const id = await plan(u, hall);
    await note(id, { topic: 'toilet', value: 'yes' });
    expect(await prisma.venueAnswer.count({ where: { userId: u.userId } })).toBeGreaterThan(0);
    expect((await u.del('/api/v1/me/consents/needs')).status).toBeLessThan(300);
    expect(await prisma.venueAnswer.count({ where: { userId: u.userId } })).toBe(0);
    expect((await note(id, { topic: 'toilet', value: 'yes' })).status).toBeGreaterThanOrEqual(400);
  });
});
