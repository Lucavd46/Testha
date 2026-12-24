import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { app } from './helpers';

/** Liste les routes réellement montées dans Express (méthode + chemin au format OpenAPI). */
function expressRoutes(): string[] {
  const out: string[] = [];
  const walk = (stack: any[], prefix: string) => {
    for (const l of stack) {
      if (l.route) {
        for (const m of Object.keys(l.route.methods)) {
          const p = `${prefix}${l.route.path}`.replace(/\/$/, '').replace(/:(\w+)/g, '{$1}');
          out.push(`${m.toUpperCase()} ${p || '/'}`);
        }
      } else if (l.name === 'router' && l.handle.stack) {
        let src: string = l.regexp.source.replace('^\\', '').replace('\\/?(?=\\/|$)', '').replace(/\\\//g, '/');
        // Routeur monté sans chemin (app.use(router)) : préfixe vide.
        if (src.startsWith('/?(?=')) src = '';
        walk(l.handle.stack, prefix + (src === '^' || src === '' ? '' : src.startsWith('/') ? src : `/${src}`));
      }
    }
  };
  walk((app as any)._router.stack, '');
  return [...new Set(out)].sort();
}

describe('OpenAPI', () => {
  it('est servie sans authentification et bien formée', async () => {
    const r = await request(app).get('/api/v1/openapi.json');
    expect(r.status).toBe(200);
    expect(r.body.openapi).toBe('3.1.0');
    expect(r.body.components.securitySchemes.bearer.scheme).toBe('bearer');
    const ids = new Set<string>();
    for (const [p, ops] of Object.entries<any>(r.body.paths)) {
      expect(p.startsWith('/')).toBe(true);
      for (const op of Object.values<any>(ops)) {
        expect(op.summary.length).toBeGreaterThan(5);
        expect(ids.has(op.operationId)).toBe(false);
        ids.add(op.operationId);
        // Chaque paramètre de chemin est déclaré.
        for (const m of p.matchAll(/\{(\w+)\}/g)) expect(op.parameters.some((x: any) => x.in === 'path' && x.name === m[1])).toBe(true);
      }
    }
    // Les schémas de requête viennent des schémas Zod réels.
    const reg = r.body.paths['/api/v1/auth/register'].post.requestBody.content['application/json'].schema;
    expect(reg.required).toContain('email');
    const prof = r.body.paths['/api/v1/me/profile'].patch.requestBody.content['application/json'].schema;
    expect(prof.properties.timeZone).toBeTruthy();
    expect(prof.properties.sensitive.properties.essentialNeeds).toBeTruthy();
    expect(prof.properties.sensitive.properties.homeStopId).toBeTruthy();
  });

  it('documente chaque route Express, et rien de plus', async () => {
    const spec = (await request(app).get('/api/v1/openapi.json')).body;
    const documented = Object.entries<any>(spec.paths)
      .flatMap(([p, ops]) => Object.keys(ops).map((m) => `${m.toUpperCase()} ${p}`))
      .sort();
    expect(documented).toEqual(expressRoutes());
  });
});
