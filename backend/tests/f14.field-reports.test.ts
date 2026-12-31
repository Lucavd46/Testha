import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { redact } from '../src/lib/redact';
import { localDateStr } from '../src/lib/tz';
import { marginFrom } from '../src/modules/outing/reviews';
import { fromPlan } from '../src/modules/outing/templates';
import { observedDay } from '../src/modules/places/reports';
import type { PlanContent } from '../src/modules/planner/engine';
import { newUser, needsConsent, type TestUser } from './helpers';

/** F14 « Retours de terrain et sorties réutilisables ». Lieux et personnes ENTIÈREMENT FICTIFS. */
const CITY = `Retourville ${Date.now()}`;
const DAY = 86_400_000;
const api = '/api/v1';
const day = (offset = 0) => localDateStr(new Date(Date.now() + offset * DAY));
let a: TestUser, b: TestUser, m1: TestUser, m2: TestUser;
let placeId = '';
const ok = async (r: PromiseLike<{ status: number; body: any }>) => {
  const x = await r;
  if (x.status >= 300) throw new Error(`${x.status} ${JSON.stringify(x.body)}`);
  return x.body;
};
const profile = (u: TestUser) => ok(u.patch(`${api}/me/profile`, { ...needsConsent, city: CITY, mobilityModes: ['electric_wheelchair'], transportPrefs: ['taxi'], sensitive: { accessNeeds: ['step_free_entrance', 'elevator'] } }));
const place = async (name: string, category: 'MUSEUM' | 'CINEMA' = 'MUSEUM') =>
  (await prisma.place.create({ data: { name, category, address: '1 place Fictive', city: CITY, latitude: 48.7, longitude: 2.3, origin: 'COMMUNITY', attributes: { create: (['ENTRANCE_STEP_FREE', 'ELEVATOR', 'ACCESSIBLE_TOILET'] as const).map((key) => ({ key, value: 'yes', status: 'VERIFIED' as const, verifiedAt: new Date(), collectedAt: new Date() })) } } })).id;
const report = (u: TestUser, id: string, body: object) => u.post(`${api}/places/${id}/reports`, body);
const detail = (u: TestUser, id: string) => ok(u.get(`${api}/places/${id}`));
const clear = () => prisma.report.deleteMany({ where: { placeId } });

/** Plan réel, calculé par le Planner, puis daté dans le passé pour simuler une sortie terminée. */
async function plan(u: TestUser, o: { place?: string; ago?: number; door?: object } = {}) {
  const input = { placeId: o.place ?? placeId, date: day(10), startTime: '14:30', transport: 'taxi', door: { tripMinutes: 20, settleMinutes: 10, comfortMinutes: 15, leaveAt: '16:30', ...o.door } };
  const check = await ok(u.post(`${api}/planner/outing-checks`, input));
  const { id } = await ok(u.post(`${api}/planner/outing-checks/save`, { ...input, proposalId: check.proposals[0].id }));
  await ok(u.post(`${api}/planner/plans/${id}/confirm`, { acknowledgeWarnings: true }));
  if (o.ago != null) {
    const row = await prisma.plan.findUniqueOrThrow({ where: { id } });
    const shift = -(10 + o.ago) * DAY;
    const back = (iso: string) => new Date(new Date(iso).getTime() + shift).toISOString();
    const c = row.content as unknown as PlanContent;
    const w = c.window!;
    const window = Object.fromEntries(Object.entries(w).map(([k, v]) => [k, typeof v === 'string' && /T/.test(v) ? back(v) : v]));
    await prisma.plan.update({ where: { id }, data: { date: new Date(row.date.getTime() + shift), content: { ...c, window } as never } });
  }
  return id as string;
}

beforeAll(async () => {
  [a, b, m1, m2] = [await newUser(), await newUser({ displayName: 'Bruno Testeur' }), await newUser(), await newUser()];
  await Promise.all([profile(a), profile(b)]);
  await prisma.user.updateMany({ where: { id: { in: [m1.userId, m2.userId] } }, data: { role: 'MODERATOR' } });
  placeId = await place('Musée Fictif des Retours');
});
afterAll(async () => { await prisma.place.deleteMany({ where: { city: CITY } }); });

