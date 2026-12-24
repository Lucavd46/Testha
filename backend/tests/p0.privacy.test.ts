import { afterEach, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { setProviderForTests } from '../src/modules/assistant/providers';
import type { LlmMessage } from '../src/modules/assistant/providers/types';
import { containsHealthData, filterHistory, redact } from '../src/modules/assistant/privacy';
import { purgeOldConversations } from '../src/modules/assistant/retention';
import { config } from '../src/config';
import { newUser, withWheelchairProfile } from './helpers';

/** Faux fournisseur : capture exactement ce qui serait envoyé à l'extérieur. */
function captureProvider() {
  const calls: Array<{ system: string; messages: LlmMessage[] }> = [];
  setProviderForTests({ name: 'fake', generate: async (input) => (calls.push(input), 'Réponse du modèle.') });
  return calls;
}
const GENERAL = 'Quelle est la différence entre un musée et une galerie ?';

afterEach(() => setProviderForTests(undefined));

describe('P0 — chiffrement au repos', () => {
  it('événements, conversations, messages et plans sont chiffrés en base et lisibles via l’API', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const e = await u.post('/api/v1/calendar', { title: 'Kiné Dr Martin', category: 'CARE', startAt: '2027-02-01T09:00:00Z', endAt: '2027-02-01T10:00:00Z', notes: 'Séance genou', location: '12 rue des Lilas' });
    expect(e.body.title).toBe('Kiné Dr Martin');
    const m = await u.post('/api/v1/assistant/messages', { message: 'Bonjour, je suis Camille' });
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'cinéma samedi prochain à 20h' })).body;
    expect(plan.content.steps).toHaveLength(8);

    const [ev] = await prisma.$queryRaw<any[]>`SELECT title, notes, location FROM "CalendarEvent" WHERE id = ${e.body.id}`;
    for (const v of [ev.title, ev.notes, ev.location]) expect(v).toMatch(/^v1\./);
    const msgs = await prisma.$queryRaw<any[]>`SELECT content FROM "ChatMessage" WHERE "conversationId" = ${m.body.conversationId}`;
    expect(msgs.every((x) => x.content.startsWith('v1.'))).toBe(true);
    const [conv] = await prisma.$queryRaw<any[]>`SELECT title FROM "Conversation" WHERE id = ${m.body.conversationId}`;
    expect(conv.title).toMatch(/^v1\./);
    const [p] = await prisma.$queryRaw<any[]>`SELECT intent, title, content::text AS content FROM "Plan" WHERE id = ${plan.id}`;
    expect(p.intent).toMatch(/^v1\./);
    expect(p.title).toMatch(/^v1\./);
    expect(p.content).not.toContain('Lucioles');

    const conv2 = await u.get(`/api/v1/assistant/conversations/${m.body.conversationId}`);
    expect(conv2.body.messages[0].content).toBe('Bonjour, je suis Camille');
    expect((await u.get(`/api/v1/planner/plans/${plan.id}`)).body.content.place.name).toBe(plan.content.place.name);
  });

  it('les valeurs héritées en clair restent lisibles', async () => {
    const u = await newUser();
    await prisma.$executeRaw`INSERT INTO "CalendarEvent" (id, "userId", title, category, "startAt", "endAt", "isFixed", "createdAt", "updatedAt")
      VALUES (gen_random_uuid(), ${u.userId}, 'Ancien événement', 'PERSONAL', '2027-02-02T09:00:00Z', '2027-02-02T10:00:00Z', false, now(), now())`;
    const r = await u.get('/api/v1/calendar?from=2027-02-02T00:00:00Z&to=2027-02-03T00:00:00Z');
    expect(r.body.events[0].title).toBe('Ancien événement');
  });
});

