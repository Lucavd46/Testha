// Vague 8 : retours de bêta.
import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { purgeAccounts } from '../src/modules/auth/retention';
import { newUser } from './helpers';

const url = '/api/v1/beta/feedback';
const inbox = '/api/v1/beta/inbox';
const moderator = async () => {
  const m = await newUser();
  await prisma.user.update({ where: { id: m.userId }, data: { role: 'MODERATOR' } });
  return m;
};

describe('Retours de bêta', () => {
  it('envoyé chiffré, relu par son auteur, invisible pour un autre compte, exporté et supprimé', async () => {
    const [u, other] = [await newUser(), await newUser()];
    const r = await u.post(url, { kind: 'ACCESSIBILITY', message: 'Le bouton est trop petit', screen: 'PLANNER' });
    expect(r.status).toBe(201);
    // Rien d'automatique : sans case cochée, aucune information technique.
    expect(r.body).toMatchObject({ kind: 'ACCESSIBILITY', message: 'Le bouton est trop petit', screen: 'PLANNER', status: 'RECEIVED', appVersion: null, androidVersion: null });
    const raw = await prisma.$queryRaw<{ message: string }[]>`SELECT message FROM "BetaFeedback" WHERE id = ${r.body.id}`;
    expect(raw[0]!.message).toMatch(/^v1\./);
    expect((await u.get(url)).body.items).toHaveLength(1);
    expect((await other.get(url)).body.items).toEqual([]);
    expect((await other.del(`${url}/${r.body.id}`)).status).toBe(404);
    expect((await u.get('/api/v1/me/export')).body.betaFeedback[0].message).toBe('Le bouton est trop petit');
    expect((await u.del(`${url}/${r.body.id}`)).status).toBe(204);
    await u.post(url, { kind: 'BUG', message: 'Encore un problème', appVersion: '1.0.0', androidVersion: '14' });
    await u.del('/api/v1/me', { password: u.password });
    expect(await prisma.betaFeedback.count({ where: { userId: u.userId } })).toBe(0);
  });

  it('refuse un texte vide, un écran inconnu et tout champ non prévu', async () => {
    const u = await newUser();
    for (const b of [{ kind: 'BUG', message: '  a ' }, { kind: 'BUG', message: 'Bonjour', screen: 'X' }, { kind: 'BUG', message: 'Bonjour', device: 'SM-A566B' }, { kind: 'BUG', message: 'x'.repeat(2001) }]) {
      expect((await u.post(url, b)).status).toBe(400);
    }
  });

  it('équipe : réservé au rôle, sans identité de l’auteur ; l’auteur voit le nouvel état', async () => {
    const [u, m] = [await newUser({ displayName: 'Prénom Reconnaissable' }), await moderator()];
    const id = (await u.post(url, { kind: 'IDEA', message: 'Une idée pour la carte' })).body.id;
    expect((await u.get(inbox)).status).toBe(403);
    expect((await u.patch(`${inbox}/${id}`, { status: 'DONE' })).status).toBe(403);
    const list = await m.get(`${inbox}?status=RECEIVED`);
    expect(list.body.items.map((i: any) => i.id)).toContain(id);
    const text = JSON.stringify(list.body);
    for (const hidden of ['userId', u.userId, u.email, 'Reconnaissable']) expect(text).not.toContain(hidden);
    expect((await m.patch(`${inbox}/${id}`, { status: 'IN_PROGRESS' })).body.status).toBe('IN_PROGRESS');
    expect((await u.get(url)).body.items[0].status).toBe('IN_PROGRESS');
    expect((await m.patch(`${inbox}/${id}`, { status: 'AUTRE' })).status).toBe(400);
    expect((await m.patch(`${inbox}/${u.userId}`, { status: 'DONE' })).status).toBe(404);
    // L'équipe ne peut pas supprimer le retour de quelqu'un par la route personnelle.
    expect((await m.del(`${url}/${id}`)).status).toBe(404);
  });

  it('dix envois par jour, pas plus', async () => {
    const u = await newUser();
    const statuses = [];
    for (let i = 0; i < 11; i++) statuses.push((await u.post(url, { kind: 'IDEA', message: `Idée numéro ${i}` })).status);
    expect(statuses).toEqual([...Array(10).fill(201), 429]);
  });

  it('conservation : 90 jours après traitement, un an au plus', async () => {
    const u = await newUser();
    const days = (n: number) => new Date(Date.now() - n * 86400_000);
    const add = (message: string, data: object) => prisma.betaFeedback.create({ data: { userId: u.userId, kind: 'BUG', message, ...data } });
    await add('traité ancien', { status: 'DONE', statusAt: days(91), createdAt: days(100) });
    await add('traité récent', { status: 'DONE', statusAt: days(10), createdAt: days(100) });
    await add('jamais traité', { createdAt: days(366) });
    await purgeAccounts();
    expect((await u.get(url)).body.items.map((i: any) => i.message)).toEqual(['traité récent']);
  });
});
