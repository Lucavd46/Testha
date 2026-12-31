import { randomUUID } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { app, newUser, needsConsent, type TestUser } from './helpers';

/**
 * F30 : contrats de l'API, tirés de la spécification servie par l'application. Une route ajoutée demain est vérifiée sans toucher à ce fichier.
 * `p2.openapi.test.ts` garantit déjà que chaque route montée est documentée, et rien de plus.
 */
type Op = { method: 'get' | 'post' | 'put' | 'patch' | 'delete'; path: string; op: any };
const ops = async (): Promise<Op[]> => {
  const spec = (await request(app).get('/api/v1/openapi.json')).body;
  return Object.entries<any>(spec.paths).flatMap(([path, x]) => Object.entries<any>(x).map(([method, op]) => ({ method: method as Op['method'], path, op })));
};
// Une route publique le dit elle-même (`security: []`) ; toutes les autres exigent un compte.
const isPrivate = (o: Op) => !Array.isArray(o.op.security) || o.op.security.length > 0;
const fill = (path: string) => path.replace(/\{(\w+)\}/g, (_m, name) => (name === 'date' ? '2027-01-15' : randomUUID()));
const label = (o: Op) => `${o.method.toUpperCase()} ${o.path}`;

describe('F30 — contrats de l’API', () => {
  it('sans connexion, ou avec un jeton invalide, chaque route privée répond 401 et rien d’autre', async () => {
    const all = (await ops()).filter(isPrivate), wrong: string[] = [];
    expect(all.length).toBeGreaterThan(150);
    for (const o of all) for (const token of [null, 'Bearer faux.jeton.fictif']) {
      const r = request(app)[o.method](fill(o.path));
      if (token) r.set('authorization', token);
      const x = o.method === 'get' ? await r : await r.send({});
      if (x.status !== 401 || typeof x.body?.error?.code !== 'string') wrong.push(`${label(o)} : ${x.status}`);
    }
    expect(wrong).toEqual([]);
  }, 60_000);

  it('identifiants inconnus et corps faux : une erreur lisible, jamais une panne ni un succès', async () => {
    const all = (await ops()).filter(isPrivate), wrong: string[] = [];
    let u: TestUser | null = null;
    const user = async () => { u ??= await newUser(); await u.patch('/api/v1/me/profile', { ...needsConsent }); return u; };
    for (const o of all) {
      const schema = o.op.requestBody?.content?.['application/json']?.schema;
      const names: string[] = schema?.required ?? [];
      // Un tableau à la place d'un objet, puis chaque champ obligatoire du mauvais type.
      const bodies: unknown[] = o.method === 'get' ? [undefined] : schema ? [[1, 2], Object.fromEntries(names.map((n) => [n, { faux: true }]))] : [{}];
      for (const body of bodies) {
        const who = await user();
        const r = request(app)[o.method](fill(o.path)).set('authorization', `Bearer ${who.token}`);
        const x = body === undefined ? await r : await r.send(body as object);
        const mustFail = (schema && (Array.isArray(body) || names.length > 0)) || (o.path.includes('{') && o.method === 'get');
        if (x.status >= 500 || (mustFail && x.status < 400)) wrong.push(`${label(o)} ${JSON.stringify(body)?.slice(0, 60)} : ${x.status} ${JSON.stringify(x.body).slice(0, 120)}`);
        // Une erreur a toujours un code et un message en français, sans détail technique.
        if (x.status >= 400 && !(typeof x.body?.error?.code === 'string' && x.body.error.message && !/prisma|stack|at \//i.test(JSON.stringify(x.body)))) wrong.push(`${label(o)} : erreur illisible`);
        // Routes qui ferment la session ou le compte.
        if (/^(DELETE \/api\/v1\/me$|POST .*logout|.*sessions|.*password)/.test(label(o))) u = null;
      }
    }
    expect(wrong).toEqual([]);
  }, 100_000);
});
