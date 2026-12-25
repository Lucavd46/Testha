import { beforeAll, describe, expect, it } from 'vitest';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { adultConsent, app, newUser, withWheelchairProfile, type TestUser } from './helpers';
import { prisma } from '../src/lib/prisma';

const root = '/api/v1/together';
type M = TestUser & { pid: string };
const tomorrow = (days = 1) => new Date(Date.now() + days * 86400_000).toISOString();
async function join(alias: string): Promise<M> {
  const u = await newUser();
  const r = await u.put(root + '/me', { alias, interests: ['concerts'], ...adultConsent });
  expect(r.status).toBe(200);
  return { ...u, pid: r.body.id };
}
async function friends(a: M, b: M) {
  await a.post(root + '/invitations', { profileId: b.pid });
  const c = (await b.get(root)).body.connections.find((x: any) => x.profile.id === a.pid);
  expect((await b.post(`${root}/connections/${c.id}/accept`)).status).toBe(204);
  return c.id as string;
}
async function addTo(path: string, owner: M, m: M) {
  expect((await owner.post(path + '/invitations', { profileId: m.pid })).status).toBe(204);
  expect((await m.post(path + '/accept')).status).toBe(204);
}
async function makeGroup(owner: M, ...members: M[]) {
  const g = await owner.post(root + '/groups', { clientId: randomUUID(), name: 'Sorties du samedi' });
  const path = `${root}/groups/${g.body.id}`;
  for (const m of members) { await friends(owner, m); await addTo(path, owner, m); }
  return path;
}
const say = (u: M, path: string, content: string) => u.post(path + '/messages', { clientId: randomUUID(), content });
async function makeOuting(u: M, path: string, extra: object = {}) {
  const r = await u.post(path + '/outings', { clientId: randomUUID(), title: 'Concert', location: 'Salle publique', startAt: tomorrow(), ...extra });
  expect(r.status).toBe(200);
  return `${path}/outings/${r.body.id}`;
}
const makePlace = (isDemo = false) => prisma.place.create({ data: {
  name: 'Salle de test ' + randomUUID().slice(0, 8), category: 'CONCERT_VENUE', address: '1 rue du Test', city: 'Testville', latitude: 48, longitude: 6, isDemo,
  attributes: { create: [{ key: 'ENTRANCE_STEP_FREE', value: 'yes', status: 'DECLARED' }] },
} });

