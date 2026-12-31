import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { adultConsent, app, newUser, type TestUser } from './helpers';
import { prisma } from '../src/lib/prisma';

const root = '/api/v1/together';
async function join(u: TestUser, alias: string, discoverable = false) {
  const r = await u.put(root + '/me', { alias, interests: ['concerts'], discoverable, ...adultConsent });
  expect(r.status).toBe(200);
  return r.body as { id: string; alias: string; interests: string[]; discoverable: boolean };
}
const dashboard = async (u: TestUser) => (await u.get(root)).body;

describe('Freedom Together — confidentialité et consentement', () => {
  it('aucun profil social par défaut ; annuaire volontaire et aucune donnée privée', async () => {
    const a = await newUser(), b = await newUser();
    expect((await request(app).get(root)).status).toBe(401);
    expect(await dashboard(a)).toEqual({ me: null, connections: [], blocks: [] });
    expect((await a.get(root + '/discover')).status).toBe(403);
    expect((await a.put(root + '/me', { alias: 'Sam' })).status).toBe(400);
    expect((await a.put(root + '/me', { alias: 'Sam', acceptPublicProfile: true, sensitive: { accessNeeds: ['elevator'] } })).status).toBe(400);
    expect((await a.put(root + '/me', { alias: 'sam@example.invalid', acceptPublicProfile: true })).status).toBe(400);
    await a.patch('/api/v1/me/profile', { city: 'Paris', mobilityModes: ['electric_wheelchair'] });
    const mine = await join(a, 'Ami discret');
    const alias = 'Musique ' + Date.now().toString().slice(-5);
    const other = await join(b, alias, true);
    expect(mine.id).not.toBe(a.userId);
    expect(Object.keys(mine).sort()).toEqual(['alias', 'discoverable', 'id', 'interests']);
    const list = await a.get(root + '/discover?q=' + encodeURIComponent(alias));
    expect(list.status).toBe(200);
    expect(list.body.items).toContainEqual({ id: other.id, alias, interests: ['concerts'] });
    expect((await b.get(root + '/discover?q=Ami%20discret')).body.items).not.toContainEqual(expect.objectContaining({ id: mine.id }));
    const exp = await a.get('/api/v1/me/export');
    expect(exp.body.together.me.id).toBe(mine.id);
    expect(exp.body.togetherReports).toEqual([]);
  });

  it('invitation par code, décision du destinataire seulement, refus et retrait isolés', async () => {
    const a = await newUser(), b = await newUser(), c = await newUser();
    const pa = await join(a, 'Alice');
    const pb = await join(b, 'Benoit');
    await join(c, 'Charlie');
    expect((await a.post(root + '/invitations', { profileId: pa.id })).status).toBe(404);
    const simultaneous = await Promise.all([
      a.post(root + '/invitations', { profileId: pb.id }),
      b.post(root + '/invitations', { profileId: pa.id }),
    ]);
    expect(simultaneous.map((r) => r.status)).toEqual([204, 204]);
    const linksA = (await dashboard(a)).connections;
    const linksB = (await dashboard(b)).connections;
    expect(linksA).toHaveLength(1);
    expect(linksB).toHaveLength(1);
    expect([linksA[0].state, linksB[0].state].sort()).toEqual(['INCOMING', 'OUTGOING']);
    const id = linksA[0].id;
    const recipient = linksA[0].state === 'INCOMING' ? a : b;
    const sender = recipient === a ? b : a;
    expect((await c.post(root + '/connections/' + id + '/accept')).status).toBe(404);
    expect((await c.del(root + '/connections/' + id)).status).toBe(404);
    expect((await sender.post(root + '/connections/' + id + '/accept')).status).toBe(404);
    expect((await recipient.post(root + '/connections/' + id + '/accept')).status).toBe(204);
    expect((await dashboard(a)).connections[0].state).toBe('FRIEND');
    expect((await dashboard(b)).connections[0].state).toBe('FRIEND');
    expect((await a.del(root + '/connections/' + id)).status).toBe(204);
    expect((await dashboard(b)).connections).toEqual([]);
  });

  it('blocage bilatéral, résistant aux recréations de profil et aux demandes concurrentes', async () => {
    const a = await newUser(), b = await newUser(), c = await newUser();
    const pa = await join(a, 'Camille', true);
    const pb = await join(b, 'Dorian', true);
    await Promise.all([
      a.post(root + '/invitations', { profileId: pb.id }),
      b.put(root + '/blocks', { profileId: pa.id }),
    ]);
    expect((await dashboard(a)).connections).toEqual([]);
    const blocked = await dashboard(b);
    expect(blocked.connections).toEqual([]);
    expect(blocked.blocks).toHaveLength(1);
    const id = blocked.blocks[0].id;
    expect((await c.del(root + '/blocks/' + id)).status).toBe(404);
    expect((await a.post(root + '/invitations', { profileId: pb.id })).status).toBe(404);
    expect((await b.post(root + '/invitations', { profileId: pa.id })).status).toBe(404);
    expect((await a.get(root + '/discover?q=Dorian')).body.items).not.toContainEqual(expect.objectContaining({ id: pb.id }));
    expect((await a.del(root + '/me')).status).toBe(204);
    const recreated = await join(a, 'Camille bis', true);
    expect(recreated.id).not.toBe(pa.id);
    expect((await dashboard(b)).blocks[0].alias).toBe('Camille');
    expect((await a.post(root + '/invitations', { profileId: pb.id })).status).toBe(404);
    expect((await b.del(root + '/blocks/' + id)).status).toBe(204);
    expect((await dashboard(b)).connections).toEqual([]);
    expect((await a.post(root + '/invitations', { profileId: pb.id })).status).toBe(204);
    expect((await b.del('/api/v1/me', { password: b.password })).status).toBe(204);
    expect((await dashboard(a)).connections).toEqual([]);
  });

  it('signalements réservés à la modération, sans identité du déclarant et retrait social ciblé', async () => {
    const a = await newUser(), b = await newUser(), moderator = await newUser();
    await join(a, 'Rapporteur');
    const target = await join(b, 'Pseudo signalé', true);
    await b.patch('/api/v1/me/profile', { city: 'Lyon' });
    const body = { profileId: target.id, reason: 'INAPPROPRIATE_ALIAS' };
    expect((await a.post(root + '/reports', body)).status).toBe(204);
    expect((await a.post(root + '/reports', body)).status).toBe(204);
    expect((await a.get('/api/v1/moderation/together')).status).toBe(403);
    expect((await dashboard(b)).reports).toBeUndefined();
    await prisma.user.update({ where: { id: moderator.userId }, data: { role: 'MODERATOR' } });
    const q = await moderator.get('/api/v1/moderation/together');
    expect(q.status).toBe(200);
    const items = q.body.items.filter((r: any) => r.reportedAlias === target.alias);
    expect(items).toHaveLength(1);
    const report = items[0];
    expect(report.reporterId).toBeUndefined();
    expect(report.reportedId).toBeUndefined();
    expect((await moderator.post('/api/v1/moderation/together/' + report.id + '/decision', { decision: 'remove', explanation: 'Messages insistants après un refus clair.' })).status).toBe(204);
    expect((await dashboard(b)).me).toBeNull();
    expect((await b.get('/api/v1/me/profile')).body.city).toBe('Lyon');
    const exp = await a.get('/api/v1/me/export');
    expect(exp.body.togetherReports[0].status).toBe('RESOLVED');
  });
});
