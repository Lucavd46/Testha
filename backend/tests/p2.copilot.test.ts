import { afterEach, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { setProviderForTests } from '../src/modules/assistant/providers';
import type { ToolCapableProvider } from '../src/modules/assistant/providers/types';
import { classifySensitivity } from '../src/modules/assistant/sensitivity';
import { TOOLS, toolSchemasForModel } from '../src/modules/assistant/tools';
import { newUser, withWheelchairProfile, type TestUser } from './helpers';

const tag = `C${Date.now()}`;
const inDays = (n: number, h = 20) => {
  const d = new Date(Date.now() + n * 86400_000);
  d.setHours(h, 0, 0, 0);
  return d;
};
let eventId = '';

beforeAll(async () => {
  eventId = (
    await prisma.cultureEvent.create({
      data: { source: 'test', sourceId: `${tag}-e`, license: 'test', title: `Concert ${tag} Zébulon Trio`, types: ['Concert'], city: 'Nancy', lat: 48.693, lon: 6.1794, startDate: inDays(4), allDay: false },
    })
  ).id;
});
afterEach(() => setProviderForTests(undefined));

async function say(u: TestUser, message: string, conversationId?: string) {
  const r = await u.post('/api/v1/assistant/messages', { message, conversationId });
  expect(r.status).toBe(201);
  return r.body;
}

describe('Freedom Copilot — dialogue local multi-tours', () => {
  it('pose les questions manquantes puis crée un brouillon', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const a = await say(u, 'Organise-moi une sortie');
    expect(a.reply.payload.type).toBe('question');
    expect(a.reply.payload.quickReplies).toContain('Un restaurant');
    const b = await say(u, 'Un restaurant', a.conversationId);
    expect(b.reply.payload.type).toBe('question');
    expect(b.reply.content).toMatch(/quel jour/i);
    const c = await say(u, 'Samedi prochain', a.conversationId);
    expect(c.reply.payload.type).toBe('plan');
    expect(c.tool).toBe('create_plan_draft');
    const plan = await prisma.plan.findUniqueOrThrow({ where: { id: c.reply.payload.planId } });
    expect(plan.status).toBe('DRAFT');
    // Modification du brouillon au message suivant : « plutôt dimanche ».
    const d = await say(u, 'plutôt dimanche', a.conversationId);
    expect(d.tool).toBe('propose_plan_change');
    expect(d.reply.payload.planId).toBe(plan.id);
    // Depuis F13 : un aperçu d'abord, puis une application demandée explicitement.
    expect((await prisma.plan.findUniqueOrThrow({ where: { id: plan.id } })).date).toEqual(plan.date);
    expect((await say(u, 'applique', a.conversationId)).reply.payload.type).toBe('plan');
    const after = await prisma.plan.findUniqueOrThrow({ where: { id: plan.id } });
    expect(after.status).toBe('DRAFT');
    expect(new Date(after.date).getDay()).toBe(0);
  });

  it('événements réels, référence « le 1 », brouillon d’événement', async () => {
    const u = await newUser();
    const a = await say(u, `Quels concerts ${tag} Zébulon ?`);
    expect(a.tool).toBe('search_events');
    expect(a.reply.payload.events.map((e: any) => e.id)).toEqual([eventId]);
    const b = await say(u, 'organise le 1', a.conversationId);
    expect(b.reply.payload.type).toBe('plan');
    const plan = await prisma.plan.findUniqueOrThrow({ where: { id: b.reply.payload.planId } });
    expect((plan.content as any).cultureEvent.id).toBe(eventId);
    expect(plan.status).toBe('DRAFT');
  });

  it('lieux : « pourquoi ce score pour le 1 » explique le Freedom Score', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const a = await say(u, 'Trouve-moi un restaurant accessible à Paris');
    expect(a.reply.payload.type).toBe('places');
    const first = a.reply.payload.places[0];
    const b = await say(u, 'le deuxième', a.conversationId);
    expect(b.reply.payload.type).toBe('question');
    const c = await say(u, 'pourquoi ce score pour le 1 ?', a.conversationId);
    expect(c.tool).toBe('explain_score');
    expect(c.reply.payload.placeId).toBe(first.id);
    expect(c.reply.content).toMatch(/Confiance/);
  });

  it('scénarios comparés sans rien enregistrer, puis choix « le scénario 2 »', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const before = await prisma.plan.count({ where: { userId: u.userId } });
    const a = await say(u, 'Propose plusieurs options de restaurant à Paris samedi prochain');
    expect(a.tool).toBe('propose_scenarios');
    expect(a.reply.payload.scenarios.length).toBeGreaterThanOrEqual(1);
    expect(a.reply.payload.scenarios.length).toBeLessThanOrEqual(3);
    expect(await prisma.plan.count({ where: { userId: u.userId } })).toBe(before);
    if (a.reply.payload.scenarios.length >= 2) {
      const b = await say(u, 'le scénario 2', a.conversationId);
      expect(b.reply.payload.type).toBe('plan');
      const p = await prisma.plan.findUniqueOrThrow({ where: { id: b.reply.payload.planId } });
      expect((p.content as any).place.placeId).toBe(a.reply.payload.scenarios[1].placeId);
    }
  });

  it('ne réserve jamais, ne déplace jamais un soin', async () => {
    const u = await newUser();
    const a = await say(u, `Quels concerts ${tag} Zébulon ?`);
    const before = await prisma.plan.count({ where: { userId: u.userId } });
    const b = await say(u, 'Réserve-moi des billets pour le 1', a.conversationId);
    expect(b.reply.content).toMatch(/ne réserve/);
    expect(b.reply.payload).toBeNull();
    expect(await prisma.plan.count({ where: { userId: u.userId } })).toBe(before);
    const c = await say(u, 'Déplace ma séance de kiné à demain soir');
    expect(c.reply.payload.type).toBe('safety');
    expect(c.reply.payload.category).toBe('medical');
  });

  it('contexte chiffré en base, historique supprimable', async () => {
    const u = await newUser();
    const a = await say(u, `Quels concerts ${tag} Zébulon ?`);
    const [row] = await prisma.$queryRaw<any[]>`SELECT "contextEnc" FROM "Conversation" WHERE id = ${a.conversationId}`;
    expect(row.contextEnc).toMatch(/^v1\./);
    expect(row.contextEnc).not.toContain('Zébulon');
    const list = await u.get('/api/v1/assistant/conversations');
    expect(list.body.items[0].contextEnc).toBeUndefined();
    expect((await u.del('/api/v1/assistant/conversations')).status).toBe(204);
    expect((await u.get('/api/v1/assistant/conversations')).body.items).toHaveLength(0);
  });
});