describe('P0 — IA externe', () => {
  it('sans consentement : aucun appel externe', async () => {
    const calls = captureProvider();
    const u = await newUser();
    const r = await u.post('/api/v1/assistant/messages', { message: GENERAL });
    expect(r.body.engine).toBe('local');
    expect(calls).toHaveLength(0);
  });

  it('avec consentement : contexte minimal, identifiants masqués, aucun besoin ni nom transmis', async () => {
    const calls = captureProvider();
    const u = await newUser({ displayName: 'Camille Durand' });
    await withWheelchairProfile(u);
    await u.patch('/api/v1/me/profile', { aiExternalConsent: true });
    const r = await u.post('/api/v1/assistant/messages', { message: `${GENERAL} Écrivez-moi à camille@exemple.fr ou au 06 12 34 56 78.` });
    expect(r.body.engine).toBe('fake');
    expect(calls).toHaveLength(1);
    const sent = JSON.stringify(calls[0]);
    expect(sent).not.toContain('camille@exemple.fr');
    expect(sent).not.toContain('06 12 34 56 78');
    expect(sent).not.toContain('Camille');
    expect(sent).not.toMatch(/step_free|accessible_toilet|wide_door|electric_wheelchair/);
    expect(sent).toContain('[e-mail masqué]');
  });

  it('un message contenant des données de santé n’est jamais envoyé', async () => {
    const calls = captureProvider();
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { aiExternalConsent: true });
    const r = await u.post('/api/v1/assistant/messages', { message: 'Mon épilepsie me fatigue, une idée de lecture ?' });
    expect(r.body.engine).toBe('local');
    expect(r.body.reply.content).toContain('informations de santé');
    expect(calls).toHaveLength(0);
  });

  it('P2 : une conversation contenant une donnée de santé reste entièrement locale', async () => {
    const calls = captureProvider();
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { aiExternalConsent: true });
    const first = await u.post('/api/v1/assistant/messages', { message: 'Mon diabète est difficile en ce moment, une idée de lecture ?' });
    const cid = first.body.conversationId;
    for (let i = 0; i < 3; i++) {
      const r = await u.post('/api/v1/assistant/messages', { conversationId: cid, message: `${GENERAL} (${i})` });
      expect(r.body.engine).toBe('local');
      expect(r.body.privacy.localOnly).toBe(true);
    }
    // Contamination : même les messages anodins qui suivent ne partent pas (ils peuvent faire référence au premier).
    expect(calls).toHaveLength(0);
  });

  it('l’historique transmis est borné et commence par l’utilisateur', async () => {
    const calls = captureProvider();
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { aiExternalConsent: true });
    const first = await u.post('/api/v1/assistant/messages', { message: GENERAL });
    const cid = first.body.conversationId;
    for (let i = 0; i < 5; i++) await u.post('/api/v1/assistant/messages', { conversationId: cid, message: `${GENERAL} (${i})` });
    const last = calls[calls.length - 1];
    expect(last.messages.length).toBeLessThanOrEqual(7);
    expect(last.messages[0].role).toBe('user');
  });

  it('budget quotidien : au-delà, bascule locale', async () => {
    const calls = captureProvider();
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { aiExternalConsent: true });
    const d = new Date();
    await prisma.aiUsage.create({ data: { userId: u.userId, day: new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate())), calls: config.AI_DAILY_CALLS_PER_USER } });
    const r = await u.post('/api/v1/assistant/messages', { message: GENERAL });
    expect(r.body.engine).toBe('local');
    expect(r.body.reply.content).toContain('quota');
    expect(calls).toHaveLength(0);
  });

  it('fonctions de filtrage', () => {
    expect(containsHealthData('mon traitement du soir')).toBe(true);
    expect(containsHealthData('un concert samedi')).toBe(false);
    expect(redact('IBAN FR76 3000 6000 0112 3456 7890 189 et sécu 1 85 05 78 006 084 36')).not.toMatch(/FR76|006 084/);
    expect(redact('J’habite 12 rue des Lilas, Nancy')).toContain('[adresse masquée]');
    const h = filterHistory(Array.from({ length: 20 }, (_, i) => ({ role: i % 2 ? 'assistant' : 'user', content: `m${i}` }) as LlmMessage));
    expect(h.length).toBeLessThanOrEqual(6);
  });
});

describe('P0 — rétention', () => {
  it('supprime les conversations inactives au-delà de la durée de conservation', async () => {
    const u = await newUser();
    const old = await u.post('/api/v1/assistant/messages', { message: 'Bonjour' });
    const recent = await u.post('/api/v1/assistant/messages', { message: 'Salut' });
    await prisma.$executeRaw`UPDATE "Conversation" SET "updatedAt" = now() - interval '200 days' WHERE id = ${old.body.conversationId}`;
    expect(await purgeOldConversations()).toBeGreaterThanOrEqual(1);
    expect((await u.get(`/api/v1/assistant/conversations/${old.body.conversationId}`)).status).toBe(404);
    expect((await u.get(`/api/v1/assistant/conversations/${recent.body.conversationId}`)).status).toBe(200);
  });
});
