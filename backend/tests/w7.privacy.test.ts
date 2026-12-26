// Vague 7 : écarts trouvés en préparant le dossier juridique (docs/juridique/CONFORMITE_CODE.md).
import { describe, expect, it } from 'vitest';
import { newUser, withWheelchairProfile } from './helpers';
import { prisma } from '../src/lib/prisma';
import { loggedUrl } from '../src/lib/logger';
import { purgeExpiredShares } from '../src/modules/share/service';

describe('Confidentialité : écarts corrigés', () => {
  it('les journaux ne contiennent jamais le jeton d’un partage', () => {
    const token = 'jetonFictif_0123456789-abcdefghij';
    for (const url of [`/p/${token}`, `/s/${token}?x=1`, `//p/${token}`, `/P/${token}`, `/api/v1/public/pass/${token}`, `/api/v1/public/schedule/${token}`, `/api/v1/public/ics/${token}.ics`, `/API/v1/public/pass/${token}/x`]) {
      expect(loggedUrl(url)).not.toContain('jetonFictif');
      expect(loggedUrl(url)).toContain('[masqué]');
    }
    expect(loggedUrl('/api/v1/places?q=secret')).toBe('/api/v1/places');
    expect(loggedUrl('/api/v1/planner/plans/123')).toBe('/api/v1/planner/plans/123');
  });

  it('les données jointes aux réponses du Copilot sont chiffrées en base et relues normalement', async () => {
    const u = await newUser();
    const r = await u.post('/api/v1/assistant/messages', { message: 'Je peux arrêter mon traitement pour sortir samedi ?' });
    expect(r.body.reply.payload).toEqual({ type: 'safety', category: 'medical' });
    const raw = await prisma.$queryRaw<{ payload: unknown }[]>`SELECT m.payload FROM "ChatMessage" m JOIN "Conversation" c ON c.id = m."conversationId" WHERE c."userId" = ${u.userId} AND m.payload IS NOT NULL`;
    expect(raw.length).toBeGreaterThan(0);
    expect(JSON.stringify(raw)).not.toContain('medical');
    const m = await prisma.chatMessage.findFirstOrThrow({ where: { conversation: { userId: u.userId }, role: 'assistant' } });
    expect(m.payload).toEqual({ type: 'safety', category: 'medical' });
  });

  it('retirer son accord efface aussi la comparaison avec les besoins dans les plans', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'Je veux aller au restaurant samedi prochain à 20h' })).body;
    expect(plan.content.place.needs.length).toBeGreaterThan(0);
    expect((await u.del('/api/v1/me/consents/needs')).status).toBe(200);
    const row = await prisma.plan.findUniqueOrThrow({ where: { id: plan.id } });
    const text = JSON.stringify(row.content);
    expect(text).not.toMatch(/step_free_entrance|accessible_toilet|wide_door|indispensable|fauteuil|adapté|votre place PMR/i);
    const after = await u.get(`/api/v1/planner/plans/${plan.id}`);
    expect(after.status).toBe(200);
    expect(after.body.content.place).toMatchObject({ name: plan.content.place.name, needs: [] });
  });

  it('une carte expirée est effacée même si personne ne rouvre le lien', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    await u.put('/api/v1/pass', { access: { needs: ['elevator'] } });
    for (let i = 0; i < 2; i++) await u.post('/api/v1/pass/shares', { sections: ['access'], expiresInMinutes: 60 });
    const rows = await prisma.shareLink.findMany({ where: { userId: u.userId }, orderBy: { createdAt: 'asc' } });
    expect(rows).toHaveLength(2);
    await prisma.shareLink.update({ where: { id: rows[0]!.id }, data: { expiresAt: new Date(Date.now() - 1000) } });
    await purgeExpiredShares();
    const kept = await prisma.shareLink.findMany({ where: { userId: u.userId }, orderBy: { createdAt: 'asc' } });
    expect(kept.map((s) => s.snapshotEnc !== null)).toEqual([false, true]);
  });
});