describe('Together V4 — discussion de groupe et non lus', () => {
  it('membres actifs seulement, idempotence, chiffrement, historique depuis l’arrivée, non lus et pagination', async () => {
    const [a, b, c, out] = [await join('Alpha'), await join('Beta'), await join('Gamma'), await join('Tiers')];
    const path = await makeGroup(a, b);
    const gid = path.split('/').pop()!;
    const payload = { clientId: randomUUID(), content: 'Bonjour à tous' };
    const first = await a.post(path + '/messages', payload);
    expect(first.status).toBe(200);
    expect((await a.post(path + '/messages', payload)).body.id).toBe(first.body.id);
    expect((await a.post(path + '/messages', { ...payload, content: 'Autre' })).status).toBe(409);
    expect((await a.post(path + '/messages', { clientId: randomUUID(), content: '   ' })).status).toBe(400);
    expect((await request(app).get(path + '/messages')).status).toBe(401);
    expect((await out.get(path + '/messages')).status).toBe(404);
    expect((await say(out, path, 'intrus')).status).toBe(404);
    // Invitée mais pas encore membre : aucun message, aucune écriture.
    await friends(a, c);
    await a.post(path + '/invitations', { profileId: c.pid });
    for (const r of [await c.get(path + '/messages'), await say(c, path, 'x'), await c.get(path + '/polls'), await c.post(path + '/read', { messageId: first.body.id })]) expect(r.status).toBe(404);
    const seen = (await b.get(path + '/messages')).body.messages;
    expect(seen).toMatchObject([{ content: 'Bonjour à tous', author: 'Alpha', mine: false, canDelete: false }]);
    expect(JSON.stringify(seen)).not.toContain(a.userId);
    const raw = await prisma.$queryRaw<{ content: string }[]>`SELECT "content" FROM "TogetherGroupMessage" WHERE "groupId" = ${gid}`;
    expect(raw[0].content).toMatch(/^v1\./);
    // Non lus : pour B, pas pour l'auteur ; le repère avance sans jamais reculer.
    const second = await say(a, path, 'Deuxième');
    expect((await b.get(path)).body.unread).toBe(2);
    expect((await a.get(path)).body.unread).toBe(0);
    expect((await b.post(path + '/read', { messageId: second.body.id })).status).toBe(204);
    expect((await b.post(path + '/read', { messageId: first.body.id })).status).toBe(204);
    expect((await b.get(root + '/groups')).body.items[0].unread).toBe(0);
    // Aucun accusé de lecture exposé aux autres.
    expect(JSON.stringify((await a.get(path)).body)).not.toMatch(/readAt|lastRead/i);
    // C arrive : elle ne voit pas les anciens messages et n'a aucun non lu.
    expect((await c.post(path + '/accept')).status).toBe(204);
    expect((await c.get(path + '/messages')).body.messages).toEqual([]);
    expect((await c.get(path)).body.unread).toBe(0);
    expect((await c.post(path + '/read', { messageId: first.body.id })).status).toBe(404);
    for (let i = 0; i < 31; i++) await say(b, path, `Message ${i}`);
    const page = (await c.get(path + '/messages')).body;
    expect(page.messages).toHaveLength(30);
    const rest = (await c.get(`${path}/messages?before=${page.nextCursor}`)).body;
    expect(rest.messages.map((m: any) => m.content)).toEqual(['Message 0']);
    expect((await c.get(`${path}/messages?before=${first.body.id}`)).status).toBe(404);
  });

  it('suppression, signalement d’un seul message, départ : mes messages partent avec moi', async () => {
    const [a, b, c] = [await join('Alpha'), await join('Beta'), await join('Gamma')];
    const path = await makeGroup(a, b, c);
    const mb = await say(b, path, 'Message de Beta');
    const mc = await say(c, path, 'Message de Gamma');
    expect((await c.del(`${path}/messages/${mb.body.id}`)).status).toBe(404);
    expect((await b.post(`${path}/messages/${mb.body.id}/report`, { reason: 'SPAM', shareMessage: true })).status).toBe(404);
    expect((await c.post(`${path}/messages/${mb.body.id}/report`, { reason: 'SPAM' })).status).toBe(400);
    expect((await c.post(`${path}/messages/${mb.body.id}/report`, { reason: 'SPAM', shareMessage: true })).status).toBe(204);
    const report = await prisma.togetherReport.findFirstOrThrow({ where: { reporterId: c.userId } });
    expect(report.reportedId).toBe(b.userId);
    expect(report.evidenceEnc).toMatch(/^v1\./);
    expect((await a.del(`${path}/messages/${mc.body.id}`)).status).toBe(204); // organisateur
    expect((await b.del(path + '/membership')).status).toBe(204);
    expect((await a.get(path + '/messages')).body.messages).toEqual([]);
    expect((await b.get(path + '/messages')).status).toBe(404);
  });

  it('messages privés : non lus par personne, lecture personnelle', async () => {
    const [a, b, c] = [await join('Alpha'), await join('Beta'), await join('Gamma')];
    const link = await friends(a, b);
    const m = await a.post(`${root}/connections/${link}/messages`, { clientId: randomUUID(), content: 'Coucou' });
    expect((await b.get(root)).body.connections[0].unread).toBe(1);
    expect((await a.get(root)).body.connections[0].unread).toBe(0);
    expect((await b.get(root + '/activity')).body).toMatchObject({ unreadMessages: 1, items: [{ kind: 'MESSAGE', title: 'Alpha', connectionId: link, count: 1 }] });
    expect(JSON.stringify((await b.get(root + '/activity')).body)).not.toContain('Coucou');
    expect((await c.post(`${root}/connections/${link}/read`, { messageId: m.body.id })).status).toBe(404);
    expect((await b.post(`${root}/connections/${link}/read`, { messageId: m.body.id })).status).toBe(204);
    expect((await b.get(root)).body.connections[0].unread).toBe(0);
    expect(JSON.stringify((await a.get(`${root}/connections/${link}/thread`)).body)).not.toMatch(/readAt/i);
  });
});