describe('Texte expurgé avant publication', () => {
  it.each([
    ['Ascenseur en panne, écrivez-moi à moi@exemple.invalid', 'email', 'exemple.invalid'],
    ['Porte bloquée. Appelez le 06 12 34 56 78.', 'phone', '06 12'],
    ['Travaux devant le 12 bis rue des Lilas', 'address', 'Lilas'],
    ['Rampe absente à 14h30', 'time', '14h30'],
    ['Voir www.exemple.invalid/page', 'link', 'www'],
    ['Porte lourde. J’habite juste à côté.', 'private', 'habite'],
    ['Ascenseur en panne. Je viens tous les mardis.', 'private', 'mardis'],
    ['Accès fermé, signé Bruno Testeur', 'name', 'Bruno'],
  ])('%s', (text, kind, gone) => {
    const r = redact(text, ['Bruno Testeur']);
    expect(r.removed).toContain(kind);
    expect(r.text ?? '').not.toContain(gone);
  });
  it('garde ce qui est utile : dimensions, étages, ouverture', () => {
    const text = 'Porte de 80 cm, ascenseur bloqué au 2e étage, 3 marches. Ouvert 24h/24.';
    expect(redact(text)).toEqual({ text, removed: [] });
  });
  it('un texte entièrement privé ne laisse rien à publier', () => expect(redact('J’habite au 3 rue Haute.').text).toBeNull());
  it('date d’observation : ni future, ni trop ancienne', () => {
    const now = new Date('2027-01-18T10:00:00+01:00');
    expect(observedDay('2027-01-16', now).toISOString()).toBe('2027-01-16T00:00:00.000Z');
    expect(() => observedDay('2027-01-19', now)).toThrow('futur');
    // Téléphone en voyage, déjà au lendemain : ramené au jour du profil, pas refusé.
    const late = new Date('2027-01-18T22:00:00+01:00');
    expect(observedDay('2027-01-19', late).toISOString()).toBe('2027-01-18T00:00:00.000Z');
    expect(() => observedDay('2027-01-20', late)).toThrow('futur');
    expect(() => observedDay('2026-11-01', now)).toThrow('30 jours');
  });
});

