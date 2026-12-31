import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { afterEach, beforeAll, describe, expect, it } from 'vitest';
import { adultConsent, app, newUser, type TestUser, grantNeeds } from './helpers';
import { prisma } from '../src/lib/prisma';
import { OPERATIONS } from '../src/openapi';
import { launch } from '../src/modules/together/launch';

const root = '/api/v1/together';
const mod = '/api/v1/moderation';
const DAY = 86400_000;
const why = 'Messages insistants après un refus clair.';
type M = TestUser & { pid: string };
type Res = { status: number; body: any };

async function join(alias: string): Promise<M> {
  const u = await newUser();
  const r = await u.put(root + '/me', { alias, interests: [], ...adultConsent });
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return { ...u, pid: r.body.id };
}
const setRole = (u: TestUser, role: 'MODERATOR' | 'USER') => prisma.user.update({ where: { id: u.userId }, data: { role } });
async function moderator() {
  const m = await newUser();
  await setRole(m, 'MODERATOR');
  return m;
}
const ok = async (p: PromiseLike<Res>) => {
  const r = await p;
  expect(r.status, JSON.stringify(r.body)).toBeLessThan(300);
  return r.body;
};
async function friends(a: M, b: M) {
  await ok(a.post(root + '/invitations', { profileId: b.pid }));
  const c = (await b.get(root)).body.connections.find((x: any) => x.profile.id === a.pid);
  await ok(b.post(`${root}/connections/${c.id}/accept`));
  return c.id as string;
}
async function report(from: M, about: M, reason = 'HARASSMENT') {
  await ok(from.post(root + '/reports', { profileId: about.pid, reason }));
  return (await prisma.togetherReport.findFirstOrThrow({ where: { reporterId: from.userId, reportedId: about.userId, status: 'OPEN' } })).id;
}
const measure = (userId: string, kind: 'RESTRICTION' | 'SUSPENSION' | 'EXCLUSION', moderatorId: string | null = null, reportId: string | null = null) =>
  prisma.togetherSanction.create({ data: { userId, kind, reason: 'HARASSMENT', moderatorId, reportId, endsAt: kind === 'EXCLUSION' ? null : new Date(Date.now() + 7 * DAY) } });