describe('Together V4 — notifications', () => {
  it('préférences validées, activité filtrée, sourdine personnelle, cloisonnement', async () => {
    const [a, b, out] = [await join('Alpha'), await join('Beta'), await join('Tiers')];
    const path = await makeGroup(a, b);
    await say(a, path, 'Bonjour');
    await makeOuting(a, path);
    await a.post(path + '/polls', { clientId: randomUUID(), kind: 'ACTIVITY', title: 'On fait quoi ?', options: [{ label: 'Cinéma' }, { label: 'Concert' }] });
    const kinds = async (u: M) => (await u.get(root + '/activity')).body.items.map((i: any) => i.kind).sort();
    expect(await kinds(b)).toEqual(['GROUP_MESSAGE', 'OUTING', 'POLL']);
    expect(await kinds(out)).toEqual([]);
    const prefs = (await b.get(root + '/notifications')).body;
    expect(prefs).toEqual({ messages: true, groupMessages: true, invitations: true, outings: true, polls: true, showDetails: false, quietStart: null, quietEnd: null });
    expect((await b.put(root + '/notifications', { ...prefs, quietStart: '25:00', quietEnd: '07:00' })).status).toBe(400);
    expect((await b.put(root + '/notifications', { ...prefs, quietStart: '22:00' })).status).toBe(400);
    expect((await b.put(root + '/notifications', { ...prefs, polls: false, quietStart: '22:00', quietEnd: '07:00' })).body).toMatchObject({ polls: false, quietStart: '22:00' });
    expect(await kinds(b)).toEqual(['GROUP_MESSAGE', 'OUTING']);
    expect((await a.get(root + '/notifications')).body.polls).toBe(true);
    expect((await b.put(path + '/preferences', { muted: true })).status).toBe(204);
    expect(await kinds(b)).toEqual([]);
    expect((await b.get(path)).body).toMatchObject({ muted: true, unread: 1 }); // toujours consultable
    expect((await a.get(path)).body.muted).toBe(false);
    expect((await out.put(path + '/preferences', { muted: true })).status).toBe(404);
    expect((await (await newUser()).get(root + '/activity')).status).toBe(403);
  });
});

