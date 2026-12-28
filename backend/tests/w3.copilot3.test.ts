import './clock';
import { describe, expect, it } from 'vitest';
import { consentingUser as newUser, type TestUser } from './helpers';
import { prisma } from '../src/lib/prisma';
import { zoned } from '../src/lib/tz';

const care = { title: 'Kiné', category: 'CARE', prescribed: true, freq: 'WEEKLY', byWeekday: [1], startTime: '09:00', durationMinutes: 60, startsOn: '2027-01-01' };
// Lundi 4 janvier 2027 : la sortie de groupe à 9 h 30 chevauche la kiné prescrite (9 h – 10 h).
const DAY = '2027-01-04';

async function groupOutingFor(u: TestUser, title: string) {
  const profile = await prisma.togetherProfile.create({ data: { userId: u.userId, alias: `Alias ${Date.now()}`, interests: [] } });
  const group = await prisma.togetherGroup.create({ data: { ownerId: profile.id, clientId: `g-${Date.now()}`, name: 'Groupe test' } });
  const member = await prisma.togetherGroupMember.create({ data: { groupId: group.id, profileId: profile.id, joinedAt: new Date() } });
  const outing = await prisma.togetherGroupOuting.create({ data: { groupId: group.id, clientId: `o-${Date.now()}`, title, location: 'Place fictive', startAt: zoned(2027, 1, 4, 9, 30, 'Europe/Paris'), creatorId: member.id } });
  await prisma.togetherGroupRsvp.create({ data: { outingId: outing.id, memberId: member.id, groupId: group.id, decision: 'GOING' } });
  return outing;
}