/** Un corps valide par route : un refus vient donc des droits, jamais d'une saisie incorrecte. */
const soon = () => new Date(Date.now() + 3 * DAY).toISOString();
const slots = (day = 4) => [0, 1].map((n) => ({ startAt: new Date(Date.now() + (day + n) * DAY).toISOString(), label: 'Centre' }));
const say = () => ({ clientId: randomUUID(), content: 'Bonjour' });
const bodies: Record<string, (w: World) => object> = {
  'PUT /together/me': () => ({ alias: 'Nouveau nom', interests: [], ...adultConsent }),
  'POST /together/invitations': (w) => ({ profileId: w.owner.pid }),
  'PUT /together/blocks': (w) => ({ profileId: w.owner.pid }),
  'POST /together/reports': (w) => ({ profileId: w.owner.pid, reason: 'SPAM' }),
  'POST /together/connections/{id}/messages': say,
  'POST /together/connections/{id}/read': (w) => ({ messageId: w.ids.messageId }),
  'POST /together/connections/{id}/messages/{messageId}/report': () => ({ reason: 'SPAM', shareMessage: true }),
  'POST /together/connections/{id}/outings': () => ({ clientId: randomUUID(), title: 'Cinéma', location: 'Centre', startAt: soon() }),
  'POST /together/connections/{id}/outings/{outingId}/decision': () => ({ decision: 'accept' }),
  'POST /together/groups': () => ({ clientId: randomUUID(), name: 'Autre groupe' }),
  'POST /together/groups/{id}/invitations': (w) => ({ profileId: w.member.pid }),
  'POST /together/groups/{id}/outings': () => ({ clientId: randomUUID(), title: 'Cinéma', location: 'Centre', startAt: soon() }),
  'PUT /together/groups/{id}/outings/{outingId}/rsvp': () => ({ decision: 'GOING' }),
  'PUT /together/notifications': () => ({ messages: true, groupMessages: true, invitations: true, outings: true, polls: true, showDetails: false, quietStart: null, quietEnd: null }),
  'PUT /together/groups/{id}/settings': () => ({ membersCanPropose: true }),
  'PUT /together/groups/{id}/preferences': () => ({ muted: true }),
  'POST /together/groups/{id}/messages': say,
  'POST /together/groups/{id}/read': (w) => ({ messageId: w.ids.groupMessageId }),
  'POST /together/groups/{id}/messages/{messageId}/report': () => ({ reason: 'SPAM', shareMessage: true }),
  'POST /together/groups/{id}/polls': () => ({ clientId: randomUUID(), kind: 'ACTIVITY', title: 'On fait quoi ?', multiple: false, options: [{ label: 'Cinéma' }, { label: 'Musée' }] }),
  'PUT /together/groups/{id}/polls/{pollId}/vote': (w) => ({ optionIds: [w.ids.optionId] }),
  'PUT /together/groups/{id}/outings/{outingId}/place': () => ({ placeId: null }),
  'POST /together/groups/{id}/outings/{outingId}/tasks': () => ({ clientId: randomUUID(), label: 'Réserver' }),
  'PUT /together/groups/{id}/outings/{outingId}/tasks/{taskId}': () => ({ action: 'claim' }),
  'PUT /together/groups/{id}/outings/{outingId}/ride': () => ({ kind: 'OFFER', seats: 1, location: 'Gare' }),
  'PUT /together/groups/{id}/outings/{outingId}/rides/{rideId}/requests/{requestId}': () => ({ accept: true }),
  'POST /together/groups/{id}/meets/preview': () => ({ title: 'Cinéma', options: slots() }),
  'POST /together/groups/{id}/meets': () => ({ clientId: randomUUID(), title: 'Cinéma', options: slots() }),
  'POST /together/groups/{id}/consults': () => ({ clientId: randomUUID(), title: 'Cinéma', fromDay: soon().slice(0, 10), toDay: soon().slice(0, 10), durationMin: 60 }),
  'PUT /together/groups/{id}/consults/{consultId}/answer': () => ({ ranges: [{ date: soon().slice(0, 10), from: '19:00', to: '22:00' }] }),
  'PUT /together/groups/{id}/consults/{consultId}/guests': (w) => ({ optionalIds: [w.ids.memberId] }),
  'POST /together/groups/{id}/consults/{consultId}/confirm': () => ({ startAt: soon(), yes: 0, label: 'Centre' }),
  'POST /together/groups/{id}/meets/{meetId}/options': () => slots(9)[0],
  'PUT /together/groups/{id}/meets/{meetId}/answer': (w) => ({ choices: [{ optionId: w.ids.meetOptionId, ok: true }] }),
  'PUT /together/groups/{id}/meets/{meetId}/meeting-point': () => ({ text: 'Devant la gare' }),
  'POST /together/groups/{id}/meets/{meetId}/choose': (w) => ({ optionId: w.ids.meetOptionId, withoutAnswers: true }),
  'POST /together/groups/{id}/meets/{meetId}/feasibility': () => ({}),
  'POST /together/groups/{id}/meets/{meetId}/alternatives': (w) => ({ optionId: w.ids.meetOptionId }),
  'POST /together/help/asks/preview': (w) => ({ needId: w.ids.needId, connectionId: w.ids.connectionId }),
  'POST /together/help/asks': (w) => ({ needId: w.ids.needId, connectionId: w.ids.connectionId }),
  'POST /together/help/asks/{id}/decision': () => ({ accept: true }),
  'POST /together/help/received/{id}/answer': () => ({ answer: 'ACCEPT' }),
  'PUT /together/groups/{id}/members/{memberId}/role': () => ({ role: 'READER' }),
  'POST /together/groups/{id}/outings/{outingId}/costs/changes': () => ({ change: { op: 'start', memberIds: [] } }),
  'POST /together/groups/{id}/outings/{outingId}/costs/preview': () => ({ expense: { kind: 'planned', label: 'Billets', cents: 1000, currency: 'EUR', mode: 'equal', shares: [{ personId: randomUUID() }] } }),
  'PUT /together/groups/{id}/outings/{outingId}/costs/private': () => ({ capCents: 2000, items: [] }),
  'PUT /together/groups/{id}/outings/{outingId}': () => ({ title: 'Titre changé' }),
  'POST /together/groups/{id}/links': () => ({ hours: 1 }),
  'POST /together/links/preview': () => ({ code: 'AAAA-AAAA-AAAA' }),
  'POST /together/links/join': () => ({ code: 'AAAA-AAAA-AAAA', accept: true }),
  'PUT /together/groups/{id}/sharing': () => ({ items: [], acceptSharing: true }),
  'POST /together/sanctions/{id}/appeal': () => ({ message: 'Je demande un réexamen.' }),
  'POST /moderation/sanctions/{id}/lift': () => ({ reason: 'La situation est réglée.' }),
  'POST /moderation/appeals/{id}/decision': () => ({ decision: 'uphold', reply: 'La mesure est maintenue.' }),
  'POST /moderation/together/{id}/decision': () => ({ decision: 'warn', explanation: why }),
  'POST /moderation/contributions/{id}/decision': () => ({ decision: 'approve' }),
  'POST /moderation/reports/{id}/decision': () => ({ decision: 'resolve' }),
  'POST /moderation/obstacles/{id}/decision': () => ({ decision: 'approve' }),
  'POST /moderation/texts/{id}/decision': () => ({ decision: 'approve', version: '0123456789abcdef' }),
};

const operations = Object.entries(OPERATIONS)
  .filter(([op]) => /^\w+ \/api\/v1\/(together|moderation)(\/|$)/.test(op))
  .map(([op, def]) => ({ key: op.replace('/api/v1', ''), hasBody: Boolean(def.body) }));
const social = operations.filter((o) => o.key.includes(' /together'));
const modOps = operations.filter((o) => o.key.includes(' /moderation'));