describe('Together V4 — sondages', () => {
  it('activité, lieu et date ; totaux sans noms ; un vote modifiable ; clôture', async () => {
    const [a, b, c, out] = [await join('Alpha'), await join('Beta'), await join('Gamma'), await join('Tiers')];
    const path = await makeGroup(a, b, c);
    const other = await makeGroup(a);
    const base = { clientId: randomUUID(), kind: 'ACTIVITY', title: 'Samedi soir ?', multiple: false, options: [{ label: 'Cinéma' }, { label: 'Concert' }] };
    for (const bad of [
      { ...base, options: [{ label: 'Seul' }] }, { ...base, options: [{ label: 'Idem' }, { label: 'idem' }] }, { ...base, kind: 'DATE' },
      { ...base, kind: 'DATE', options: [{ startAt: tomorrow(-1) }, { startAt: tomorrow(2) }] }, { ...base, options: [{ label: 'A', placeId: randomUUID() }, { label: 'B' }] },
    ]) expect((await b.post(path + '/polls', bad)).status).toBe(400);
    const poll = await b.post(path + '/polls', base); // tout membre peut créer un sondage
    expect(poll.status).toBe(200);
    expect((await b.post(path + '/polls', base)).body.id).toBe(poll.body.id);
    const pp = `${path}/polls/${poll.body.id}`;
    const get = async (u: M) => (await u.get(path + '/polls')).body.items[0];
    const [cinema, concert] = (await get(a)).options.map((o: any) => o.id);
    expect((await a.put(pp + '/vote', { optionIds: [cinema, concert] })).status).toBe(400);
    expect((await a.put(pp + '/vote', { optionIds: [randomUUID()] })).status).toBe(404);
    expect((await out.put(pp + '/vote', { optionIds: [cinema] })).status).toBe(404);
    expect((await a.put(`${other}/polls/${poll.body.id}/vote`, { optionIds: [cinema] })).status).toBe(404); // autre groupe
    expect((await a.put(pp + '/vote', { optionIds: [cinema] })).status).toBe(204);
    expect((await a.put(pp + '/vote', { optionIds: [concert] })).status).toBe(204);
    expect((await c.put(pp + '/vote', { optionIds: [concert] })).status).toBe(204);
    const seen = await get(b);
    expect(seen).toMatchObject({ voters: 2, options: [{ votes: 0, mine: false }, { votes: 2, mine: false }] });
    expect(JSON.stringify(seen)).not.toMatch(/memberId|Gamma/);
    expect((await a.put(pp + '/vote', { optionIds: [] })).status).toBe(204);
    expect((await get(a)).voters).toBe(1);
    expect((await c.post(pp + '/close')).status).toBe(404);
    expect((await b.post(pp + '/close')).status).toBe(204);
    expect((await a.put(pp + '/vote', { optionIds: [cinema] })).status).toBe(409);
    expect((await c.del(pp)).status).toBe(404);
    expect((await a.del(pp)).status).toBe(204);
    const place = await makePlace();
    const lieu = await a.post(path + '/polls', { clientId: randomUUID(), kind: 'PLACE', title: 'Quel lieu ?', options: [{ label: place.name, placeId: place.id }, { label: 'Autre lieu' }] });
    expect(lieu.status).toBe(200);
    expect((await get(b)).options[0].place).toMatchObject({ id: place.id, accessLevel: 'partial', isDemo: false });
    expect((await a.post(path + '/polls', { clientId: randomUUID(), kind: 'DATE', title: 'Quand ?', options: [{ startAt: tomorrow(3) }, { startAt: tomorrow(4) }] })).status).toBe(200);
    const raw = await prisma.$queryRaw<{ label: string }[]>`SELECT "label" FROM "TogetherPollOption" WHERE "pollId" = ${lieu.body.id}`;
    expect(raw.every((r) => r.label.startsWith('v1.'))).toBe(true);
  });
});