describe('Recette : signaler une information', () => {
  it('aperçu : montre ce qui sera publié et ne garde rien ; refuser de publier ne laisse aucune trace', async () => {
    await clear();
    const p = await ok(a.post(`${api}/places/${placeId}/reports/preview`, { type: 'ELEVATOR_OUT_OF_ORDER', zone: 'INSIDE', observedOn: day(-1), description: 'En panne. Je viens tous les mardis avec mon kiné.' }));
    expect(p).toMatchObject({ type: 'ELEVATOR_OUT_OF_ORDER', zone: 'INSIDE', description: 'En panne.', observedOn: day(-1), temporary: true });
    expect(p.removed).toEqual(['une phrase sur votre domicile, vos soins ou vos habitudes']);
    expect(await prisma.report.count({ where: { placeId } })).toBe(0);
    expect((await detail(b, placeId)).openReports).toEqual([]);
  });

  it('une panne signalée puis résolue ne bloque pas éternellement le lieu', async () => {
    await clear();
    const r = await ok(report(a, placeId, { type: 'ELEVATOR_OUT_OF_ORDER' }));
    const need = async () => (await detail(b, placeId)).needs.find((n: { need: string }) => n.need === 'elevator').result;
    expect(await need()).toBe('unknown');
    // Réglée par la personne qui l'avait vue : effet immédiat.
    await ok(a.post(`${api}/places/reports/${r.id}/resolve`));
    await ok(a.post(`${api}/places/reports/${r.id}/resolve`));
    expect(await need()).toBe('met');
    // Oubliée : elle expire seule, dans la fiche comme dans la recherche.
    const again = await ok(report(a, placeId, { type: 'ELEVATOR_OUT_OF_ORDER' }));
    expect((new Date(again.expiresAt).getTime() - Date.now()) / DAY).toBeCloseTo(14, 1);
    const search = async () => (await ok(b.get(`${api}/places?q=${encodeURIComponent('Musée Fictif des Retours')}`))).items[0].needs.find((n: { need: string }) => n.need === 'elevator').result;
    expect(await search()).toBe('unknown');
    await prisma.report.update({ where: { id: again.id }, data: { expiresAt: new Date(Date.now() - 1000) } });
    expect([await need(), await search()]).toEqual(['met', 'met']);
    expect((await ok(a.get(`${api}/places/reports/mine`))).items[0]).toMatchObject({ outcome: 'EXPIRED', canResolve: false, canAppeal: false });
  });

  it('deux témoignages contraires : un doute, ni obstacle ni garantie ; un nouveau constat reprend le dessus', async () => {
    await clear();
    const r = await ok(report(a, placeId, { type: 'ELEVATOR_OUT_OF_ORDER', observedOn: day(-2) }));
    const input = { placeId, date: day(12), startTime: '14:30', door: { tripMinutes: 20, leaveAt: '16:30' } };
    const finding = async () => {
      const c = await ok(b.post(`${api}/planner/outing-checks`, input));
      const { id } = await ok(b.post(`${api}/planner/outing-checks/save`, { ...input, proposalId: c.proposals[0].id }));
      const p = await ok(b.get(`${api}/planner/plans/${id}`));
      await prisma.plan.deleteMany({ where: { id } });
      return p.content.findings.find((f: { topic: string }) => f.topic === 'Signalement');
    };
    expect((await finding()).state).toBe('obstacle');
    expect((await a.put(`${api}/places/reports/${r.id}/denial`)).status).toBe(409);
    await ok(b.put(`${api}/places/reports/${r.id}/denial`, { observedOn: day(-1) }));
    await ok(b.put(`${api}/places/reports/${r.id}/denial`, { observedOn: day(-1) }));
    const f = await finding();
    expect(f.state).toBe('uncertain');
    expect(f.text).toContain('contredit');
    const d = await detail(b, placeId);
    expect(d.openReports[0]).toMatchObject({ contested: true, deniedByMe: true, people: 1 });
    // L'avis contraire n'est pas une garantie : l'ascenseur reste à vérifier.
    expect(d.needs.find((n: { need: string }) => n.need === 'elevator').result).toBe('unknown');
    await ok(report(a, placeId, { type: 'ELEVATOR_OUT_OF_ORDER', observedOn: day(0) }));
    expect((await finding()).state).toBe('obstacle');
    await ok(b.del(`${api}/places/reports/${r.id}/denial`));
    expect(await prisma.reportDenial.count({ where: { reportId: r.id } })).toBe(0);
  });

  it('doublons : une seule fiche par personne, et le nombre de personnes est exact', async () => {
    await clear();
    const first = await ok(report(a, placeId, { type: 'WORKS', description: 'Travaux devant la rampe' }));
    const second = await ok(report(a, placeId, { type: 'WORKS', description: 'Travaux devant la rampe' }));
    expect(second).toMatchObject({ id: first.id, updated: true });
    await Promise.all([report(b, placeId, { type: 'WORKS' }), report(b, placeId, { type: 'WORKS' })]);
    expect(await prisma.report.count({ where: { placeId } })).toBe(2);
    expect((await detail(m1, placeId)).openReports.map((r: { people: number }) => r.people)).toEqual([2, 2]);
  });

  it('publication : jamais l’auteur, l’heure, ni le texte avant relecture', async () => {
    await clear();
    await ok(report(b, placeId, { type: 'OBSTACLE', zone: 'ENTRANCE', description: 'Poubelles devant la porte à 9h15' }));
    const d = await detail(a, placeId);
    expect(d.openReports[0]).toMatchObject({ zone: 'ENTRANCE', description: null, observedOn: day(0), mine: false });
    const text = JSON.stringify(d.openReports);
    for (const secret of [b.userId, 'Bruno', '9h15', 'Poubelles']) expect(text).not.toContain(secret);
    expect((await detail(b, placeId)).openReports[0].description).toBe('Poubelles devant la porte');
  });

  it('refus, contestation relue par une autre personne, une seule fois', async () => {
    await clear();
    const r = await ok(report(a, placeId, { type: 'CLOSED' }));
    expect((await a.post(`${api}/places/reports/${r.id}/appeal`)).status).toBe(409);
    await ok(m1.post(`${api}/moderation/reports/${r.id}/decision`, { decision: 'reject' }));
    const mine = async () => (await ok(a.get(`${api}/places/reports/mine`))).items.find((x: { id: string }) => x.id === r.id);
    expect(await mine()).toMatchObject({ outcome: 'NOT_KEPT', canAppeal: true });
    expect((await b.post(`${api}/places/reports/${r.id}/appeal`)).status).toBe(404);
    await ok(a.post(`${api}/places/reports/${r.id}/appeal`));
    expect(await mine()).toMatchObject({ outcome: 'IN_REVIEW', state: 'IN_PROGRESS' });
    // Contesté : toujours sans effet sur le lieu.
    expect((await detail(b, placeId)).openReports).toEqual([]);
    const queue = async (u: TestUser) => (await ok(u.get(`${api}/moderation/reports`))).items.find((x: { id: string }) => x.id === r.id);
    expect((await queue(m1)).sameModerator).toBe(true);
    expect((await queue(m2)).sameModerator).toBe(false);
    expect((await m1.post(`${api}/moderation/reports/${r.id}/decision`, { decision: 'restore' })).body.error.code).toBe('same_moderator');
    expect((await m2.post(`${api}/moderation/reports/${r.id}/decision`, { decision: 'resolve' })).body.error.code).toBe('wrong_decision');
    await ok(m2.post(`${api}/moderation/reports/${r.id}/decision`, { decision: 'restore' }));
    expect((await detail(b, placeId)).openReports).toHaveLength(1);
    await ok(m1.post(`${api}/moderation/reports/${r.id}/decision`, { decision: 'reject' }));
    expect((await a.post(`${api}/places/reports/${r.id}/appeal`)).body.error.code).toBe('already_appealed');
  });

  it('retrait, puis suppression du compte : plus aucune trace, avis contraires compris', async () => {
    await clear();
    const c = await newUser();
    const r = await ok(report(c, placeId, { type: 'WORKS', description: 'Texte à retirer' }));
    expect((await b.del(`${api}/places/reports/${r.id}`)).status).toBe(404);
    await ok(c.del(`${api}/places/reports/${r.id}`));
    expect(await prisma.report.count({ where: { id: r.id } })).toBe(0);
    await ok(report(c, placeId, { type: 'CLOSED' }));
    const other = await ok(report(a, placeId, { type: 'WORKS' }));
    await ok(c.put(`${api}/places/reports/${other.id}/denial`));
    expect((await detail(b, placeId)).openReports).toHaveLength(2);
    await prisma.user.delete({ where: { id: c.userId } });
    const left = (await detail(b, placeId)).openReports;
    expect(left).toHaveLength(1);
    expect(left[0]).toMatchObject({ type: 'WORKS', contested: false });
  });

  it('obstacle sur le trajet : expurgé, sans doublon, contestable après publication', async () => {
    const spot = { kind: 'WORKS', lat: 48.7001, lon: 2.3001 };
    const o = await ok(a.post(`${api}/move/obstacles`, { ...spot, description: 'Trottoir fermé près du 4 rue Haute' }));
    expect((await ok(a.post(`${api}/move/obstacles`, spot))).id).toBe(o.id);
    expect((await prisma.obstacleReport.findUniqueOrThrow({ where: { id: o.id } })).description).toBe('Trottoir fermé');
    expect((await b.put(`${api}/move/obstacles/${o.id}/denial`)).status).toBe(404);
    await prisma.obstacleReport.update({ where: { id: o.id }, data: { status: 'PUBLISHED' } });
    await ok(b.put(`${api}/move/obstacles/${o.id}/denial`));
    const seen = (await ok(b.get(`${api}/move/obstacles?minLat=48.6&maxLat=48.8&minLon=2.2&maxLon=2.4`))).items.find((x: { id: string }) => x.id === o.id);
    expect(seen).toMatchObject({ contested: true, deniedByMe: true, mine: false });
    await prisma.obstacleReport.delete({ where: { id: o.id } });
  });
});