interface World { owner: M; member: M; invited: M; outsider: M; blocked: M; suspended: M; excluded: M; ids: Record<string, string> }
let w: World;

function urlOf(key: string) {
  const [method, path] = key.split(' ');
  const i = w.ids;
  const filled = path
    .replace(/(help\/(?:asks|received))\/\{id\}/, `$1/${i.askId}`)
    .replace('/together/connections/{id}', `/together/connections/${i.connectionId}`).replace('/together/groups/{id}', `/together/groups/${i.groupId}`)
    .replace('/together/blocks/{id}', `/together/blocks/${i.blockId}`).replace('/together/sanctions/{id}', `/together/sanctions/${i.sanctionId}`)
    .replace('{messageId}', path.includes('/groups/') ? i.groupMessageId : i.messageId)
    .replace('{outingId}', path.includes('/groups/') ? i.groupOutingId : i.outingId)
    .replace(/\{(\w+)\}/g, (_m, name: string) => i[name] ?? randomUUID());
  return { method: method.toLowerCase() as 'get' | 'post' | 'put' | 'delete', url: '/api/v1' + filled };
}
async function call(u: TestUser | null, key: string) {
  const { method, url } = urlOf(key);
  const req = request(app)[method](url);
  if (u) req.set('authorization', `Bearer ${u.token}`);
  return req.send(bodies[key]?.(w) ?? {});
}
/** Tout ce que contient le groupe et la relation : rien ne doit bouger après un refus. */
const footprint = async () => JSON.stringify(await Promise.all([
  prisma.togetherConnection.findUnique({ where: { id: w.ids.connectionId }, include: { messages: true, outings: true } }),
  prisma.togetherGroup.findUnique({ where: { id: w.ids.groupId }, include: {
    members: { orderBy: { id: 'asc' }, include: { shares: true } }, consults: { include: { answers: { orderBy: { memberId: 'asc' } } } }, polls: { include: { options: { orderBy: { position: 'asc' }, include: { votes: true } } } },
    outings: { include: { ledger: true, costPrivates: true, rsvps: true, tasks: true, rides: { include: { requests: true } } } },
    meets: { include: { options: { orderBy: { position: 'asc' }, include: { choices: true } }, answers: true } }, links: true,
  } }),
  prisma.togetherGroupMessage.findMany({ where: { groupId: w.ids.groupId } }),
  prisma.helpNeed.findUnique({ where: { id: w.ids.needId }, include: { asks: true, days: true } }),
]));

beforeAll(async () => {
  const [owner, member, invited, outsider, blocked, suspended, excluded] = [
    await join('Proprio'), await join('Membre'), await join('Invitee'), await join('Dehors'), await join('Bloquee'), await join('Suspendue'), await join('Exclue')];
  const connectionId = await friends(owner, member);
  for (const p of [invited, blocked, suspended, excluded]) await friends(owner, p);
  const groupId = (await ok(owner.post(root + '/groups', { clientId: randomUUID(), name: 'Groupe protégé' }))).id;
  for (const p of [member, invited, blocked, suspended, excluded]) await ok(owner.post(`${root}/groups/${groupId}/invitations`, { profileId: p.pid }));
  for (const p of [member, blocked, suspended, excluded]) await ok(p.post(`${root}/groups/${groupId}/accept`));
  const g = `${root}/groups/${groupId}`;
  const c = `${root}/connections/${connectionId}`;
  const messageId = (await ok(owner.post(c + '/messages', say()))).id;
  const outingId = (await ok(owner.post(c + '/outings', { clientId: randomUUID(), title: 'Café', location: 'Centre', startAt: soon() }))).id;
  const groupMessageId = (await ok(owner.post(g + '/messages', say()))).id;
  const pollId = (await ok(owner.post(g + '/polls', bodies['POST /together/groups/{id}/polls'](null!)))).id;
  const groupOutingId = (await ok(owner.post(g + '/outings', { clientId: randomUUID(), title: 'Musée', location: 'Centre', startAt: soon() }))).id;
  const taskId = (await ok(owner.post(`${g}/outings/${groupOutingId}/tasks`, { clientId: randomUUID(), label: 'Réserver' }))).id;
  await ok(owner.put(`${g}/outings/${groupOutingId}/ride`, { kind: 'OFFER', seats: 2, location: 'Gare', note: 'Rampe disponible' }));
  const { id: rideId } = await prisma.togetherRide.findFirstOrThrow({ where: { outingId: groupOutingId } });
  await ok(member.post(`${g}/outings/${groupOutingId}/rides/${rideId}/request`));
  const meetId = (await ok(owner.post(g + '/meets', { clientId: randomUUID(), title: 'Cinéma', options: slots() }))).id;
  const { id: meetOptionId } = await prisma.togetherMeetOption.findFirstOrThrow({ where: { meetId, position: 0 } });
  const consultId = (await ok(owner.post(g + '/consults', bodies['POST /together/groups/{id}/consults'](null!)))).id;
  await ok(owner.put(`${g}/consults/${consultId}/answer`, bodies['PUT /together/groups/{id}/consults/{consultId}/answer'](null!)));
  await grantNeeds(owner);
  const needId = (await ok(owner.post('/api/v1/life/help', { clientId: randomUUID(), mode: 'ASKED', title: 'Aide au coucher', startsOn: soon().slice(0, 10), windowStart: '18:00', windowEnd: '19:00', durationMinutes: 60 }))).id;
  const askId = (await ok(owner.post(root + '/help/asks', { needId, connectionId }))).id;
  const linkId = (await ok(owner.post(g + '/links', { hours: 1 }))).id;
  const { id: requestId } = await prisma.togetherRideRequest.findFirstOrThrow({ where: { rideId } });
  const { id: optionId } = await prisma.togetherPollOption.findFirstOrThrow({ where: { pollId } });
  const { id: memberId } = await prisma.togetherGroupMember.findFirstOrThrow({ where: { groupId, profileId: member.pid } });
  await ok(owner.put(root + '/blocks', { profileId: blocked.pid }));
  const { id: blockId } = await prisma.togetherBlock.findFirstOrThrow({ where: { blockerId: owner.userId } });
  const { id: sanctionId } = await measure(suspended.userId, 'SUSPENSION');
  await measure(excluded.userId, 'EXCLUSION');
  w = { owner, member, invited, outsider, blocked, suspended, excluded,
    ids: { connectionId, groupId, messageId, outingId, groupMessageId, pollId, groupOutingId, taskId, rideId, requestId, optionId, memberId, blockId, sanctionId, meetId, meetOptionId, linkId, needId, askId, consultId } };
});
afterEach(() => { launch.enabled = true; launch.needsTeam = false; });