describe('Together V4 — organisation, accessibilité et trajets', () => {
  it('proposition par les membres sur accord de l’organisateur ; l’auteur gère sa sortie', async () => {
    const [a, b, c] = [await join('Alpha'), await join('Beta'), await join('Gamma')];
    const path = await makeGroup(a, b, c);
    expect((await b.put(path + '/settings', { membersCanPropose: true })).status).toBe(404);
    expect((await a.put(path + '/settings', { membersCanPropose: true })).status).toBe(204);
    const o = await makeOuting(b, path);
    expect((await c.post(o + '/cancel')).status).toBe(404);
    expect((await b.post(o + '/cancel')).status).toBe(204);
    expect((await c.del(o)).status).toBe(404);
    expect((await b.del(o)).status).toBe(204);
  });

  it('accessibilité publique du lieu ; mes besoins ne sont comparés que pour moi', async () => {
    const [a, b] = [await join('Alpha'), await join('Beta')];
    await withWheelchairProfile(b);
    const path = await makeGroup(a, b);
    const place = await makePlace();
    const o = await makeOuting(a, path);
    expect((await a.get(o)).body).toMatchObject({ place: null, access: null, tasks: [], rides: [] });
    expect((await b.put(o + '/place', { placeId: place.id })).status).toBe(404);
    expect((await a.put(o + '/place', { placeId: randomUUID() })).status).toBe(404);
    expect((await a.put(o + '/place', { placeId: place.id })).status).toBe(204);
    const forB = (await b.get(o)).body, forA = (await a.get(o)).body;
    expect(forB).toMatchObject({ location: place.name, place: { id: place.id, accessLevel: 'partial' } });
    // Informations manquantes : annoncées inconnues, jamais supposées.
    expect(forB.access.needs.find((n: any) => n.need === 'accessible_toilet').result).toBe('unknown');
    expect(forB.access.needs.find((n: any) => n.need === 'step_free_entrance').result).toBe('met');
    expect(forA.access.needs).toEqual([]);
    expect(JSON.stringify(forA)).not.toMatch(/wheelchair|accessible_toilet|85 cm/);
  });

  it('tâches : chacun ne s’engage que pour soi', async () => {
    const [a, b, c] = [await join('Alpha'), await join('Beta'), await join('Gamma')];
    const path = await makeGroup(a, b, c);
    const o = await makeOuting(a, path);
    const t = await b.post(o + '/tasks', { clientId: randomUUID(), label: 'Appeler la salle pour l’accès' });
    const tp = `${o}/tasks/${t.body.id}`;
    const task = async (u: M) => (await u.get(o)).body.tasks[0];
    expect((await b.put(tp, { action: 'claim', memberId: a.pid })).status).toBe(400); // désigner quelqu'un : impossible
    expect((await c.put(tp, { action: 'claim' })).status).toBe(204);
    expect((await b.put(tp, { action: 'claim' })).status).toBe(409);
    expect((await b.put(tp, { action: 'done' })).status).toBe(409);
    expect((await c.put(tp, { action: 'done' })).status).toBe(204);
    expect(await task(b)).toMatchObject({ done: true, assignee: 'Gamma', mine: false });
    expect((await c.put(tp, { action: 'release' })).status).toBe(204);
    expect(await task(b)).toMatchObject({ done: false, assignee: null });
    await c.put(tp, { action: 'claim' });
    await c.put(o + '/rsvp', { decision: 'NOT_GOING' }); // se retirer libère la tâche
    expect((await task(a)).assignee).toBeNull();
    expect((await c.del(tp)).status).toBe(404);
    expect((await b.del(tp)).status).toBe(204);
    await a.post(o + '/cancel');
    expect((await b.post(o + '/tasks', { clientId: randomUUID(), label: 'Trop tard' })).status).toBe(409);
  });

  it('trajets : volontaires, précisions réservées aux personnes acceptées, places respectées, refus définitif', async () => {
    const [a, b, c, d] = [await join('Alpha'), await join('Beta'), await join('Gamma'), await join('Delta')];
    const path = await makeGroup(a, b, c, d);
    const o = await makeOuting(a, path);
    const offer = { kind: 'OFFER', seats: 1, location: 'Gare de Nancy', note: 'Voiture bleue, 18 h 30' };
    expect((await a.put(o + '/ride', { ...offer, seats: 9 })).status).toBe(400);
    expect((await a.put(o + '/ride', offer)).status).toBe(204);
    const ride = async (u: M) => (await u.get(o)).body.rides[0];
    const rp = `${o}/rides/${(await ride(b)).id}`;
    expect(await ride(b)).toMatchObject({ alias: 'Alpha', location: 'Gare de Nancy', note: null, seatsLeft: 1, requests: [] });
    expect((await a.post(rp + '/request')).status).toBe(409);
    for (const u of [b, c, d]) expect((await u.post(rp + '/request')).status).toBe(204);
    expect((await b.post(rp + '/request')).status).toBe(204);
    expect((await a.get(root + '/activity')).body.items.filter((i: any) => i.kind === 'RIDE_REQUEST')).toHaveLength(3);
    const reqs = Object.fromEntries((await ride(a)).requests.map((r: any) => [r.alias, r.id]));
    expect((await ride(c)).requests).toEqual([]); // une demande n'est visible que de l'auteur du trajet
    expect((await b.put(`${rp}/requests/${reqs.Beta}`, { accept: true })).status).toBe(404);
    expect((await a.put(`${rp}/requests/${reqs.Beta}`, { accept: true })).status).toBe(204);
    expect((await a.put(`${rp}/requests/${reqs.Gamma}`, { accept: true })).status).toBe(409);
    expect((await a.put(`${rp}/requests/${reqs.Gamma}`, { accept: false })).status).toBe(204);
    expect((await c.del(rp + '/request')).status).toBe(404);
    expect(await ride(b)).toMatchObject({ note: 'Voiture bleue, 18 h 30', myRequest: 'ACCEPTED', seatsLeft: 0 });
    expect(await ride(c)).toMatchObject({ note: null, myRequest: 'DECLINED' });
    expect((await a.put(o + '/ride', { ...offer, location: 'Ailleurs' })).status).toBe(409);
    await b.put(o + '/rsvp', { decision: 'CLEAR' }); // changer d'avis retire la demande
    expect((await ride(a)).seatsLeft).toBe(1);
    const raw = await prisma.$queryRaw<{ location: string; note: string }[]>`SELECT r."location", r."note" FROM "TogetherRide" r WHERE r."outingId" = ${o.split('/').pop()!}`;
    expect(raw[0].location).toMatch(/^v1\./);
    expect(raw[0].note).toMatch(/^v1\./);
    await a.put(o + '/rsvp', { decision: 'NOT_GOING' });
    expect((await c.get(o)).body.rides).toEqual([]);
  });

  it('deux acceptations simultanées ne dépassent pas les places', async () => {
    const [a, b, c] = [await join('Alpha'), await join('Beta'), await join('Gamma')];
    const path = await makeGroup(a, b, c);
    const o = await makeOuting(a, path);
    await a.put(o + '/ride', { kind: 'OFFER', seats: 1, location: 'Gare' });
    const id = (await b.get(o)).body.rides[0].id;
    await b.post(`${o}/rides/${id}/request`); await c.post(`${o}/rides/${id}/request`);
    const reqs = (await a.get(o)).body.rides[0].requests;
    const r = await Promise.all(reqs.map((x: any) => a.put(`${o}/rides/${id}/requests/${x.id}`, { accept: true })));
    expect(r.map((x) => x.status).sort()).toEqual([204, 409]);
  });
});