describe('Recette : bilan privé', () => {
  it('proposé après la sortie, gardé pour soi, jamais publié', async () => {
    await clear();
    const future = await plan(a);
    expect((await a.get(`${api}/outing-reviews/${future}`)).body.error.code).toBe('not_finished');
    const id = await plan(a, { ago: 1 });
    expect((await ok(a.get(`${api}/home`))).review).toMatchObject({ planId: id, place: 'Musée Fictif des Retours' });
    const r = await ok(a.put(`${api}/outing-reviews/${id}`, { worked: ['place', 'place', 'company'], obstacle: 'toilet', extraMinutes: 10, note: 'Barre d’appui cassée' }));
    expect(r).toMatchObject({ worked: ['place', 'company'], obstacle: 'toilet', extraMinutes: 10, note: 'Barre d’appui cassée' });
    expect((await ok(a.get(`${api}/home`))).review).toBeNull();
    expect((await b.get(`${api}/outing-reviews/${id}`)).status).toBe(404);
    expect(JSON.stringify(await detail(b, placeId))).not.toContain('Barre');
    expect(await prisma.report.count({ where: { placeId } })).toBe(0);
    // Chiffré en base.
    const [raw] = await prisma.$queryRaw<{ content: unknown }[]>`SELECT content FROM "OutingReview" WHERE "planId" = ${id}`;
    expect(JSON.stringify(raw.content)).not.toContain('cassée');
    expect(JSON.stringify((await ok(a.get(`${api}/me/export`))).outingReviews)).toContain('cassée');
    await ok(a.del(`${api}/outing-reviews/${id}`));
    expect((await ok(a.get(`${api}/outing-reviews`))).items).toEqual([]);
    expect((await ok(a.get(`${api}/outing-reviews/pending`))).review).toBeNull();
  });

  it('« Pas cette fois » vaut pour une sortie, « Ne plus demander » pour toutes ; une vieille sortie n’est pas demandée', async () => {
    const u = await newUser();
    await profile(u);
    await plan(u, { ago: 9 });
    const pending = async () => (await ok(u.get(`${api}/outing-reviews/pending`))).review?.planId ?? null;
    expect(await pending()).toBeNull();
    const one = await plan(u, { ago: 2 }), two = await plan(u, { ago: 3 });
    expect(await pending()).toBe(one);
    await ok(u.post(`${api}/outing-reviews/${one}/skip`));
    expect(await pending()).toBe(two);
    await ok(u.put(`${api}/outing-reviews/settings`, { askReview: false }));
    expect(await pending()).toBeNull();
    // Le bilan reste possible depuis le plan.
    expect((await u.put(`${api}/outing-reviews/${two}`, {})).status).toBe(200);
  });
});

