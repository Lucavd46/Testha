import './clock';
import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { zoned } from '../src/lib/tz';
import { toolSchemasForModel } from '../src/modules/assistant/tools';
import { consentingUser as newUser, type TestUser, needsConsent } from './helpers';

const TZ = 'Europe/Paris';
const at = (h: number, m = 0) => zoned(2027, 1, 4, h, m, TZ);
async function say(u: TestUser, message: string, conversationId?: string) {
  const r = await u.post('/api/v1/assistant/messages', { message, conversationId });
  expect(r.status).toBe(201);
  return r.body;
}

describe('Freedom Copilot × Freedom Life', () => {
  it('propose des créneaux autour d’une envie sans toucher aux soins prescrits, puis un brouillon', async () => {
    const u = await newUser();
    const care = (await u.post('/api/v1/life/routines', { title: 'Soin du soir', category: 'CARE', prescribed: true, freq: 'DAILY', startTime: '20:00', durationMinutes: 60, startsOn: '2027-01-01' })).body;
    await u.patch('/api/v1/me/profile', { sensitive: { prepTimeMinutes: 30 } });
    const a = await say(u, 'Quand puis-je aller au cinéma le 4 janvier ?');
    expect(a.tool).toBe('organize_around_wish');
    expect(a.reply.payload.type).toBe('organization');
    const props = a.reply.payload.proposals;
    expect(props.length).toBeGreaterThanOrEqual(1);
    for (const p of props) {
      const prep = new Date(p.prepStartAt).getTime();
      const end = new Date(p.endAt).getTime();
      // Jamais pendant le soin (20:00–21:00), préparation comprise, dans les heures 08:00–22:00.
      expect(end <= at(20).getTime() || prep >= at(21).getTime()).toBe(true);
      expect(prep).toBe(new Date(p.startAt).getTime() - 30 * 60_000);
      expect(prep >= at(8).getTime() && end <= at(22).getTime()).toBe(true);
    }
    expect(a.reply.content).toMatch(/Soin du soir à 20:00\) restent à leur place/);
    expect(a.reply.content).toMatch(/Rien n’est ajouté à votre planning sans votre validation/);
    // Le soin n'a pas bougé.
    const after = await prisma.lifeRoutine.findUniqueOrThrow({ where: { id: care.id }, include: { exceptions: true } });
    expect(after.exceptions).toEqual([]);
    expect(after.startTime).toBe('20:00');
    // « le créneau 1 » → brouillon de plan à cette heure (jamais validé automatiquement).
    const b = await say(u, 'le créneau 1', a.conversationId);
    expect(b.tool).toBe('create_plan_draft');
    const plan = await prisma.plan.findUniqueOrThrow({ where: { id: b.reply.payload.planId } });
    expect(plan.status).toBe('DRAFT');
    expect(new Date((plan.content as any).window.start).getTime()).toBe(new Date(props[0].startAt).getTime());
    expect(await prisma.calendarEvent.count({ where: { userId: u.userId } })).toBe(0);
  });

  it('accompagnement nécessaire : selon les disponibilités déclarées, jamais supposées', async () => {
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { needsCompanion: true } });
    const noHelper = await say(u, 'Quand puis-je aller au musée le 4 janvier ?');
    expect(noHelper.reply.payload.proposals.every((p: any) => p.companion === 'none_available')).toBe(true);
    await u.post('/api/v1/life/helpers', { name: 'Léa', role: 'COMPANION', availabilities: [{ weekday: 1, startTime: '14:00', endTime: '18:00' }] });
    const r = await say(u, 'Quand puis-je aller au musée le 4 janvier ?');
    const p = r.reply.payload.proposals[0];
    expect(p.companion).toBe('available');
    expect(p.companionName).toBe('Léa');
    expect(new Date(p.startAt) >= at(14) && new Date(p.endAt) <= at(18)).toBe(true);
    expect(r.reply.content).toMatch(/Léa disponible selon ses disponibilités déclarées/);
  });

  it('résumé de journée à la demande', async () => {
    const u = await newUser();
    await u.post('/api/v1/calendar', { title: 'Atelier', category: 'STUDY', startAt: at(10), endAt: at(12) });
    const r = await say(u, 'Résume ma journée du 4 janvier');
    expect(r.tool).toBe('day_summary');
    expect(r.reply.payload).toMatchObject({ type: 'day', date: '2027-01-04' });
    expect(r.reply.content).toMatch(/« Atelier » à 10:00/);
  });

  it('les outils Freedom Life ne sont jamais exposés à un modèle externe', () => {
    const names = toolSchemasForModel().map((t) => t.name);
    expect(names).not.toContain('organize_around_wish');
    expect(names).not.toContain('day_summary');
  });
});
