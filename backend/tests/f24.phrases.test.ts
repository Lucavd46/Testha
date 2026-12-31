import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { newUser, needsConsent } from './helpers';

/** F24 « Faire une demande d'aide avec très peu de gestes » : sauvegarde des phrases. Tout est fictif. */
const API = '/api/v1/phrases';
const p = (id: string, o: object = {}) => ({ id, text: `Phrase fictive ${id}`, label: null, home: false, hidden: false, ...o });
const body = (version: number, ...phrases: object[]) => ({ version, voice: 'ask', phrases });

describe('F24 — sauvegarde des phrases', () => {
  it('ordre gardé, conflit qui rend la copie actuelle, doublon refusé', async () => {
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { ...needsConsent });
    expect((await u.get(API)).body).toEqual({ version: 0, board: null });
    const one = await u.put(API, body(0, p('b', { home: true, hidden: true, label: 'Ascenseur' }), p('a')));
    expect([one.status, one.body.version, one.body.board.phrases.map((x: any) => x.id)]).toEqual([200, 1, ['b', 'a']]);
    for (const stale of [0, 7]) {
      const r = await u.put(API, body(stale, p('c')));
      expect([r.status, r.body.error.code, r.body.error.details.version, r.body.error.details.board.phrases.length]).toEqual([409, 'phrases_changed', 1, 2]);
    }
    expect((await u.put(API, body(1, p('a'), p('a')))).status).toBe(400);
    expect((await u.put(API, body(1, p('a', { text: '  ' })))).status).toBe(400);
    expect((await u.put(API, body(1, p('a')))).body.version).toBe(2);
  });
  it('accord exigé, chiffrées, isolées, exportées, effacées avec l’accord', async () => {
    const none = await newUser();
    expect((await none.put(API, body(0, p('a')))).body.error.code).toBe('needs_consent_required');
    const [u, other] = [await newUser(), await newUser()];
    await u.patch('/api/v1/me/profile', { ...needsConsent });
    await u.put(API, body(0, p('secret')));
    const [row] = await prisma.$queryRaw<{ content: object }[]>`SELECT content FROM "PhraseBoard" ORDER BY "createdAt" DESC LIMIT 1`;
    expect(Object.keys(row.content)).toEqual(['enc']);
    expect((await other.get(API)).body.board).toBeNull();
    expect((await u.get('/api/v1/me/export')).body.phrases.content.phrases[0].text).toBe('Phrase fictive secret');
    expect((await u.del('/api/v1/me/consents/needs')).status).toBeLessThan(300);
    expect((await u.get(API)).body).toEqual({ version: 0, board: null });
  });
});