describe('Vague 8 — toutes les routes sociales et de modération', () => {
  it('la matrice couvre chaque route documentée, avec un corps valide', () => {
    expect(social.length).toBeGreaterThan(50);
    expect(modOps.length).toBeGreaterThan(20);
    expect(operations.filter((o) => o.hasBody && !bodies[o.key]).map((o) => o.key)).toEqual([]);
  });

  it('anonyme : 401 partout', async () => {
    for (const { key } of operations) expect([key, (await call(null, key)).status]).toEqual([key, 401]);
  });

  it('membre sans rôle : aucune route de modération', async () => {
    for (const { key } of modOps) {
      const r = await call(w.member, key);
      expect([key, r.status, r.body.error?.code]).toEqual([key, 403, 'forbidden']);
    }
  });

  it('personne extérieure ou bloquée : 404 sur toute ressource d’autrui, rien ne change', async () => {
    const before = await footprint();
    for (const u of [w.outsider, w.blocked]) {
      for (const { key } of social.filter((o) => o.key.includes('{'))) expect([key, (await call(u, key)).status]).toEqual([key, 404]);
    }
    expect(await footprint()).toBe(before);
  });

  it('invitation non acceptée : aperçu minimal seulement', async () => {
    const before = await footprint();
    for (const { key } of social.filter((o) => o.key.includes('/groups/{id}') && !/^(GET|DELETE) \/together\/groups\/\{id\}(\/membership)?$|\/accept$/.test(o.key))) {
      expect([key, (await call(w.invited, key)).status]).toEqual([key, 404]);
    }
    const preview = (await w.invited.get(`${root}/groups/${w.ids.groupId}`)).body;
    expect([preview.state, preview.members, preview.outings]).toEqual(['INVITED', [], []]);
    expect(await footprint()).toBe(before);
  });

  it('suspendu ou exclu : seulement comprendre, contester, suivre ses signalements et effacer', async () => {
    const open = /^(GET \/together(\/rules|\/sanctions|\/reports)?|POST \/together\/sanctions\/\{id\}\/(acknowledge|appeal)|DELETE \/together\/(me|blocks\/\{id\}))$/;
    for (const [u, code] of [[w.suspended, 'together_suspended'], [w.excluded, 'together_excluded']] as const) {
      for (const { key } of social.filter((o) => !open.test(o.key))) {
        const r = await call(u, key);
        expect([key, r.status, r.body.error?.code]).toEqual([key, 403, code]);
      }
      for (const path of ['', '/rules', '/sanctions', '/reports']) expect((await u.get(root + path)).status).toBe(200);
    }
  });

  it('un membre ordinaire n’a pas les droits du propriétaire', async () => {
    const before = await footprint();
    for (const key of ['DELETE /together/groups/{id}', 'DELETE /together/groups/{id}/members/{memberId}', 'POST /together/groups/{id}/invitations', 'PUT /together/groups/{id}/settings',
      'POST /together/groups/{id}/outings', 'POST /together/groups/{id}/outings/{outingId}/cancel', 'PUT /together/groups/{id}/outings/{outingId}/place', 'POST /together/groups/{id}/polls/{pollId}/close',
      'DELETE /together/groups/{id}/polls/{pollId}', 'DELETE /together/groups/{id}/messages/{messageId}', 'DELETE /together/groups/{id}/outings/{outingId}/tasks/{taskId}',
      'PUT /together/groups/{id}/outings/{outingId}/rides/{rideId}/requests/{requestId}',
      'POST /together/groups/{id}/consults', 'PUT /together/groups/{id}/consults/{consultId}/guests', 'POST /together/groups/{id}/consults/{consultId}/confirm', 'POST /together/groups/{id}/consults/{consultId}/cancel', 'DELETE /together/groups/{id}/consults/{consultId}',
      'POST /together/groups/{id}/meets', 'POST /together/groups/{id}/meets/preview', 'POST /together/groups/{id}/meets/{meetId}/choose', 'POST /together/groups/{id}/meets/{meetId}/cancel', 'DELETE /together/groups/{id}/meets/{meetId}',
      'PUT /together/groups/{id}/members/{memberId}/role', 'PUT /together/groups/{id}/outings/{outingId}', 'GET /together/groups/{id}/links', 'POST /together/groups/{id}/links', 'DELETE /together/groups/{id}/links/{linkId}']) {
      expect([key, (await call(w.member, key)).status]).toEqual([key, 404]);
    }
    expect(await footprint()).toBe(before);
  });

  it('modérateur : dossier inconnu = 404, et aucun accès aux conversations ni aux groupes', async () => {
    const m = await moderator();
    for (const { key } of modOps.filter((o) => o.key.includes('{') && !o.key.startsWith('DELETE'))) expect([key, (await call(m, key)).status]).toEqual([key, 404]);
    await m.put(root + '/me', { alias: 'Moderation', interests: [], ...adultConsent });
    for (const { key } of social.filter((o) => o.key.includes('{'))) expect([key, (await call(m, key)).status]).toEqual([key, 404]);
  });
});

