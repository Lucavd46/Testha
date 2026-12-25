import { describe, expect, it } from 'vitest';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { adultConsent, app, newUser, type TestUser } from './helpers';
import { prisma } from '../src/lib/prisma';

const root = '/api/v1/together';
async function join(u: TestUser, alias: string) {
  const r = await u.put(root + '/me', { alias, interests: ['concerts'], ...adultConsent });
  expect(r.status).toBe(200);
  return r.body.id as string;
}
async function pair(accept: boolean = true) {
  const a = await newUser(), b = await newUser();
  const pa = await join(a, 'Ami Alpha');
  const pb = await join(b, 'Ami Beta');
  expect((await a.post(root + '/invitations', { profileId: pb })).status).toBe(204);
  const links = (await b.get(root)).body.connections;
  const id = links.find((l: any) => l.profile.id === pa).id as string;
  const path = root + '/connections/' + id;
  if (accept) expect((await b.post(path + '/accept')).status).toBe(204);
  return { a, b, pa, pb, id, path };
}
const payload = (content: string) => ({ content, clientId: randomUUID() });

describe('Together V2 — messages privés et propositions de sortie', () => {
  it('acceptation préalable, isolation, déduplication et chiffrement au repos', async () => {
    const { a, b, path, id } = await pair(false);
    const c = await newUser();
    await join(c, 'Tiers');
    expect((await request(app).get(path + '/thread')).status).toBe(401);
    expect((await a.get(path + '/thread')).status).toBe(404);
    expect((await a.post(path + '/messages', payload('Bonjour'))).status).toBe(404);
    expect((await b.post(path + '/accept')).status).toBe(204);
    expect((await c.get(path + '/thread')).status).toBe(404);
    expect((await c.post(path + '/messages', payload('Intrusion'))).status).toBe(404);
    expect((await a.post(path + '/messages', { ...payload('Salut'), senderId: c.userId })).status).toBe(400);
    const body = payload('On se retrouve au concert ?');
    const sent = await a.post(path + '/messages', body);
    expect(sent.status).toBe(200);
    expect(sent.body).toMatchObject({ content: body.content, mine: true });
    const retry = await a.post(path + '/messages', body);
    expect(retry.body.id).toBe(sent.body.id);
    expect((await a.post(path + '/messages', { ...body, content: 'Autre texte' })).status).toBe(409);
    const thread = await b.get(path + '/thread');
    expect(thread.body.messages).toHaveLength(1);
    expect(thread.body.messages[0]).toMatchObject({ content: body.content, mine: false });
    expect(thread.body.messages[0].senderId).toBeUndefined();
    expect(thread.body.messages[0].clientId).toBeUndefined();
    expect(thread.body.peer.userId).toBeUndefined();
    const raw = await prisma.$queryRaw<{ content: string }[]> `SELECT "content" FROM "TogetherMessage" WHERE "connectionId" = ${id}`;
    expect(raw[0].content).toMatch(/^v1\./);
    expect(raw[0].content).not.toContain('concert');
    const exp = await b.get('/api/v1/me/export');
    expect(exp.body.togetherThreads[0].messages[0].content).toBe(body.content);
    expect((await b.del(path + '/messages/' + sent.body.id)).status).toBe(404);
    expect((await a.del(path + '/messages/' + sent.body.id)).status).toBe(204);
    expect((await b.get(path + '/thread')).body.messages).toEqual([]);
  });

  it('pagination stable et impossibilité d’utiliser le curseur d’une autre relation', async () => {
    const { a, pa, id, path } = await pair();
    await prisma.togetherMessage.createMany({ data: Array.from({ length: 32 }, (_, i) => ({
      connectionId: id, senderId: pa, clientId: randomUUID(), content: 'Message ' + i,
      createdAt: new Date(Date.now() - (32 - i) * 1000),
    })) });
    const first = (await a.get(path + '/thread')).body;
    expect(first.messages).toHaveLength(30);
    expect(first.messages[0].content).toBe('Message 31');
    expect(first.nextCursor).toBe(first.messages[29].id);
    const second = (await a.get(path + '/thread?before=' + first.nextCursor)).body;
    expect(second.messages.map((m: any) => m.content)).toEqual(['Message 1', 'Message 0']);
    expect(second.nextCursor).toBeNull();
    expect((await a.get(path + '/thread?before=' + randomUUID())).status).toBe(404);
  });

  it('sortie : décision explicite, idempotence, annulation et aucun ajout au planning', async () => {
    const { a, b, id, path } = await pair();
    expect((await a.post(path + '/outings', { title: 'Sortie', location: 'Cinéma', clientId: randomUUID(), startAt: '2020-01-01T10:00:00Z' })).status).toBe(400);
    const body = { title: 'Concert samedi', location: 'Salle de concert', clientId: randomUUID(), startAt: new Date(Date.now() + 86400_000).toISOString() };
    const made = await a.post(path + '/outings', body);
    expect(made.status).toBe(200);
    expect(made.body.status).toBe('PENDING');
    expect((await a.post(path + '/outings', body)).body.id).toBe(made.body.id);
    const decisionPath = path + '/outings/' + made.body.id + '/decision';
    expect((await a.post(decisionPath, { decision: 'accept' })).status).toBe(403);
    const decision = await b.post(decisionPath, { decision: 'accept' });
    expect(decision.body.status).toBe('ACCEPTED');
    expect((await b.get(path + '/thread')).body.outings[0].mine).toBe(false);
    expect(await prisma.calendarEvent.count({ where: { userId: { in: [a.userId, b.userId] } } })).toBe(0);
    const raw = await prisma.$queryRaw<{ title: string; location: string }[]> `SELECT "title", "location" FROM "TogetherOuting" WHERE "connectionId" = ${id}`;
    expect(raw[0].title).toMatch(/^v1\./);
    expect(raw[0].location).toMatch(/^v1\./);
    expect((await a.post(decisionPath, { decision: 'cancel' })).body.status).toBe('CANCELLED');
    expect((await b.post(decisionPath, { decision: 'accept' })).status).toBe(409);
    expect((await a.del(path + '/outings/' + made.body.id)).status).toBe(204);
    expect((await b.get(path + '/thread')).body.outings).toEqual([]);
  });

  it('signalement d’un message reçu sur accord explicite ; blocage efface la conversation', async () => {
    const { a, b, pb, id, path } = await pair();
    const moderator = await newUser();
    await prisma.user.update({ where: { id: moderator.userId }, data: { role: 'MODERATOR' } });
    // Texte unique : la base de test est conservée entre deux exécutions (un ancien signalement au même texte serait retrouvé).
    const evidence = `Message de test à signaler ${Date.now()}`;
    const msg = (await b.post(path + '/messages', payload(evidence))).body;
    const url = path + '/messages/' + msg.id + '/report';
    expect((await b.post(url, { reason: 'HARASSMENT', shareMessage: true })).status).toBe(404);
    expect((await a.post(url, { reason: 'HARASSMENT' })).status).toBe(400);
    expect((await a.post(url, { reason: 'HARASSMENT', shareMessage: true })).status).toBe(204);
    expect((await a.get('/api/v1/moderation/together')).status).toBe(403);
    const queue = await moderator.get('/api/v1/moderation/together');
    const report = queue.body.items.find((r: any) => r.evidence === evidence);
    expect(report).toBeDefined();
    expect(report.evidenceEnc).toBeUndefined();
    expect(report.reporterId).toBeUndefined();
    // Un modérateur impliqué ne voit pas le signalement.
    await prisma.user.update({ where: { id: b.userId }, data: { role: 'MODERATOR' } });
    expect((await b.get('/api/v1/moderation/together')).body.items.some((r: any) => r.id === report.id)).toBe(false);
    await Promise.all([a.put(root + '/blocks', { profileId: pb }), b.post(path + '/messages', payload('Envoi concurrent'))]);
    expect((await a.get(path + '/thread')).status).toBe(404);
    expect((await b.get(path + '/thread')).status).toBe(404);
    expect(await prisma.togetherMessage.count({ where: { connectionId: id } })).toBe(0);
    expect((await a.get('/api/v1/me/export')).body.togetherThreads).toEqual([]);
    expect((await moderator.get('/api/v1/moderation/together')).body.items.find((r: any) => r.id === report.id).evidence).toBe(msg.content);
  });
});
