import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { importSnapshot, loadSnapshot, type Snapshot } from '../src/importers/pilot';
import { newUser } from './helpers';

function snap(ext: string, entrance: string, door = '90'): Snapshot {
  return {
    meta: { zone: 'test', sources: [], counts: {} },
    places: [
      {
        sourceName: 'acceslibre',
        externalId: ext,
        name: 'Café test import',
        category: 'BAR',
        address: '1 rue de Test',
        city: 'Nancy',
        latitude: 48.69,
        longitude: 6.18,
        license: 'Licence Ouverte 2.0',
        sourceUrl: `https://acceslibre.beta.gouv.fr/app/x/${ext}/`,
        sourceUpdatedAt: '2026-11-02T10:00:00Z',
        attributes: [
          { key: 'ENTRANCE_STEP_FREE', value: entrance, source: 'Acceslibre' },
          { key: 'DOOR_WIDTH_CM', value: door, source: 'Acceslibre' },
        ],
        photo: null,
      },
    ],
  };
}

describe('Import des données réelles (zone pilote)', () => {
  it('crée des lieux réels (jamais démo), déclarés, avec provenance ; ré-import idempotent', async () => {
    const ext = `t-${Date.now()}`;
    const s1 = await importSnapshot(snap(ext, 'yes'));
    expect(s1.created).toBe(1);
    const p = await prisma.place.findUniqueOrThrow({ where: { sourceName_externalId: { sourceName: 'acceslibre', externalId: ext } }, include: { attributes: true } });
    expect(p.isDemo).toBe(false);
    expect(p.origin).toBe('IMPORTED');
    expect(p.license).toBe('Licence Ouverte 2.0');
    expect(p.sourceUpdatedAt?.toISOString()).toBe('2026-11-02T10:00:00.000Z');
    expect(p.importedAt).not.toBeNull();
    expect(p.attributes.every((a) => a.status === 'DECLARED' && a.collectedAt === null)).toBe(true);
    const h1 = await prisma.attributeChange.count({ where: { placeId: p.id } });
    expect(h1).toBe(2);

    const s2 = await importSnapshot(snap(ext, 'yes'));
    expect(s2).toMatchObject({ created: 0, updated: 1, attributesChanged: 0, attributesUnchanged: 2 });
    expect(await prisma.attributeChange.count({ where: { placeId: p.id } })).toBe(2);
    expect(await prisma.place.count({ where: { sourceName: 'acceslibre', externalId: ext } })).toBe(1);
  });

  it('historise un changement de valeur de la source', async () => {
    const ext = `t-chg-${Date.now()}`;
    await importSnapshot(snap(ext, 'yes'));
    await importSnapshot(snap(ext, 'no'));
    const p = await prisma.place.findFirstOrThrow({ where: { externalId: ext } });
    const ch = await prisma.attributeChange.findMany({ where: { placeId: p.id, key: 'ENTRANCE_STEP_FREE' }, orderBy: { changedAt: 'asc' } });
    expect(ch.map((c) => [c.oldValue, c.newValue])).toEqual([[null, 'yes'], ['yes', 'no']]);
    expect(ch[1].cause).toBe('import:acceslibre');
  });

  it('information retirée par la source : redevient inconnue, une seule fois ; communauté et vérifié conservés', async () => {
    const ext = `t-ret-info-${Date.now()}`;
    const only = (...keys: string[]): Snapshot => { const s = snap(ext, 'yes'); return { ...s, places: s.places.map((p) => ({ ...p, attributes: p.attributes.filter((a) => keys.includes(a.key)) })) }; };
    await importSnapshot(snap(ext, 'yes'));
    const { id } = await prisma.place.findFirstOrThrow({ where: { externalId: ext } });
    await prisma.accessibilityAttribute.createMany({ data: [
      { placeId: id, key: 'ELEVATOR', value: 'yes', status: 'DECLARED', source: 'Communauté UNLIMITED (modérée)' },
      { placeId: id, key: 'ACCESSIBLE_TOILET', value: 'yes', status: 'VERIFIED', source: 'Acceslibre', verifiedAt: new Date() },
    ] });
    expect(await importSnapshot(only('DOOR_WIDTH_CM'))).toMatchObject({ attributesWithdrawn: 1, attributesUnchanged: 1, attributesChanged: 0 });
    expect(await importSnapshot(only('DOOR_WIDTH_CM'))).toMatchObject({ attributesWithdrawn: 0 });
    const attrs = Object.fromEntries((await prisma.accessibilityAttribute.findMany({ where: { placeId: id } })).map((a) => [a.key, [a.value, a.status]]));
    expect(attrs).toEqual({ ENTRANCE_STEP_FREE: [null, 'UNKNOWN'], DOOR_WIDTH_CM: ['90', 'DECLARED'], ELEVATOR: ['yes', 'DECLARED'], ACCESSIBLE_TOILET: ['yes', 'VERIFIED'] });
    const d = (await (await newUser()).get(`/api/v1/places/${id}`)).body;
    expect(d.attributes.find((a: any) => a.key === 'ENTRANCE_STEP_FREE')).toMatchObject({ value: null, status: 'UNKNOWN' });
    // Toujours un texte : l'application installée refuse une nouvelle valeur vide.
    expect(d.history[0]).toMatchObject({ key: 'ENTRANCE_STEP_FREE', oldValue: 'yes', newValue: 'inconnu', cause: 'import:acceslibre' });
    // Republiée : elle revient.
    expect(await importSnapshot(snap(ext, 'yes'))).toMatchObject({ attributesChanged: 1, attributesWithdrawn: 0 });
  });

  it("ne remplace jamais une information communautaire ou vérifiée ; la contradiction est signalée", async () => {
    const ext = `t-com-${Date.now()}`;
    await importSnapshot(snap(ext, 'yes', '90'));
    const p = await prisma.place.findFirstOrThrow({ where: { externalId: ext } });
    await prisma.accessibilityAttribute.update({ where: { placeId_key: { placeId: p.id, key: 'ENTRANCE_STEP_FREE' } }, data: { value: 'no', source: 'Communauté UNLIMITED (modérée)' } });
    await prisma.accessibilityAttribute.update({ where: { placeId_key: { placeId: p.id, key: 'DOOR_WIDTH_CM' } }, data: { value: '80', status: 'VERIFIED', verifiedAt: new Date() } });
    const s = await importSnapshot(snap(ext, 'yes', '90'));
    expect(s.communityKept).toBe(2);
    const attrs = await prisma.accessibilityAttribute.findMany({ where: { placeId: p.id } });
    const e = attrs.find((a) => a.key === 'ENTRANCE_STEP_FREE')!;
    const d = attrs.find((a) => a.key === 'DOOR_WIDTH_CM')!;
    expect([e.value, e.contested]).toEqual(['no', true]);
    expect([d.value, d.status, d.contested]).toEqual(['80', 'VERIFIED', true]);
  });

  it("l'instantané livré ne contient que des lieux réels sourcés et sous licence", () => {
    const s = loadSnapshot();
    expect(s.places.length).toBeGreaterThan(100);
    for (const p of s.places) {
      expect(['acceslibre', 'openstreetmap']).toContain(p.sourceName);
      expect(p.license).toMatch(/Licence Ouverte 2.0|ODbL/);
      expect(['Nancy', 'Vandœuvre-lès-Nancy']).toContain(p.city);
      for (const a of p.attributes) expect(a.value).not.toBe('');
      if (p.photo) expect(p.photo.license).toMatch(/CC BY|CC0|Public domain|Domaine public/);
    }
  });

  it('séparation stricte réel / fictif dans la recherche, provenance affichée', async () => {
    const ext = `t-sep-${Date.now()}`;
    await importSnapshot(snap(ext, 'yes'));
    const u = await newUser();
    const real = (await u.get('/api/v1/places?dataset=real&limit=200&city=Nancy')).body;
    expect(real.items.length).toBeGreaterThan(0);
    expect(real.items.every((p: any) => p.isDemo === false && p.provenance.kind === 'real')).toBe(true);
    const demo = (await u.get('/api/v1/places?dataset=demo&limit=200')).body;
    expect(demo.items.length).toBeGreaterThan(0);
    expect(demo.items.every((p: any) => p.isDemo === true && p.provenance.kind === 'demo' && /fictif/.test(p.provenance.label))).toBe(true);
    expect((await u.get('/api/v1/places?dataset=autre')).status).toBe(400);

    const p = await prisma.place.findFirstOrThrow({ where: { externalId: ext } });
    const d = (await u.get(`/api/v1/places/${p.id}`)).body;
    expect(d.provenance).toMatchObject({ kind: 'real', source: 'Acceslibre', license: 'Licence Ouverte 2.0', lastVerifiedAt: null });
    expect(d.provenance.attribution).toMatch(/acceslibre\.beta\.gouv\.fr/);
    expect(d.provenance.sourceUpdatedAt).toBe('2026-11-02T10:00:00.000Z');
    expect(d.history.length).toBe(2);
  });

  it('retrait : un lieu disparu de la source est supprimé, sauf s’il porte des contributions', async () => {
    const a = `t-ret-a-${Date.now()}`;
    const b = `t-ret-b-${Date.now()}`;
    const both: Snapshot = { ...snap(a, 'yes'), places: [...snap(a, 'yes').places, ...snap(b, 'yes').places] };
    await importSnapshot(both);
    const pb = await prisma.place.findFirstOrThrow({ where: { externalId: b } });
    const u = await newUser();
    await u.put(`/api/v1/favorites/${pb.id}`);
    // Sans retire : rien n'est supprimé
    await importSnapshot(snap('autre-' + a, 'yes'));
    expect(await prisma.place.count({ where: { externalId: { in: [a, b] } } })).toBe(2);
    // Avec retire, instantané ne contenant que « a » : les autres lieux importés sans contribution sont retirés, b (favori) conservé
    const s = await importSnapshot(snap(a, 'yes'), new Date(), { retire: true });
    expect(s.retiredKept).toBeGreaterThanOrEqual(1);
    expect(await prisma.place.count({ where: { externalId: a } })).toBe(1);
    expect(await prisma.place.count({ where: { externalId: b } })).toBe(1);
    expect(await prisma.place.count({ where: { externalId: 'autre-' + a } })).toBe(0);
  });
});