describe('Freedom Copilot 3.0 — permissions', () => {
  it('par défaut : Together, Admin et Pass non lus ; réglages modifiables', async () => {
    const u = await newUser();
    const s = await u.get('/api/v1/copilot/settings');
    expect(s.body.permissions).toEqual({ life: true, planner: true, night: true, move: true, together: false, admin: false, pass: false });
    expect(s.body.modules).toHaveLength(7);
    const p = await u.patch('/api/v1/copilot/settings', { permissions: { admin: true } });
    expect(p.body.permissions.admin).toBe(true);
    expect(p.body.permissions.together).toBe(false);
    expect((await u.patch('/api/v1/copilot/settings', { permissions: { inconnu: true } })).status).toBe(200);
    expect((await u.get('/api/v1/copilot/settings')).body.permissions).not.toHaveProperty('inconnu');
  });

  it('résumé : un module non autorisé n’est jamais lu', async () => {
    const u = await newUser();
    await u.post('/api/v1/life/routines', care);
    await groupOutingFor(u, 'Brunch');
    await u.post('/api/v1/admin/cases', { kind: 'AAH', status: 'SUBMITTED', submittedOn: '2026-12-01' });
    const b = await u.get(`/api/v1/copilot/briefing?date=${DAY}`);
    expect(b.status).toBe(200);
    expect(b.body.modulesUsed).toEqual(['life']);
    expect(JSON.stringify(b.body)).not.toContain('Brunch');
    expect(b.body.lines.every((l: { module: string }) => l.module === 'life')).toBe(true);
    await u.patch('/api/v1/copilot/settings', { permissions: { life: false } });
    const none = await u.get(`/api/v1/copilot/briefing?date=${DAY}`);
    expect(none.body.modulesUsed).toEqual([]);
    expect(JSON.stringify(none.body)).not.toContain('Kiné');
  });

  it('anticipation : conflit sortie / soin prescrit, scénarios sans jamais déplacer le soin', async () => {
    const u = await newUser();
    const r = await u.post('/api/v1/life/routines', care);
    await groupOutingFor(u, 'Brunch');
    await u.patch('/api/v1/copilot/settings', { permissions: { together: true } });
    const b = await u.get(`/api/v1/copilot/briefing?date=${DAY}`);
    expect(b.body.modulesUsed).toEqual(['life', 'together']);
    const conflict = b.body.suggestions.find((s: { kind: string; module: string }) => s.kind === 'conflict' && s.module === 'together');
    expect(conflict.text).toContain('Brunch');
    expect(conflict.text).toContain('Kiné');
    expect(conflict.alternatives[0]).toMatch(/soin prescrit reste en place/);
    expect(conflict.alternatives.join(' ')).not.toMatch(/Décaler « Kiné/);
    expect(conflict.actions.every((a: { route: string }) => a.route.startsWith('/'))).toBe(true);
    // Rien n'a été modifié.
    const after = await prisma.lifeRoutine.findUniqueOrThrow({ where: { id: r.body.id } });
    expect(after.startTime).toBe('09:00');
  });

  it('brouillons : préparés pour le formulaire, jamais écrits, jamais pour un soin', async () => {
    const u = await newUser();
    await u.post('/api/v1/life/routines', care);
    const at = (h: number, m = 0) => zoned(2027, 1, 4, h, m, 'Europe/Paris').toISOString();
    const fixed = await u.post('/api/v1/calendar', { title: 'Cours', category: 'STUDY', isFixed: true, startAt: at(14), endAt: at(15) });
    const free = await u.post('/api/v1/calendar', { title: 'Lecture', category: 'PERSONAL', startAt: at(14, 30), endAt: at(15, 30) });
    expect([fixed.status, free.status]).toEqual([201, 201]);
    // Chevauche la kiné prescrite : c'est la visite, élément libre, qui peut bouger.
    await u.post('/api/v1/calendar', { title: 'Visite', category: 'PERSONAL', startAt: at(9, 30), endAt: at(10, 30) });
    const b = await u.get(`/api/v1/copilot/briefing?date=${DAY}`);
    const drafts = b.body.suggestions.flatMap((s: { actions: Array<{ draft?: { eventId?: string; title: string; startAt: string } }> }) => s.actions.flatMap((a) => a.draft ?? []));
    expect(drafts.map((d: { title: string }) => d.title).sort()).toEqual(['Lecture', 'Visite']);
    expect(drafts.find((d: { title: string }) => d.title === 'Lecture').eventId).toBe(free.body.id);
    const stored = await prisma.calendarEvent.findUniqueOrThrow({ where: { id: free.body.id } });
    expect(stored.startAt.toISOString()).toBe(at(14, 30));
    expect(await prisma.calendarEvent.count({ where: { userId: u.userId } })).toBe(3);
  });

  it('brouillons : sortie acceptée absente du planning, démarche au titre neutre', async () => {
    const u = await newUser();
    await groupOutingFor(u, 'Brunch');
    await u.post('/api/v1/admin/cases', { kind: 'AAH', status: 'TO_PREPARE' });
    const c = (await u.get('/api/v1/admin/cases')).body.items[0];
    await u.post(`/api/v1/admin/cases/${c.id}/deadlines`, { label: 'Envoyer le dossier', dueOn: DAY });
    await u.patch('/api/v1/copilot/settings', { permissions: { together: true, admin: true } });
    const get = async () => (await u.get(`/api/v1/copilot/briefing?date=${DAY}`)).body.suggestions.flatMap((s: { actions: Array<{ draft?: { title: string; startAt: string; endAt: string } }> }) => s.actions.flatMap((a) => a.draft ?? []));
    const drafts = await get();
    expect(drafts.map((d: { title: string }) => d.title)).toContain('Brunch');
    const admin = drafts.find((d: { title: string }) => d.title === 'Temps pour une démarche');
    expect(new Date(admin.endAt).getTime() - new Date(admin.startAt).getTime()).toBe(30 * 60_000);
    // Une fois ajoutée par la personne, la sortie n'est plus proposée.
    const brunch = drafts.find((d: { title: string }) => d.title === 'Brunch');
    await u.post('/api/v1/calendar', { title: brunch.title, category: 'PERSONAL', startAt: brunch.startAt, endAt: brunch.endAt });
    expect((await get()).map((d: { title: string }) => d.title)).not.toContain('Brunch');
  });

  it('Admin autorisé : échéances dans le résumé, sans numéro de dossier', async () => {
    const u = await newUser();
    const today = new Date().toISOString().slice(0, 10);
    await u.post('/api/v1/admin/cases', { kind: 'RQTH', status: 'SUBMITTED', submittedOn: today, reference: 'SECRET-99' });
    const c = (await u.get('/api/v1/admin/cases')).body.items[0];
    await u.post(`/api/v1/admin/cases/${c.id}/deadlines`, { label: 'Envoyer la photo', dueOn: today });
    await u.patch('/api/v1/copilot/settings', { permissions: { admin: true } });
    const b = await u.get('/api/v1/copilot/briefing');
    expect(b.body.modulesUsed).toContain('admin');
    expect(JSON.stringify(b.body)).toContain('Envoyer la photo');
    expect(JSON.stringify(b.body)).not.toContain('SECRET-99');
  });
});