describe('Recette : marge personnelle', () => {
  it.each([
    [[10, 10], null], [[0, 0, 0], 0], [[10, 12, 8], 15], [[5, 5, 5, 90], 5], [[60, 90, 120], 60],
  ])('écarts %j : %s min', (gaps, expected) => expect(marginFrom(gaps as number[])).toBe(expected));

  it('jamais sans accord ; expliquée ; acceptée ; appliquée ; remise à zéro ; accord retiré', async () => {
    const u = await newUser();
    await profile(u);
    const s = () => ok(u.get(`${api}/outing-reviews/settings`));
    for (const [i, extraMinutes] of [10, 12, 8].entries()) await ok(u.put(`${api}/outing-reviews/${await plan(u, { ago: i + 1 })}`, { extraMinutes }));
    expect(await s()).toMatchObject({ marginConsent: false, suggestion: null, basis: [], marginMinutes: null });
    const r = await ok(u.put(`${api}/outing-reviews/settings`, { marginConsent: true }));
    expect(r).toMatchObject({ suggestion: 15, marginMinutes: null, explanation: '15 min de plus auraient suffi pour 3 de vos 3 dernières sorties.' });
    // Proposée, pas appliquée.
    const input = { placeId, date: day(15), startTime: '14:30', door: { tripMinutes: 20, leaveAt: '16:30' } };
    const check = async (door = {}) => (await ok(u.post(`${api}/planner/outing-checks`, { ...input, door: { ...input.door, ...door } }))).settings;
    expect((await check()).marginApplied).toBe(false);
    expect((await u.post(`${api}/outing-reviews/margin`, { minutes: 40 })).body.error.code).toBe('suggestion_changed');
    await ok(u.post(`${api}/outing-reviews/margin`, { minutes: 15 }));
    expect(await check()).toMatchObject({ marginApplied: true, comfortMinutes: 15 });
    // Ce que la personne choisit pour cette sortie l'emporte.
    expect(await check({ comfortMinutes: 0 })).toMatchObject({ marginApplied: false, comfortMinutes: 0 });
    expect(await ok(u.del(`${api}/outing-reviews/margin`))).toMatchObject({ marginMinutes: null, basis: [], suggestion: null, missing: 3 });
    expect(await check()).toMatchObject({ marginApplied: false, comfortMinutes: null });
    await ok(u.put(`${api}/outing-reviews/settings`, { marginConsent: false }));
    expect(await s()).toMatchObject({ marginConsent: false, marginMinutes: null });
  });

  it('écart mesuré à l’arrivée : seulement avec accord, en minutes', async () => {
    const u = await newUser();
    await profile(u);
    const go = async () => {
      const id = await plan(u);
      const row = await prisma.plan.findUniqueOrThrow({ where: { id } });
      const c = row.content as unknown as PlanContent;
      const home = new Date(Date.now() - 12 * 60_000).toISOString();
      const segments = c.door!.segments.map((x, i, all) => (i === all.length - 1 ? { ...x, to: home } : x));
      const s = await prisma.outingSession.create({ data: { userId: u.userId, planId: id, content: { steps: segments, timeZone: 'Europe/Paris', place: 'x', reason: 'x', incidents: [], contacts: [], unavailable: { stops: [], modes: [] }, data: { text: '', at: null }, leaveVenue: home, deadline: null, door: {}, costEuros: null } as never } });
      const last = segments.length;
      await ok(u.put(`${api}/outing-sessions/${s.id}/step`, { step: last, version: 1 }));
      await ok(u.post(`${api}/outing-sessions/${s.id}/end`));
      return (await ok(u.get(`${api}/outing-reviews/${id}`))).measuredMinutes;
    };
    expect(await go()).toBeNull();
    await ok(u.put(`${api}/outing-reviews/settings`, { marginConsent: true }));
    expect(await go()).toBe(12);
  });
});

