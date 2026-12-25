import { describe, expect, it } from 'vitest';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { adultConsent, app, newUser, type TestUser } from './helpers';
import { prisma } from '../src/lib/prisma';

const root = '/api/v1/together';
const groups = root + '/groups';
async function join(u: TestUser, alias: string) {
  const r = await u.put(root + '/me', { alias, interests: ['concerts'], ...adultConsent });
  expect(r.status).toBe(200);
  return r.body.id as string;
}
async function contacts(a: TestUser, b: TestUser, pa: string, pb: string) {
  expect((await a.post(root + '/invitations', { profileId: pb })).status).toBe(204);
  const c = (await b.get(root)).body.connections.find((x: any) => x.profile.id === pa);
  expect((await b.post(root + '/connections/' + c.id + '/accept')).status).toBe(204);
  return c.id as string;
}
async function create(a: TestUser) {
  const payload = { clientId: randomUUID(), name: 'Les amis du concert' };
  const g = await a.post(groups, payload);
  expect(g.status).toBe(200);
  expect((await a.post(groups, payload)).body.id).toBe(g.body.id);
  expect((await a.post(groups, { ...payload, name: 'Autre nom' })).status).toBe(409);
  return groups + '/' + g.body.id;
}
async function invite(a: TestUser, b: TestUser, path: string, pb: string) {
  expect((await a.post(path + '/invitations', { profileId: pb })).status).toBe(204);
  expect((await b.post(path + '/accept')).status).toBe(204);
}
const outing = () => ({ clientId: randomUUID(), title: 'Concert ensemble', location: 'Salle publique', startAt: new Date(Date.now() + 86400_000).toISOString() });