/** Un dossier ouvert dans chaque file, créé par `author`. */
async function cases(author: TestUser) {
  const place = await prisma.place.findFirstOrThrow({ select: { id: true } });
  const contribution = await prisma.contribution.create({ data: { placeId: place.id, userId: author.userId, key: 'ELEVATOR', value: 'yes' } });
  const placeReport = await prisma.report.create({ data: { placeId: place.id, userId: author.userId, type: 'OTHER', description: 'Texte du signalement' } });
  const obstacle = await prisma.obstacleReport.create({ data: { userId: author.userId, kind: 'OTHER', lat: 48.8, lon: 2.3, expiresAt: new Date(Date.now() + DAY) } });
  const review = await prisma.review.create({ data: { placeId: place.id, userId: author.userId, rating: 4, comment: 'Accueil agréable' } });
  return { contributions: contribution.id, reports: placeReport.id, obstacles: obstacle.id, texts: review.id };
}
const DECIDE: Record<string, object> = { contributions: { decision: 'reject' }, reports: { decision: 'resolve' }, obstacles: { decision: 'reject' } };
async function decide(m: TestUser, queue: string, id: string) {
  if (queue !== 'texts') return m.post(`${mod}/${queue}/${id}/decision`, DECIDE[queue]);
  const item = (await m.get(mod + '/texts')).body.items.find((x: any) => x.id === id);
  return m.post(`${mod}/texts/${id}/decision`, { decision: 'approve', version: item?.version ?? '0123456789abcdef' });
}

describe('Vague 8 — conflits d’intérêts', () => {
  it('ses propres contributions, signalements, obstacles et textes : ni visibles dans la file, ni traitables', async () => {
    const [m, other] = [await moderator(), await moderator()];
    for (const [queue, id] of Object.entries(await cases(m))) {
      const list = (u: TestUser) => u.get(`${mod}/${queue}`).then((r) => r.body.items.map((x: any) => x.id));
      expect([queue, (await list(m)).includes(id)]).toEqual([queue, false]);
      expect([queue, (await list(other)).includes(id)]).toEqual([queue, true]);
      for (const r of [await m.post(`${mod}/${queue}/${id}/claim`), await decide(m, queue, id)]) expect([queue, r.status, r.body.error?.code]).toEqual([queue, 403, 'self_moderation']);
    }
  });

  it('auteur du signalement ou personne visée : dossier, prise en charge, décision, réexamen et levée refusés', async () => {
    const [a, b, author] = [await join('Auteur conflit'), await join('Visee conflit'), await moderator()];
    const id = await report(a, b);
    for (const u of [a, b]) await setRole(u, 'MODERATOR');
    for (const u of [a, b]) {
      for (const r of [await u.get(`${mod}/together/${id}`), await u.post(`${mod}/together/${id}/claim`), await u.post(`${mod}/together/${id}/decision`, { decision: 'warn', explanation: why })]) {
        expect([r.status, r.body.error?.code]).toEqual([403, 'self_moderation']);
      }
    }
    await ok(author.post(`${mod}/together/${id}/decision`, { decision: 'restrict', days: 7, explanation: why }));
    const s = await prisma.togetherSanction.findUniqueOrThrow({ where: { reportId: id } });
    await ok(b.post(`${root}/sanctions/${s.id}/appeal`, { message: 'Je demande un réexamen.' }));
    const appeal = await prisma.togetherAppeal.findUniqueOrThrow({ where: { sanctionId: s.id } });
    for (const u of [a, b]) {
      expect((await u.get(mod + '/appeals')).body.items.map((x: any) => x.id)).not.toContain(appeal.id);
      for (const r of [await u.post(`${mod}/appeals/${appeal.id}/claim`), await u.post(`${mod}/appeals/${appeal.id}/decision`, { decision: 'overturn', reply: 'Mesure annulée.' }),
        await u.post(`${mod}/sanctions/${s.id}/lift`, { reason: 'La situation est réglée.' })]) expect([r.status, r.body.error?.code]).toEqual([403, 'self_moderation']);
    }
    // L'auteur de la mesure ne réexamine pas sa propre décision quand une autre personne peut le faire.
    const second = await moderator();
    for (const r of [await author.post(`${mod}/appeals/${appeal.id}/claim`), await author.post(`${mod}/appeals/${appeal.id}/decision`, { decision: 'uphold', reply: 'Je maintiens la mesure.' })]) {
      expect([r.status, r.body.error?.code]).toEqual([403, 'same_moderator']);
    }
    await ok(second.post(`${mod}/appeals/${appeal.id}/decision`, { decision: 'overturn', reply: 'Mesure annulée après relecture.' }));
  });
});