describe('Together V4 — partage choisi, blocage, export et suppression', () => {
  let a: M, b: M, c: M, path: string, o: string;
  beforeAll(async () => {
    [a, b, c] = [await join('Alpha'), await join('Beta'), await join('Gamma')];
    path = await makeGroup(a, b, c);
    o = await makeOuting(a, path);
  });

  it('rien n’est partagé sans accord ; par groupe ; retirable', async () => {
    await withWheelchairProfile(b);
    const shared = async (u: M, p = path) => (await u.get(p)).body.members.find((m: any) => m.profile.id === b.pid)?.shared;
    expect(await shared(a)).toEqual([]); // le profil fonctionnel n'est jamais recopié
    const items = [{ key: 'HELPFUL', content: 'Une pause au calme toutes les heures' }];
    expect((await b.put(path + '/sharing', { items })).status).toBe(400);
    expect((await b.put(path + '/sharing', { items: [{ key: 'MEDICAL', content: 'x' }], acceptSharing: true })).status).toBe(400);
    expect((await b.put(path + '/sharing', { items, acceptSharing: true })).status).toBe(204);
    expect(await shared(a)).toEqual(items);
    const second = `${root}/groups/${(await a.post(root + '/groups', { clientId: randomUUID(), name: 'Autre groupe' })).body.id}`;
    await addTo(second, a, b);
    expect(await shared(a, second)).toEqual([]); // un accord ne vaut que pour un groupe
    expect((await b.del(path + '/sharing')).status).toBe(204);
    expect(await shared(a)).toEqual([]);
    await b.put(path + '/sharing', { items, acceptSharing: true });
  });

  it('un blocage révoque tout : discussion, sondages, organisation, partage, activité', async () => {
    const poll = await c.post(path + '/polls', { clientId: randomUUID(), kind: 'ACTIVITY', title: 'Quoi ?', options: [{ label: 'Un' }, { label: 'Deux' }] });
    const m = await say(b, path, 'Message de Beta');
    await b.put(o + '/ride', { kind: 'NEED', location: 'Centre-ville' });
    const option = (await b.get(path + '/polls')).body.items[0].options[0].id;
    await b.put(`${path}/polls/${poll.body.id}/vote`, { optionIds: [option] });
    expect((await a.put(root + '/blocks', { profileId: b.pid })).status).toBe(204);
    const attempts = await Promise.all([
      b.get(path), b.get(path + '/messages'), say(b, path, 'encore'), b.get(path + '/polls'), b.put(`${path}/polls/${poll.body.id}/vote`, { optionIds: [option] }),
      b.get(o), b.put(o + '/ride', { kind: 'NEED', location: 'X Y' }), b.post(o + '/tasks', { clientId: randomUUID(), label: 'Tâche' }),
      b.put(path + '/sharing', { items: [], acceptSharing: true }), b.post(path + '/read', { messageId: m.body.id }), b.put(path + '/preferences', { muted: true }),
    ]);
    expect(attempts.map((r) => r.status)).toEqual(attempts.map(() => 404));
    expect((await c.get(path + '/messages')).body.messages).toEqual([]);
    expect((await c.get(path + '/polls')).body.items[0].voters).toBe(0);
    expect((await c.get(o)).body.rides).toEqual([]);
    expect((await b.get(root + '/activity')).body.items.filter((i: any) => i.groupId === path.split('/').pop())).toEqual([]);
    expect(await prisma.togetherShareItem.count({ where: { member: { profileId: b.pid, group: { name: { not: '' } }, groupId: path.split('/').pop() } } })).toBe(0);
  });

  it('export complet, sans données d’autrui hors du groupe ; suppression du profil sans reste', async () => {
    await say(c, path, 'À samedi');
    await c.put(root + '/notifications', { messages: true, groupMessages: false, invitations: true, outings: true, polls: true, showDetails: false, quietStart: null, quietEnd: null });
    const exp = (await c.get('/api/v1/me/export')).body;
    expect(exp.togetherGroups[0].messages[0].content).toBe('À samedi');
    expect(exp.togetherGroups[0].polls[0].title).toBe('Quoi ?');
    expect(exp.togetherGroups[0].organisation).toHaveLength(1);
    expect(exp.togetherNotifications.groupMessages).toBe(false);
    expect(JSON.stringify(exp.togetherGroups)).not.toContain(a.userId);
    const memberIds = (await prisma.togetherGroupMember.findMany({ where: { profileId: c.pid }, select: { id: true } })).map((x) => x.id);
    expect((await c.del(root + '/me')).status).toBe(204);
    expect(await prisma.togetherGroupMessage.count({ where: { memberId: { in: memberIds } } })).toBe(0);
    expect(await prisma.togetherNotificationPrefs.count({ where: { profileId: c.pid } })).toBe(0);
    expect((await a.del(root + '/me')).status).toBe(204);
    expect(await prisma.togetherPoll.count({ where: { groupId: path.split('/').pop() } })).toBe(0);
    expect((await prisma.calendarEvent.count({ where: { userId: { in: [a.userId, b.userId, c.userId] } } }))).toBe(0);
  });
});