describe('Freedom Copilot — confidentialité', () => {
  it('classification au-delà des mots-clés', () => {
    const yes = [
      'Je prends 50 mg le soir',
      'rdv chez le neurologue jeudi',
      'mon auxiliaire de vie arrive à 18h',
      "j'ai une sclérose, je fatigue vite",
      'mal au dos depuis hier',
      'je suis musulmane, un resto halal ?',
      'je vote pour les écologistes',
      'mon copain est trans',
      'né le 12/03/1990',
      'sous curatelle depuis 2020',
    ];
    const no = ['un concert samedi', 'un restaurant au sud de Nancy', 'quels spectacles ce week-end ?', 'trajet vers la place Stanislas', 'le 2 me plaît'];
    for (const m of yes) expect(classifySensitivity(m).sensitive, m).toBe(true);
    for (const m of no) expect(classifySensitivity(m).sensitive, m).toBe(false);
  });

  it('modèle externe avec outils : sorties minimisées, brouillon seulement, aucun outil de réservation', async () => {
    const schemas = toolSchemasForModel();
    const names = schemas.map((s) => s.name);
    expect(names).not.toContain('explain_score');
    expect(names).not.toContain('plan_journey');
    expect(TOOLS.map((t) => t.name).some((n) => /book|reserv|confirm|pay|calendar/.test(n))).toBe(false);

    const sent: unknown[] = [];
    const provider: ToolCapableProvider = {
      name: 'fake-tools',
      generate: async () => 'non utilisé',
      generateWithTools: async ({ onTool, messages }) => {
        sent.push(messages);
        sent.push(await onTool('search_places', { city: 'Paris', categories: ['RESTAURANT'] }));
        sent.push(await onTool('create_plan_draft', { request: 'restaurant à Paris samedi prochain à 20h' }));
        return 'Voici un brouillon.';
      },
    };
    setProviderForTests(provider);
    const u = await newUser();
    await withWheelchairProfile(u);
    await u.patch('/api/v1/me/profile', { aiExternalConsent: true });
    const r = await say(u, 'Quelle est la différence entre un bistrot et une brasserie ?');
    expect(r.engine).toBe('fake-tools');
    expect(r.reply.payload.type).toBe('plan');
    const json = JSON.stringify(sent);
    // Ni besoins, ni score personnel, ni nom.
    expect(json).not.toMatch(/step_free_entrance|accessible_toilet|wide_door|needs(?!_confirmation)|Testeur/);
    const plan = await prisma.plan.findUniqueOrThrow({ where: { id: r.reply.payload.planId } });
    expect(plan.status).toBe('DRAFT');
  });

  it('une donnée sensible bloque le modèle externe pour toute la conversation', async () => {
    let calls = 0;
    setProviderForTests({ name: 'fake', generate: async () => (calls++, 'x') });
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { aiExternalConsent: true });
    const a = await say(u, 'Je prends 50 mg le soir, ça change quoi pour sortir ?');
    expect(a.privacy.localOnly).toBe(true);
    expect(a.privacy.categories).toContain('health');
    const b = await say(u, 'Quelle est la différence entre un bistrot et une brasserie ?', a.conversationId);
    expect(b.engine).toBe('local');
    expect(calls).toBe(0);
    // Nouvelle conversation, message anodin : le modèle est autorisé.
    const c = await say(u, 'Quelle est la différence entre un bistrot et une brasserie ?');
    expect(c.engine).toBe('fake');
    expect(calls).toBe(1);
  });
});