describe('Vague 8 — décisions simultanées', () => {
  const statuses = async (calls: PromiseLike<Res>[]) => (await Promise.all(calls)).map((r) => r.status).sort();

  it('signalement, réexamen et levée : une seule décision passe', async () => {
    const [a, b, m1, m2, m3] = [await join('Course A'), await join('Course B'), await moderator(), await moderator(), await moderator()];
    const id = await report(a, b);
    const team = [m1, m2, m3];
    expect(await statuses(team.map((m) => m.post(`${mod}/together/${id}/decision`, { decision: 'restrict', days: 7, explanation: why })))).toEqual([204, 409, 409]);
    const s = await prisma.togetherSanction.findUniqueOrThrow({ where: { reportId: id } });
    expect(await prisma.togetherSanction.count({ where: { userId: b.userId } })).toBe(1);
    expect(await statuses([b.post(`${root}/sanctions/${s.id}/appeal`, { message: 'Premier message.' }), b.post(`${root}/sanctions/${s.id}/appeal`, { message: 'Second message.' })])).toEqual([204, 409]);
    const appeal = await prisma.togetherAppeal.findUniqueOrThrow({ where: { sanctionId: s.id } });
    const others = team.filter((m) => m.userId !== s.moderatorId);
    // Avis opposés envoyés en même temps, et une levée pendant le réexamen.
    expect(await statuses([
      others[0].post(`${mod}/appeals/${appeal.id}/decision`, { decision: 'uphold', reply: 'La mesure est maintenue.' }),
      others[1].post(`${mod}/appeals/${appeal.id}/decision`, { decision: 'overturn', reply: 'La mesure est annulée.' }),
    ])).toEqual([204, 409]);
    const s2 = await measure(b.userId, 'SUSPENSION', m1.userId);
    expect(await statuses(team.map((m) => m.post(`${mod}/sanctions/${s2.id}/lift`, { reason: 'La situation est réglée.' })))).toEqual([204, 409, 409]);
  });

  it('files de lieux : une seule prise en charge et une seule décision', async () => {
    const [u, m1, m2] = [await newUser(), await moderator(), await moderator()];
    for (const [queue, id] of Object.entries(await cases(u))) {
      const claims = await Promise.all([m1, m2].map((m) => m.post(`${mod}/${queue}/${id}/claim`)));
      expect([queue, claims.map((r) => r.status).sort()]).toEqual([queue, [200, 409]]);
      const [holder, other] = claims[0].status === 200 ? [m1, m2] : [m2, m1];
      const refused = await decide(other, queue, id);
      expect([queue, refused.status, refused.body.error?.code]).toEqual([queue, 409, 'report_claimed']);
      // Reprendre sa prise en charge ne la prolonge pas ; la libérer pour autrui est sans effet.
      const first = claims.find((r) => r.status === 200)!.body.claim;
      expect((await holder.post(`${mod}/${queue}/${id}/claim`)).body.claim).toEqual(first);
      await ok(other.del(`${mod}/${queue}/${id}/claim`));
      const item = async (m: TestUser) => (await m.get(`${mod}/${queue}`)).body.items.find((x: any) => x.id === id);
      expect([(await item(holder)).claim.mine, (await item(other)).claim.mine]).toEqual([true, false]);
      expect(JSON.stringify(await item(other))).not.toContain(holder.userId);
      await ok(holder.del(`${mod}/${queue}/${id}/claim`));
      expect([queue, await statuses([decide(m1, queue, id), decide(m2, queue, id)])]).toEqual([queue, queue === 'texts' ? [204, 409] : [200, 409]]);
      expect((await m1.post(`${mod}/${queue}/${id}/claim`)).body.error.code).toBe('already_moderated');
      expect(await prisma.moderationClaim.count({ where: { targetId: id } })).toBe(0);
    }
  });

  it('réexamen : prise en charge respectée, elle tombe après 30 minutes ou si le rôle est retiré', async () => {
    const [b, m1, m2] = [await join('Reexamen pris'), await moderator(), await moderator()];
    const s = await measure(b.userId, 'RESTRICTION');
    await ok(b.post(`${root}/sanctions/${s.id}/appeal`, { message: 'Je demande un réexamen.' }));
    const { id } = await prisma.togetherAppeal.findUniqueOrThrow({ where: { sanctionId: s.id } });
    const answer = (m: TestUser) => m.post(`${mod}/appeals/${id}/decision`, { decision: 'uphold', reply: 'La mesure est maintenue.' });
    await ok(m1.post(`${mod}/appeals/${id}/claim`));
    expect((await m1.get(mod + '/overview')).body.appeals.claimedByMe).toBe(1);
    expect((await answer(m2)).body.error.code).toBe('report_claimed');
    await prisma.moderationClaim.update({ where: { queue_targetId: { queue: 'APPEAL', targetId: id } }, data: { claimedAt: new Date(Date.now() - 31 * 60_000) } });
    await ok(m2.post(`${mod}/appeals/${id}/claim`));
    expect((await answer(m1)).status).toBe(409);
    await setRole(m2, 'USER');
    await ok(answer(m1));
  });

  it('rôle retiré pendant qu’une décision s’écrit : elle est refusée', async () => {
    const [a, b, m] = [await join('Role A'), await join('Role B'), await moderator()];
    const id = await report(a, b);
    await ok(m.post(`${mod}/together/${id}/claim`));
    let begun!: () => void;
    const started = new Promise<void>((r) => { begun = r; });
    // Retrait en cours, pas encore validé : le contrôle d'entrée voit encore l'ancien rôle.
    const withdrawal = prisma.$transaction(async (tx) => {
      await tx.user.update({ where: { id: m.userId }, data: { role: 'USER' } });
      begun();
      await new Promise((r) => setTimeout(r, 400));
    });
    await started;
    const r = await m.post(`${mod}/together/${id}/decision`, { decision: 'warn', explanation: why });
    await withdrawal;
    expect([r.status, r.body.error?.code]).toEqual([403, 'forbidden']);
    expect(await prisma.togetherSanction.count({ where: { userId: b.userId } })).toBe(0);
    await ok((await moderator()).post(`${mod}/together/${id}/decision`, { decision: 'reject' }));
  });

  it('exclusion et modification du profil au même instant : aucun profil ne survit', async () => {
    for (let i = 0; i < 4; i++) {
      const [a, b, m] = [await join('Exclusion A'), await join('Exclusion B'), await moderator()];
      const id = await report(a, b);
      await Promise.all([m.post(`${mod}/together/${id}/decision`, { decision: 'remove', explanation: why }), b.put(root + '/me', { alias: 'Encore moi', interests: [], ...adultConsent })]);
      expect(await prisma.togetherSanction.count({ where: { userId: b.userId, kind: 'EXCLUSION' } })).toBe(1);
      expect(await prisma.togetherProfile.count({ where: { userId: b.userId } })).toBe(0);
    }
  });

  it('aucune sanction automatique, même après plusieurs signalements ; toute mesure est expliquée', async () => {
    const [b, m] = [await join('Tres signale'), await moderator()];
    let id = '';
    for (let i = 0; i < 5; i++) id = await report(await join(`Signaleur ${'abcde'[i]}`), b, 'MINOR_SAFETY');
    expect(await prisma.togetherSanction.count({ where: { userId: b.userId } })).toBe(0);
    expect((await b.get(root + '/groups')).status).toBe(200);
    for (const body of [{ decision: 'warn' }, { decision: 'restrict', days: 3 }, { decision: 'suspend', days: 3 }, { decision: 'remove' }, { decision: 'warn', explanation: '   ' }]) {
      expect([body, (await m.post(`${mod}/together/${id}/decision`, body)).status]).toEqual([body, 400]);
    }
  });
});