describe('Together V3 — groupes privés et sorties collectives', () => {
  it('opt-in, invitation explicite, aperçu minimal, contrôle du propriétaire et chiffrement', async () => {
    const a = await newUser(), b = await newUser(), c = await newUser(), outsider = await newUser();
    const pa = await join(a, 'Ami Alpha'), pb = await join(b, 'Ami Beta'), pc = await join(c, 'Ami Gamma');
    expect((await outsider.get(groups)).status).toBe(403);
    await join(outsider, 'Tiers');
    expect((await request(app).get(groups)).status).toBe(401);
    const path = await create(a);
    const id = path.split('/').pop()!;
    expect((await b.get(path)).status).toBe(404);
    expect((await a.post(path + '/invitations', { profileId: pb })).status).toBe(404);
    await contacts(a, b, pa, pb);
    await contacts(a, c, pa, pc);
    expect((await a.post(path + '/invitations', { profileId: pb })).status).toBe(204);
    expect((await a.post(path + '/invitations', { profileId: pc })).status).toBe(204);
    const o = await a.post(path + '/outings', outing());
    expect(o.status).toBe(200);
    const pending = await b.get(path);
    expect(pending.body).toMatchObject({ state: 'INVITED', members: [], outings: [], owner: { id: pa, alias: 'Ami Alpha' } });
    expect(pending.body.owner.userId).toBeUndefined();
    expect((await b.put(path + '/outings/' + o.body.id + '/rsvp', { decision: 'GOING' })).status).toBe(404);
    expect((await outsider.post(path + '/accept')).status).toBe(404);
    expect((await b.post(path + '/accept')).status).toBe(204);
    expect((await b.post(path + '/invitations', { profileId: pc })).status).toBe(404);
    expect((await b.post(path + '/outings', outing())).status).toBe(404);
    expect((await b.del(path)).status).toBe(404);
    const detail = (await b.get(path)).body;
    expect(detail.members).toHaveLength(2); // Gamma n'a pas encore accepté.
    expect(detail.members.every((m: any) => m.profile.userId === undefined)).toBe(true);
    expect(detail.outings[0]).toMatchObject({ id: o.body.id, myDecision: null, going: 0 });
    expect((await outsider.get(path)).status).toBe(404);
    expect((await outsider.get(groups)).body.items).toEqual([]);
    const raw = await prisma.$queryRaw<{ name: string }[]> `SELECT "name" FROM "TogetherGroup" WHERE "id" = ${id}`;
    expect(raw[0].name).toMatch(/^v1\./);
    const rawOuting = await prisma.$queryRaw<{ title: string; location: string }[]> `SELECT "title", "location" FROM "TogetherGroupOuting" WHERE "groupId" = ${id}`;
    expect(rawOuting[0].title).toMatch(/^v1\./);
    expect(rawOuting[0].location).toMatch(/^v1\./);
    const exp = await b.get('/api/v1/me/export');
    expect(exp.body.togetherGroups[0].outings[0].title).toBe('Concert ensemble');
    expect((await c.get('/api/v1/me/export')).body.togetherGroups[0].outings).toEqual([]);
    expect((await a.del(path)).status).toBe(204);
    expect((await b.get(path)).status).toBe(404);
    expect(await prisma.togetherGroupMember.count({ where: { groupId: id } })).toBe(0);
  });

  it('réponses personnelles, idempotence, isolation intergroupes, annulation et absence d’ajout au planning', async () => {
    const a = await newUser(), b = await newUser(), c = await newUser();
    const pa = await join(a, 'Alpha'), pb = await join(b, 'Beta'), pc = await join(c, 'Gamma');
    await contacts(a, b, pa, pb);
    await contacts(a, c, pa, pc);
    const path = await create(a), other = await create(a);
    await invite(a, b, path, pb);
    await invite(a, c, path, pc);
    const data = outing();
    const o = await a.post(path + '/outings', data);
    expect(o.status).toBe(200);
    expect((await a.post(path + '/outings', data)).body.id).toBe(o.body.id);
    expect((await a.post(path + '/outings', { ...data, title: 'Autre concert' })).status).toBe(409);
    const op = path + '/outings/' + o.body.id;
    expect((await a.put(other + '/outings/' + o.body.id + '/rsvp', { decision: 'GOING' })).status).toBe(404);
    const before = await prisma.calendarEvent.count({ where: { userId: { in: [a.userId, b.userId, c.userId] } } });
    expect((await b.put(op + '/rsvp', { decision: 'GOING' })).status).toBe(204);
    expect((await b.put(op + '/rsvp', { decision: 'GOING' })).status).toBe(204);
    expect((await c.put(op + '/rsvp', { decision: 'NOT_GOING' })).status).toBe(204);
    expect((await a.get(path)).body.outings[0]).toMatchObject({ going: 1, notGoing: 1, myDecision: null });
    expect((await b.get(path)).body.outings[0]).toMatchObject({ going: 1, notGoing: 1, myDecision: 'GOING' });
    expect((await c.put(op + '/rsvp', { decision: 'CLEAR' })).status).toBe(204);
    expect((await a.get(path)).body.outings[0].notGoing).toBe(0);
    expect((await b.post(op + '/cancel')).status).toBe(404);
    expect((await a.post(op + '/cancel')).status).toBe(204);
    expect((await c.put(op + '/rsvp', { decision: 'GOING' })).status).toBe(409);
    expect(await prisma.calendarEvent.count({ where: { userId: { in: [a.userId, b.userId, c.userId] } } })).toBe(before);
    expect((await a.del(op)).status).toBe(204);
    expect(await prisma.togetherGroupRsvp.count({ where: { outingId: o.body.id } })).toBe(0);
  });

  it('blocage, retrait de contact, refus et suppression du profil révoquent les accès', async () => {
    const a = await newUser(), b = await newUser(), c = await newUser();
    const pa = await join(a, 'Alpha'), pb = await join(b, 'Beta'), pc = await join(c, 'Gamma');
    const bc = await contacts(a, b, pa, pb);
    await contacts(a, c, pa, pc);
    const path = await create(a);
    await invite(a, b, path, pb);
    await invite(a, c, path, pc);
    const o = await a.post(path + '/outings', outing());
    const op = path + '/outings/' + o.body.id;
    expect((await b.put(op + '/rsvp', { decision: 'GOING' })).status).toBe(204);
    expect((await b.put(root + '/blocks', { profileId: pc })).status).toBe(204);
    expect((await b.get(path)).status).toBe(404); // Le bloqueur non propriétaire quitte.
    expect((await c.get(path)).status).toBe(200);
    expect((await a.get(path)).body.outings[0].going).toBe(0);
    expect((await a.post(path + '/invitations', { profileId: pb })).status).toBe(404);
    expect((await a.put(root + '/blocks', { profileId: pc })).status).toBe(204);
    expect((await c.get(path)).status).toBe(404); // Propriétaire bloque : membre retiré.
    expect((await a.post(path + '/invitations', { profileId: pb })).status).toBe(204);
    expect((await b.del(path + '/membership')).status).toBe(204);
    expect((await b.get(path)).status).toBe(404);
    expect((await a.post(path + '/invitations', { profileId: pb })).status).toBe(204);
    expect((await a.del(root + '/connections/' + bc)).status).toBe(204);
    expect((await b.post(path + '/accept')).status).toBe(404);
    expect((await a.del(root + '/me')).status).toBe(204);
    expect(await prisma.togetherGroup.count({ where: { id: path.split('/').pop()! } })).toBe(0);
  });
});