describe('Freedom Copilot 3.0 — mémoire et dialogue', () => {
  it('« retiens que » ajoute un souvenir modifiable ; couper la mémoire efface tout', async () => {
    const u = await newUser();
    const m = await u.post('/api/v1/assistant/messages', { message: 'Retiens que je préfère les sorties en début de soirée' });
    expect(m.status).toBe(201);
    expect(m.body.tool).toBe('memory');
    const list = await u.get('/api/v1/copilot/memory');
    expect(list.body.items).toHaveLength(1);
    expect(list.body.items[0].content).toBe('je préfère les sorties en début de soirée');
    const raw = await prisma.$queryRaw<Array<{ content: string }>>`SELECT content FROM "CopilotMemory" WHERE "userId" = ${u.userId}`;
    expect(raw[0].content).not.toContain('soirée');
    const id = list.body.items[0].id;
    expect((await u.patch(`/api/v1/copilot/memory/${id}`, { content: 'sorties vers 19 h' })).body.content).toBe('sorties vers 19 h');
    await u.post('/api/v1/assistant/messages', { message: 'Souviens-toi que j’évite les escaliers' });
    expect((await u.get('/api/v1/copilot/memory')).body.items.find((i: { kind: string }) => i.kind === 'AVOID')).toBeTruthy();
    await u.patch('/api/v1/copilot/settings', { memoryOn: false });
    expect((await u.get('/api/v1/copilot/memory')).body.items).toEqual([]);
    expect((await u.post('/api/v1/copilot/memory', { content: 'test' })).status).toBe(409);
    const refused = await u.post('/api/v1/assistant/messages', { message: 'Retiens que j’aime le jazz' });
    expect(refused.body.reply.content).toMatch(/désactivée/);
  });

  it('isolation de la mémoire entre comptes', async () => {
    const a = await newUser(), b = await newUser();
    const m = await a.post('/api/v1/copilot/memory', { content: 'Mon souvenir' });
    expect((await b.patch(`/api/v1/copilot/memory/${m.body.id}`, { content: 'piraté' })).status).toBe(404);
    await b.del(`/api/v1/copilot/memory/${m.body.id}`);
    expect((await a.get('/api/v1/copilot/memory')).body.items).toHaveLength(1);
    expect((await b.get('/api/v1/copilot/memory')).body.items).toEqual([]);
  });

  it('démarches : refus poli sans permission, résumé avec permission', async () => {
    const u = await newUser();
    await u.post('/api/v1/admin/cases', { kind: 'CMI', status: 'TO_PREPARE' });
    const no = await u.post('/api/v1/assistant/messages', { message: 'Où en sont mes démarches ?' });
    expect(no.body.reply.content).toMatch(/pas accès/);
    await u.patch('/api/v1/copilot/settings', { permissions: { admin: true } });
    const yes = await u.post('/api/v1/assistant/messages', { message: 'Où en sont mes démarches ?' });
    expect(yes.body.reply.content).toMatch(/1 démarche/);
    expect(yes.body.reply.payload).toEqual({ type: 'action', label: 'Ouvrir mes démarches', route: '/admin' });
  });

  it('planning non autorisé : le résumé de journée est refusé', async () => {
    const u = await newUser();
    await u.patch('/api/v1/copilot/settings', { permissions: { life: false } });
    const r = await u.post('/api/v1/assistant/messages', { message: 'Résume ma journée' });
    expect(r.body.reply.content).toMatch(/pas autorisé le Copilot à lire votre planning/);
  });
});