describe('Vague 8 — après un blocage', () => {
  it('messages, groupe commun, trajets, partages, invitations et activité sont révoqués des deux côtés', async () => {
    const [o, a, b] = [await join('Organise'), await join('Bloqueuse'), await join('Bloquante')];
    await friends(o, a); await friends(o, b);
    const c = await friends(a, b);
    const g = (await ok(o.post(root + '/groups', { clientId: randomUUID(), name: 'Commun' }))).id;
    for (const p of [a, b]) { await ok(o.post(`${root}/groups/${g}/invitations`, { profileId: p.pid })); await ok(p.post(`${root}/groups/${g}/accept`)); }
    const own = (await ok(a.post(root + '/groups', { clientId: randomUUID(), name: 'À moi' }))).id;
    await ok(a.post(`${root}/groups/${own}/invitations`, { profileId: b.pid }));
    const outing = (await ok(o.post(`${root}/groups/${g}/outings`, { clientId: randomUUID(), title: 'Parc', location: 'Centre', startAt: soon() }))).id;
    await ok(a.put(`${root}/groups/${g}/outings/${outing}/ride`, { kind: 'OFFER', seats: 2, location: 'Gare', note: 'Adresse privée' }));
    const ride = await prisma.togetherRide.findFirstOrThrow({ where: { outingId: outing } });
    await ok(b.post(`${root}/groups/${g}/outings/${outing}/rides/${ride.id}/request`));
    await ok(a.put(`${root}/groups/${g}/sharing`, { items: [{ key: 'ABOUT', content: 'Partage à retirer' }], acceptSharing: true }));
    await ok(b.post(`${root}/connections/${c}/messages`, say()));

    await ok(a.put(root + '/blocks', { profileId: b.pid }));
    for (const u of [a, b]) {
      expect((await u.get(`${root}/connections/${c}/thread`)).status).toBe(404);
      expect((await u.post(`${root}/connections/${c}/messages`, say())).status).toBe(404);
      expect((await u.post(root + '/invitations', { profileId: u === a ? b.pid : a.pid })).status).toBe(404);
      expect((await u.get(root + '/activity')).body.items.filter((i: any) => ['MESSAGE', 'CONTACT_INVITE', 'GROUP_INVITE', 'RIDE_REQUEST'].includes(i.kind))).toEqual([]);
      expect((await u.get(root + '/invitations')).body).toEqual({ received: { contacts: [], groups: [] }, sent: { contacts: [], groups: [] } });
      expect((await u.get(root + '/visibility')).body.contacts).toEqual(['Organise']);
    }
    // Règle existante : la personne qui bloque quitte le groupe commun ; ses trajets et partages partent avec elle.
    expect((await a.get(`${root}/groups/${g}`)).status).toBe(404);
    const seen = JSON.stringify([(await b.get(`${root}/groups/${g}`)).body, (await b.get(`${root}/groups/${g}/outings/${outing}`)).body, (await b.get(`${root}/groups/${g}/summary`)).body, (await b.get('/api/v1/me/export')).body.togetherGroups]);
    for (const secret of ['Bloqueuse', 'Adresse privée', 'Partage à retirer', a.pid]) expect(seen).not.toContain(secret);
    expect((await b.get(`${root}/groups/${own}`)).status).toBe(404);
    expect(await prisma.togetherRideRequest.count({ where: { rideId: ride.id } })).toBe(0);
  });
});