describe('Recette : refaire une sortie', () => {
  it('un mois plus tard : préférences gardées, tout le reste recalculé', async () => {
    await clear();
    const id = await plan(a, { ago: 30 });
    await prisma.plan.update({ where: { id }, data: { checklist: { booking: true } } });
    const t = await ok(a.get(`${api}/outing-templates/from-plan/${id}`));
    expect(t).toMatchObject({ placeId, startTime: '14:30', transport: 'taxi', available: true, door: { tripMinutes: 20, settleMinutes: 10, comfortMinutes: 15, leaveAt: '16:30' } });
    expect(Object.keys(t.door).sort()).toEqual(['comfortMinutes', 'leaveAt', 'settleMinutes', 'tripMinutes']);
    // Le lieu a changé depuis : la nouvelle vérification le voit.
    await ok(report(b, placeId, { type: 'ELEVATOR_OUT_OF_ORDER' }));
    const input = { placeId, date: day(3), startTime: t.startTime, transport: t.transport, door: t.door };
    const check = await ok(a.post(`${api}/planner/outing-checks`, input));
    expect(check.proposals[0].mode).toBe('taxi');
    const next = await ok(a.post(`${api}/planner/outing-checks/save`, { ...input, proposalId: check.proposals[0].id }));
    expect(next.id).not.toBe(id);
    expect(next).toMatchObject({ status: 'DRAFT' });
    const row = await prisma.plan.findUniqueOrThrow({ where: { id: next.id } });
    expect(row.checklist).toEqual({});
    expect(row.replacesId).toBeNull();
    expect((row.content as unknown as PlanContent).findings!.some((f) => f.topic === 'Signalement')).toBe(true);
    // L'ancienne sortie n'a pas bougé.
    expect((await prisma.plan.findUniqueOrThrow({ where: { id } })).status).toBe('CONFIRMED');
  });

  it('modèle personnel : sans Together ni partage, limité à ce que la personne garde, renommable, effaçable', async () => {
    await clear();
    const u = await newUser();
    await profile(u);
    const id = await plan(u, { ago: 2 });
    const t = await ok(u.post(`${api}/outing-templates`, { planId: id, name: 'Mon musée', keep: ['durations'] }));
    expect(t).toMatchObject({ name: 'Mon musée', startTime: null, transport: null });
    expect(t.door.leaveAt).toBeUndefined();
    await ok(u.patch(`${api}/outing-templates/${t.id}`, { name: 'Musée du mardi' }));
    expect((await b.patch(`${api}/outing-templates/${t.id}`, { name: 'x' })).status).toBe(404);
    expect((await b.del(`${api}/outing-templates/${t.id}`)).status).toBe(404);
    // Le plan d'origine peut disparaître, le modèle reste.
    await prisma.plan.delete({ where: { id } });
    expect((await ok(u.get(`${api}/outing-templates`))).items).toMatchObject([{ name: 'Musée du mardi', available: true }]);
    expect(await prisma.togetherProfile.count({ where: { userId: u.userId } })).toBe(0);
    const [raw] = await prisma.$queryRaw<{ content: unknown }[]>`SELECT content FROM "OutingTemplate" WHERE id = ${t.id}`;
    expect(JSON.stringify(raw.content)).not.toContain('Musée');
    // Lieu retiré : dit, pas proposé.
    await prisma.outingTemplate.update({ where: { id: t.id }, data: { content: { ...t, placeId: '00000000-0000-4000-8000-000000000000' } } });
    expect((await ok(u.get(`${api}/outing-templates`))).items[0]).toMatchObject({ available: false });
    // Accord retiré : bilans et modèles effacés.
    await ok(u.del(`${api}/me/consents/needs`));
    expect((await ok(u.get(`${api}/outing-templates`))).items).toEqual([]);
  });

  it('événement passé : lieu repris, horaire non ; événement importé : refusé clairement', () => {
    const base = { place: { placeId: 'p', name: 'Ciné', event: { id: 'e', title: 'Film du 12', startsAt: '' } }, intent: { activityLabel: 'cinéma', startTime: '20:00' }, adjustments: { door: { leaveAt: '22:30', settleMinutes: 10 } } } as unknown as PlanContent;
    const r = fromPlan(base);
    expect(r.content).toMatchObject({ startTime: null, door: { settleMinutes: 10 } });
    expect(r.content.door.leaveAt).toBeUndefined();
    expect(r.notes[0]).toContain('Film du 12');
    expect(() => fromPlan({ ...base, cultureEvent: { id: 'c' } } as unknown as PlanContent)).toThrow('événement unique');
  });
});

