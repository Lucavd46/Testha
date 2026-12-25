import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { prisma } from '../src/lib/prisma';
import { app, newUser, withWheelchairProfile, grantNeeds } from './helpers';

const content = {
  identity: { firstName: 'Camille' },
  mobility: { modes: ['electric_wheelchair'], details: 'Mon fauteuil fait 70 cm de large' },
  access: { needs: ['step_free_entrance', 'accessible_toilet'] },
  support: { needs: ['companion_present'] },
  communication: { prefs: ['speak_to_me_directly', 'give_me_time'], languages: ['Français', 'LSF'] },
  practical: { items: [{ label: 'Contact', value: 'Mon accompagnant : <b>Sam</b>' }] },
};
const tokenOf = (url: string) => url.split('/p/')[1];

describe('Freedom Pass — carte de besoins', () => {
  it('vide par défaut ; les suggestions du profil ne sont jamais appliquées seules', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const g = await u.get('/api/v1/pass');
    expect(g.status).toBe(200);
    expect(g.body.updatedAt).toBeNull();
    expect(g.body.content.access.needs).toEqual([]);
    const s = await u.get('/api/v1/pass/suggestions');
    expect(s.body.access.needs).toContain('step_free_entrance');
    expect((await u.get('/api/v1/pass')).body.content.access.needs).toEqual([]);
    expect(await prisma.freedomPass.count({ where: { userId: u.userId } })).toBe(0);
  });

  it('enregistrée chiffrée ; aperçu limité aux rubriques choisies', async () => {
    const u = await newUser();
    await grantNeeds(u);
    const p = await u.put('/api/v1/pass', content);
    expect(p.status).toBe(200);
    expect(p.body.warnings).toEqual([]);
    const raw = await prisma.freedomPass.findUniqueOrThrow({ where: { userId: u.userId } });
    expect(raw.contentEnc).not.toContain('Camille');
    const prev = await u.post('/api/v1/pass/preview', { sections: ['access', 'communication'] });
    expect(prev.status).toBe(200);
    expect(prev.body.rendered.map((s: any) => s.key)).toEqual(['access', 'communication']);
    expect(prev.body.rendered[0].lines).toEqual(['Une entrée sans marche', 'Des toilettes accessibles']);
    expect(prev.body.rendered[1].lines).toContain('Langues : Français, LSF');
    expect(JSON.stringify(prev.body)).not.toContain('Camille');
    expect((await u.post('/api/v1/pass/preview', { sections: [] })).status).toBe(400);
    expect((await u.put('/api/v1/pass', { ...content, diagnosis: 'x' })).body.content.diagnosis).toBeUndefined();
  });

  it('texte ressemblant à une donnée de santé : signalé, partage refusé sans confirmation explicite', async () => {
    const u = await newUser();
    await grantNeeds(u);
    const p = await u.put('/api/v1/pass', { ...content, communication: { prefs: [], details: "J'ai une sclérose en plaques, je fatigue vite" } });
    expect(p.body.warnings).toEqual([{ section: 'communication', field: 'details', categories: ['health'] }]);
    const prev = await u.post('/api/v1/pass/preview', { sections: ['communication'] });
    expect(prev.body.warnings).toHaveLength(1);
    // Rubrique non concernée : partage direct possible.
    expect((await u.post('/api/v1/pass/shares', { sections: ['access'] })).status).toBe(201);
    const refused = await u.post('/api/v1/pass/shares', { sections: ['access', 'communication'] });
    expect(refused.status).toBe(409);
    expect(refused.body.error.code).toBe('sensitive_content');
    expect(refused.body.error.details.warnings[0].section).toBe('communication');
    const ok = await u.post('/api/v1/pass/shares', { sections: ['access', 'communication'], acknowledgeSensitive: true });
    expect(ok.status).toBe(201);
  });

  it('QR temporaire : contenu figé, page publique échappée, expiration par défaut 30 min, révocation immédiate', async () => {
    const u = await newUser();
    await grantNeeds(u);
    await u.put('/api/v1/pass', content);
    expect((await u.post('/api/v1/pass/shares', { sections: ['identity'], expiresInMinutes: 2 })).status).toBe(400);
    const before = Date.now();
    const s = await u.post('/api/v1/pass/shares', { sections: ['identity', 'access', 'practical'], label: 'Cinéma' });
    expect(s.status).toBe(201);
    const exp = new Date(s.body.expiresAt).getTime();
    expect(exp - before).toBeGreaterThan(29 * 60_000);
    expect(exp - before).toBeLessThan(31 * 60_000);
    const token = tokenOf(s.body.url);
    const pub = await request(app).get(`/api/v1/public/pass/${token}`);
    expect(pub.status).toBe(200);
    expect(pub.body.sections.map((x: any) => x.key)).toEqual(['identity', 'access', 'practical']);
    expect(JSON.stringify(pub.body)).not.toMatch(/fauteuil|speak|LSF/);
    const html = await request(app).get(`/p/${token}`);
    expect(html.status).toBe(200);
    expect(html.headers['cache-control']).toBe('no-store');
    expect(html.text).toContain('Camille');
    expect(html.text).toContain('&lt;b&gt;Sam&lt;/b&gt;');
    expect(html.text).not.toContain('<b>Sam</b>');
    // Une modification ultérieure de la carte n'est pas diffusée par un lien existant.
    await u.put('/api/v1/pass', { ...content, identity: { firstName: 'Autre' } });
    expect((await request(app).get(`/api/v1/public/pass/${token}`)).body.sections[0].lines).toEqual(['Camille']);
    const list = (await u.get('/api/v1/pass/shares')).body.items;
    expect(list[0]).toMatchObject({ id: s.body.id, state: 'active', label: 'Cinéma', accessCount: 3 });
    expect((await u.del(`/api/v1/pass/shares/${s.body.id}`)).status).toBe(204);
    const gone = await request(app).get(`/p/${token}`);
    expect(gone.status).toBe(410);
    expect(gone.text).toContain('révoqué');
    const row = await prisma.shareLink.findUniqueOrThrow({ where: { id: s.body.id } });
    expect(row.snapshotEnc).toBeNull();
    expect((await u.get('/api/v1/pass/shares')).body.items[0].state).toBe('revoked');
  });

  it('expiration : 410 et contenu figé effacé ; suppression de la carte révoque tout', async () => {
    const u = await newUser();
    await grantNeeds(u);
    await u.put('/api/v1/pass', content);
    const s = await u.post('/api/v1/pass/shares', { sections: ['access'] });
    await prisma.shareLink.update({ where: { id: s.body.id }, data: { expiresAt: new Date(Date.now() - 1) } });
    const r = await request(app).get(`/api/v1/public/pass/${tokenOf(s.body.url)}`);
    expect(r.status).toBe(410);
    expect(r.body.error.code).toBe('share_expired');
    expect((await prisma.shareLink.findUniqueOrThrow({ where: { id: s.body.id } })).snapshotEnc).toBeNull();
    const s2 = await u.post('/api/v1/pass/shares', { sections: ['access'] });
    expect((await u.del('/api/v1/pass')).status).toBe(204);
    expect((await request(app).get(`/api/v1/public/pass/${tokenOf(s2.body.url)}`)).status).toBe(410);
    expect((await u.post('/api/v1/pass/shares', { sections: ['access'] })).status).toBe(400); // carte vide
  });

  it('effacer les informations sensibles efface aussi la carte et révoque ses partages', async () => {
    const u = await newUser();
    await grantNeeds(u);
    await u.put('/api/v1/pass', content);
    const s = await u.post('/api/v1/pass/shares', { sections: ['access'] });
    expect((await u.del('/api/v1/me/profile/sensitive')).status).toBe(200);
    expect(await prisma.freedomPass.count({ where: { userId: u.userId } })).toBe(0);
    expect((await request(app).get(`/api/v1/public/pass/${tokenOf(s.body.url)}`)).status).toBe(410);
  });
});