describe('Vague 8 — interrupteur de lancement', () => {
  it('fermé : message clair, se protéger, exporter et effacer restent possibles, le reste d’UNLIMITED fonctionne', async () => {
    const [a, b] = [await join('Fermee A'), await join('Fermee B')];
    const c = await friends(a, b);
    launch.enabled = false;
    const open = /^(GET \/together(\/rules|\/sanctions|\/reports)?|POST \/together\/(sanctions\/\{id\}\/(acknowledge|appeal)|reports)|PUT \/together\/blocks|DELETE .*)$/;
    for (const { key } of social.filter((o) => !open.test(o.key))) {
      const r = await call(w.member, key);
      expect([key, r.status, r.body.error?.code]).toEqual([key, 403, 'together_closed']);
    }
    const d = (await a.get(root)).body;
    expect([d.closed, d.connections.length]).toEqual([true, 1]);
    expect((await a.get('/api/v1/home')).status).toBe(200);
    expect((await a.get('/api/v1/me/export')).body.togetherThreads).toHaveLength(1);
    await ok(a.post(root + '/reports', { profileId: b.pid, reason: 'SPAM' }));
    await ok(a.put(root + '/blocks', { profileId: b.pid }));
    await ok(b.del(root + '/me'));
    expect(await prisma.togetherConnection.count({ where: { id: c } })).toBe(0);
    launch.enabled = true;
    expect((await a.get(root)).body.closed).toBeUndefined();
  });

  it('en production : il faut aussi deux comptes modérateurs, relus à chaque demande', async () => {
    const u = await join('Equipe');
    // Les autres fichiers de test ont pu laisser des modérateurs : on compte à partir de zéro, puis on les rétablit.
    const before = (await prisma.user.findMany({ where: { role: 'MODERATOR' }, select: { id: true } })).map((x) => x.id);
    await prisma.user.updateMany({ where: { role: 'MODERATOR' }, data: { role: 'USER' } });
    try {
      launch.needsTeam = true;
      const code = async () => { const r = await u.get(root + '/groups'); return r.body.error?.code ?? r.status; };
      expect(await code()).toBe('together_closed');
      const m1 = await moderator();
      expect(await code()).toBe('together_closed');
      expect((await m1.get(mod + '/overview')).body.launch).toEqual({ enabled: true, needsTeam: true, open: false });
      const m2 = await moderator();
      expect(await code()).toBe(200);
      expect((await m1.get(mod + '/overview')).body.launch.open).toBe(true);
      launch.enabled = false;
      expect(await code()).toBe('together_closed');
      launch.enabled = true;
      await setRole(m2, 'USER');
      expect(await code()).toBe('together_closed');
    } finally {
      await prisma.user.updateMany({ where: { id: { in: before } }, data: { role: 'MODERATOR' } });
    }
  });
});