it.skipIf(!process.env.FIXTURES)('fixtures communes avec l’app', async () => {
  await clear();
  const u = await newUser();
  await profile(u);
  const ids = [await plan(u, { ago: 1 }), await plan(u, { ago: 2 }), await plan(u, { ago: 3 })];
  const context = await ok(u.get(`${api}/outing-reviews/${ids[0]}`));
  const r = await ok(report(a, placeId, { type: 'ELEVATOR_OUT_OF_ORDER', zone: 'INSIDE', observedOn: day(-1) }));
  await ok(b.put(`${api}/places/reports/${r.id}/denial`));
  const preview = await ok(u.post(`${api}/places/${placeId}/reports/preview`, { type: 'WORKS', zone: 'ENTRANCE', description: 'Rampe fermée. Je viens tous les mardis.' }));
  for (const [i, id] of ids.entries()) await ok(u.put(`${api}/outing-reviews/${id}`, { worked: ['place'], obstacle: 'none', extraMinutes: [10, 12, 8][i] }));
  const off = await ok(u.get(`${api}/outing-reviews/settings`));
  const on = await ok(u.put(`${api}/outing-reviews/settings`, { marginConsent: true }));
  const accepted = await ok(u.post(`${api}/outing-reviews/margin`, { minutes: 15 }));
  const reuse = await ok(u.get(`${api}/outing-templates/from-plan/${ids[0]}`));
  await ok(u.post(`${api}/outing-templates`, { planId: ids[0], name: 'Mon musée du samedi' }));
  const templates = await ok(u.get(`${api}/outing-templates`));
  const mine = await ok(a.get(`${api}/places/reports/mine`));
  const openReports = (await detail(u, placeId)).openReports;
  writeFileSync('../mobile/test/fixtures/field_reports.json', `${JSON.stringify({ context, reviews: (await ok(u.get(`${api}/outing-reviews`))).items, preview, settings: { off, on, accepted }, reuse, templates, mine, openReports }, null, 1)}\n`);
});
