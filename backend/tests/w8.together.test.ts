import { randomUUID } from 'node:crypto';
import { beforeAll, describe, expect, it } from 'vitest';
import { adultConsent, needsConsent, newUser, type TestUser } from './helpers';
import { prisma } from '../src/lib/prisma';

const root = '/api/v1/together';
const mod = '/api/v1/moderation';
const DAY = 86400_000;
type M = TestUser & { pid: string };
const soon = (days = 3) => new Date(Date.now() + days * DAY).toISOString();
async function join(alias: string, extra: object = {}): Promise<M> {
  const u = await newUser();
  const r = await u.put(root + '/me', { alias, interests: [], ...adultConsent, ...extra });
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return { ...u, pid: r.body.id };
}
const ok = async (p: PromiseLike<{ status: number; body: any }>) => {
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
async function group(owner: M, ...members: M[]) {
  const id = (await ok(owner.post(root + '/groups', { clientId: randomUUID(), name: 'Sorties' }))).id as string;
  for (const m of members) {
    await ok(owner.post(`${root}/groups/${id}/invitations`, { profileId: m.pid }));
    await ok(m.post(`${root}/groups/${id}/accept`));
  }
  return id;
}
async function moderator() {
  const m = await newUser();
  await prisma.user.update({ where: { id: m.userId }, data: { role: 'MODERATOR' } });
  return m;
}

describe('Invitations en attente', () => {
  it('reçues et envoyées, contacts et groupes ; accepter, refuser et annuler les font disparaître', async () => {
    const [a, b, c] = [await join('Lina'), await join('Marc'), await join('Nour')];
    await friends(a, b);
    await ok(a.post(root + '/invitations', { profileId: c.pid }));
    const g = await group(a);
    await ok(a.post(`${root}/groups/${g}/invitations`, { profileId: b.pid }));
    const sent = (await a.get(root + '/invitations')).body;
    expect(sent.received).toEqual({ contacts: [], groups: [] });
    expect(sent.sent.contacts.map((x: any) => x.profile.alias)).toEqual(['Nour']);
    expect(sent.sent.groups).toMatchObject([{ id: g, name: 'Sorties', profile: { alias: 'Marc' } }]);
    const forB = (await b.get(root + '/invitations')).body.received;
    expect(forB.groups).toMatchObject([{ id: g, name: 'Sorties', owner: { alias: 'Lina' } }]);
    expect(JSON.stringify([sent, forB])).not.toMatch(new RegExp([a, b, c].map((u) => u.userId).join('|')));
    // Annuler son envoi, refuser une invitation reçue.
    await ok(a.del(`${root}/groups/${g}/members/${sent.sent.groups[0].memberId}`));
    expect((await b.get(root + '/invitations')).body.received.groups).toEqual([]);
    expect((await b.get(root + '/activity')).body.items).toEqual([]);
    const forC = (await c.get(root + '/invitations')).body.received.contacts;
    await ok(c.del(`${root}/connections/${forC[0].id}`));
    expect((await a.get(root + '/invitations')).body.sent.contacts).toEqual([]);
    expect((await (await newUser()).get(root + '/invitations')).status).toBe(403);
  });
});

describe('Qui voit quoi', () => {
  it('montre exactement ce que les autres reçoivent, et rien de privé', async () => {
    const [a, b] = [await join('Lina', { interests: ['cinema'], discoverable: true }), await join('Marc')];
    await a.patch('/api/v1/me/profile', { ...needsConsent, city: 'Bordeaux', sensitive: { accessNeeds: ['step_free_entrance'] } });
    await friends(a, b);
    const g = await group(a, b);
    await ok(a.put(`${root}/groups/${g}/sharing`, { items: [{ key: 'ABOUT', content: 'J’aime les matinées' }], acceptSharing: true }));
    const v = (await a.get(root + '/visibility')).body;
    // L'aperçu est identique à ce que lit un contact.
    expect(v.preview).toEqual((await b.get(root)).body.connections[0].profile);
    expect(v).toMatchObject({
      directory: { chosen: true, listed: true }, contacts: ['Marc'], pending: 0,
      groups: [{ id: g, memberCount: 2, showRsvp: false, shared: [{ key: 'ABOUT', content: 'J’aime les matinées' }] }], placeReviews: { count: 0 },
    });
    expect(JSON.stringify(v)).not.toMatch(/Bordeaux|step_free|@test/);
    await ok(a.put(root + '/me', { alias: 'Lina', interests: ['cinema'], discoverable: false, acceptPublicProfile: true }));
    expect((await a.get(root + '/visibility')).body.directory).toEqual({ chosen: false, listed: false });
  });
});

describe('Récapitulatif du groupe', () => {
  it('ce qui m’attend d’abord, puis confirmé, à venir, annulé, sondages clos ; noms seulement avec accord', async () => {
    const [o, a, b] = [await join('Organise'), await join('Lina'), await join('Marc')];
    await friends(o, a); await friends(o, b);
    const g = await group(o, a, b);
    const url = `${root}/groups/${g}`;
    const outing = async (title: string, days: number) => (await ok(o.post(url + '/outings', { clientId: randomUUID(), title, location: 'Centre', startAt: soon(days) }))).id as string;
    const [cine, parc, bar] = [await outing('Cinéma', 2), await outing('Parc', 4), await outing('Bar', 5)];
    await ok(o.post(`${url}/outings/${bar}/cancel`));
    for (const u of [o, a]) await ok(u.put(`${url}/outings/${cine}/rsvp`, { decision: 'GOING' }));
    await ok(o.put(`${url}/outings/${parc}/rsvp`, { decision: 'GOING' }));
    await ok(o.post(`${url}/outings/${cine}/tasks`, { clientId: randomUUID(), label: 'Réserver les places' }));
    await ok(a.put(`${url}/outings/${cine}/ride`, { kind: 'OFFER', seats: 1, location: 'Gare', note: 'Code 1234' }));
    const ride = await prisma.togetherRide.findFirstOrThrow({ where: { outingId: cine } });
    await ok(b.post(`${url}/outings/${cine}/rides/${ride.id}/request`));
    const poll = async (title: string) => {
      const { id } = await ok(o.post(url + '/polls', { clientId: randomUUID(), kind: 'ACTIVITY', title, multiple: false, options: [{ label: 'Oui' }, { label: 'Non' }] }));
      return (await o.get(url + '/polls')).body.items.find((p: any) => p.id === id);
    };
    const [closed, tie, empty] = [await poll('Terminé'), await poll('Égalité'), await poll('Sans vote')];
    for (const u of [o, a]) await ok(u.put(`${url}/polls/${closed.id}/vote`, { optionIds: [closed.options[0].id] }));
    await ok(o.put(`${url}/polls/${tie.id}/vote`, { optionIds: [tie.options[0].id] }));
    await ok(a.put(`${url}/polls/${tie.id}/vote`, { optionIds: [tie.options[1].id] }));
    for (const p of [closed, tie, empty]) await ok(o.post(`${url}/polls/${p.id}/close`));
    await poll('Encore ouvert');

    const forB = await ok(b.get(url + '/summary'));
    expect(forB.waiting.map((x: any) => [x.kind, x.title])).toEqual([['OUTING', 'Cinéma'], ['OUTING', 'Parc'], ['POLL', 'Encore ouvert']]);
    expect(forB.confirmed.map((x: any) => x.title)).toEqual(['Cinéma']);
    expect(forB.upcoming.map((x: any) => x.title)).toEqual(['Parc']);
    expect(forB.cancelled.map((x: any) => x.title)).toEqual(['Bar']);
    const result = (title: string) => forB.closedPolls.find((p: any) => p.title === title).winners.map((x: any) => [x.label, x.votes]);
    expect([result('Terminé'), result('Égalité'), result('Sans vote')]).toEqual([[['Oui', 2]], [['Oui', 1], ['Non', 1]], []]);
    expect(forB.confirmed[0]).toMatchObject({ going: 2, attendees: [], others: 2, tasks: [{ label: 'Réserver les places' }], rides: [{ alias: 'Lina', note: null }] });
    expect(JSON.stringify(forB)).not.toContain('Code 1234');
    expect((await ok(a.get(url + '/summary'))).waiting.map((x: any) => x.kind)).toEqual(['OUTING', 'POLL', 'RIDE_REQUEST']);
    // Accord explicite, seulement dans ce groupe, retirable.
    expect((await a.put(url + '/preferences', {})).status).toBe(400);
    await ok(a.put(url + '/preferences', { showRsvp: true }));
    expect((await ok(b.get(url + '/summary'))).confirmed[0]).toMatchObject({ attendees: ['Lina'], others: 1 });
    expect((await ok(a.get(url))).muted).toBe(false);
    await ok(a.put(url + '/preferences', { showRsvp: false }));
    expect((await ok(b.get(url + '/summary'))).confirmed[0].attendees).toEqual([]);
  });
});

describe('Suggestions d’un groupe', () => {
  const city = 'Ville-Test-' + randomUUID().slice(0, 8);
  beforeAll(async () => {
    const place = (name: string, category: 'CINEMA' | 'MUSEUM', isDemo: boolean) => prisma.place.create({ data: { name, category, address: '1 rue du Test', city, latitude: 45, longitude: 4, isDemo } });
    await place('Cinéma réel', 'CINEMA', false);
    await place('Cinéma fictif', 'CINEMA', true);
    await place('Musée réel', 'MUSEUM', false);
    await prisma.cultureEvent.create({ data: { source: 'test', sourceId: randomUUID(), license: 'test', title: 'Projection en plein air', types: ['Projection'], performers: [], accessibilityLabels: [], startDate: new Date(Date.now() + 5 * DAY), city } });
  });

  it('intérêts visibles seulement, raison affichée, rien d’envoyé, accessibilité inconnue annoncée', async () => {
    const [o, a, secret] = [await join('Organise', { interests: ['cinema'] }), await join('Lina', { interests: ['cinema'] }), await join('Discret', { interests: ['culture'] })];
    await friends(o, a); await friends(o, secret);
    const g = await group(o, a, secret);
    await ok(o.patch('/api/v1/me/profile', { city }));
    await ok(a.patch('/api/v1/me/profile', { ...needsConsent, city, sensitive: { accessNeeds: ['step_free_entrance'] } }));
    const url = `${root}/groups/${g}/suggestions`;
    const forO = await ok(o.get(url));
    expect(forO).toMatchObject({ canPropose: true, city, cityFrom: 'PROFILE', missing: null });
    expect(forO.items.map((i: any) => i.title).sort()).toEqual(['Cinéma réel', 'Musée réel', 'Projection en plein air']);
    const byTitle = (r: any, t: string) => r.items.find((i: any) => i.title === t);
    expect(byTitle(forO, 'Cinéma réel')).toMatchObject({ why: 'Vous et un autre membre avez indiqué aimer le cinéma.', isDemo: false, place: { accessLevel: 'unknown' } });
    expect(byTitle(forO, 'Projection en plein air')).toMatchObject({ kind: 'EVENT', allDay: true, place: null });
    // Lina n'est pas en contact avec « Discret », qui n'est pas dans l'annuaire : son intérêt ne transparaît pas.
    const forA = await ok(a.get(url));
    expect(forA.canPropose).toBe(false);
    expect(byTitle(forA, 'Musée réel')).toBeUndefined();
    expect(JSON.stringify(forA)).not.toMatch(/Discret|culture|step_free/);
    expect([await prisma.togetherGroupOuting.count({ where: { groupId: g } }), await prisma.togetherPoll.count({ where: { groupId: g } })]).toEqual([0, 0]);
  });

  it('sans intérêt ou sans ville : dit ce qui manque, n’invente rien', async () => {
    const o = await join('Seule');
    const g = await group(o);
    const get = async () => { const r = await ok(o.get(`${root}/groups/${g}/suggestions`)); return [r.missing, r.items]; };
    expect(await get()).toEqual(['INTERESTS', []]);
    await ok(o.put(root + '/me', { alias: 'Seule', interests: ['voyage'], acceptPublicProfile: true }));
    expect(await get()).toEqual(['INTERESTS', []]);
    await ok(o.put(root + '/me', { alias: 'Seule', interests: ['cinema'], acceptPublicProfile: true }));
    expect(await get()).toEqual(['CITY', []]);
  });
});

describe('Textes des lieux et suivi des signalements', () => {
  it('avis : note visible tout de suite, commentaire après relecture, motif lu par l’auteur seul', async () => {
    const [a, b, m] = [await newUser(), await newUser(), await moderator()];
    const place = await prisma.place.create({ data: { name: 'Café relu', category: 'BAR', address: '1 rue', city: 'Lyon', latitude: 45, longitude: 4, isDemo: false } });
    const url = `/api/v1/places/${place.id}`;
    const read = async (u: TestUser) => (await ok(u.get(url)));
    await ok(a.put(url + '/review', { rating: 4, accessibilityRating: 3, comment: 'Entrée de plain-pied' }));
    expect((await read(a)).reviews[0]).toMatchObject({ mine: true, comment: 'Entrée de plain-pied', textStatus: 'PENDING', textReason: null });
    const seen = await read(b);
    expect([seen.rating, seen.reviews[0].rating, seen.reviews[0].accessibilityRating, seen.reviews[0].comment]).toEqual([4, 4, 3, null]);
    expect(seen.reviews[0].textStatus).toBeUndefined();
    const item = async () => (await ok(m.get(mod + '/texts'))).items.find((x: any) => x.place.id === place.id);
    const first = await item();
    expect(first).toMatchObject({ kind: 'REVIEW', text: 'Entrée de plain-pied', claim: null });
    expect(JSON.stringify(first)).not.toContain(a.userId);
    // Texte modifié pendant la relecture : la décision ne s'applique pas à ce qui n'a pas été lu.
    await ok(a.put(url + '/review', { rating: 4, comment: 'Autre texte' }));
    const decide = (body: object) => m.post(`${mod}/texts/${first.id}/decision`, body);
    expect((await decide({ decision: 'approve', version: first.version })).body.error.code).toBe('text_changed');
    const { version } = await item();
    expect((await decide({ decision: 'reject', version })).status).toBe(400);
    await ok(decide({ decision: 'reject', version, reason: 'Ce texte nomme une personne.' }));
    expect((await read(a)).reviews[0]).toMatchObject({ comment: 'Autre texte', textStatus: 'REJECTED', textReason: 'Ce texte nomme une personne.' });
    expect(JSON.stringify(await read(b))).not.toMatch(/Autre texte|nomme une personne/);
    const raw = await prisma.$queryRaw<{ r: string }[]>`SELECT "commentReason" AS r FROM "Review" WHERE "id" = ${first.id}`;
    expect(raw[0].r).toMatch(/^v1\./);
    // Corriger renvoie en relecture ; publier rend visible ; changer la seule note ne redemande rien.
    await ok(a.put(url + '/review', { rating: 4, comment: 'Personnel accueillant' }));
    await ok(decide({ decision: 'approve', version: (await item()).version }));
    await ok(a.put(url + '/review', { rating: 5, comment: 'Personnel accueillant' }));
    expect((await read(b)).reviews[0]).toMatchObject({ rating: 5, comment: 'Personnel accueillant' });
    const exported = JSON.stringify((await a.get('/api/v1/me/export')).body.reviews);
    expect(exported).toContain('Personnel accueillant');
    expect(exported).not.toContain(m.userId);
  });

  it('signalement de lieu : type visible tout de suite, description relue, suivi reçu → en cours → traité', async () => {
    const [a, b, m] = [await newUser(), await newUser(), await moderator()];
    const place = await prisma.place.create({ data: { name: 'Musée relu', category: 'MUSEUM', address: '1 rue', city: 'Lyon', latitude: 45, longitude: 4, isDemo: false } });
    const url = `/api/v1/places/${place.id}`;
    const { id } = await ok(a.post(url + '/reports', { type: 'ELEVATOR_OUT_OF_ORDER', description: 'Panne depuis lundi' }));
    const open = async (u: TestUser) => (await ok(u.get(url))).openReports[0];
    expect(await open(b)).toMatchObject({ type: 'ELEVATOR_OUT_OF_ORDER', description: null, mine: false });
    expect(await open(a)).toMatchObject({ description: 'Panne depuis lundi', textStatus: 'PENDING', mine: true });
    const { version } = (await ok(m.get(mod + '/texts'))).items.find((x: any) => x.id === id);
    await ok(m.post(`${mod}/texts/${id}/decision`, { decision: 'approve', version }));
    expect((await open(b)).description).toBe('Panne depuis lundi');
    const state = async () => (await ok(a.get('/api/v1/places/reports/mine'))).items[0];
    expect(await state()).toMatchObject({ state: 'RECEIVED', place: { name: 'Musée relu' }, closedAt: null });
    await ok(m.post(`${mod}/reports/${id}/claim`));
    expect((await state()).state).toBe('IN_PROGRESS');
    await ok(m.post(`${mod}/reports/${id}/decision`, { decision: 'resolve', note: 'note interne' }));
    const done = await state();
    expect(done.state).toBe('DONE');
    expect(Object.keys(done).sort()).toEqual(['canAppeal', 'canResolve', 'closedAt', 'createdAt', 'expiresAt', 'id', 'observedOn', 'outcome', 'place', 'state', 'type', 'zone']);
    expect((await ok(b.get('/api/v1/places/reports/mine'))).items).toEqual([]);
  });

  it('signalement de membre : même suivi, sans mesure ni pseudo', async () => {
    const [a, b, m] = [await join('Lina'), await join('Marc'), await moderator()];
    await ok(a.post(root + '/reports', { profileId: b.pid, reason: 'SPAM' }));
    const mine = async () => (await ok(a.get(root + '/reports'))).items;
    const [{ id, state }] = await mine();
    expect(state).toBe('RECEIVED');
    await ok(m.post(`${mod}/together/${id}/claim`));
    expect((await mine())[0].state).toBe('IN_PROGRESS');
    await ok(m.post(`${mod}/together/${id}/decision`, { decision: 'warn', explanation: 'Merci de ne plus envoyer ces messages.' }));
    const [done] = await mine();
    expect(done).toEqual({ id, reason: 'SPAM', state: 'DONE', createdAt: done.createdAt, closedAt: done.closedAt });
    expect(JSON.stringify(done)).not.toMatch(/Marc|WARNING|RESOLVED/);
    expect((await ok(b.get(root + '/reports'))).items).toEqual([]);
  });
});
