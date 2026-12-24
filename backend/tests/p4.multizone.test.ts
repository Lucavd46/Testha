import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { cliPlaceFiles, DEFAULT_SNAPSHOT, importSnapshot, PILOT_DIR, retireBounds, zoneFiles, type Snapshot, type SnapshotPlace } from '../src/importers/pilot';
import { cliEventFiles, importEvents, type EventsSnapshot } from '../src/importers/events';
import { pilotDataFiles, pilotDataHash } from '../src/scripts/deployImport';
import { newUser } from './helpers';

/**
 * Import multi-zones (Nancy + Lyon). Tous les lieux et événements ci-dessous sont des FIXTURES DE TEST
 * (noms « fixture », identifiants préfixés) : aucune donnée réelle de Lyon n'est livrée ni inventée.
 */
const tag = `mz-${Date.now()}`;
const LYON_BBOX: [number, number, number, number] = [45.55, 4.66, 45.93, 5.07];
const NANCY_BBOX: [number, number, number, number] = [48.64, 6.12, 48.72, 6.23];

function place(sourceName: SnapshotPlace['sourceName'], externalId: string, lat: number, lon: number, city: string): SnapshotPlace {
  return {
    sourceName,
    externalId,
    name: `Lieu fixture ${externalId}`,
    category: 'TOILET',
    address: city,
    city,
    latitude: lat,
    longitude: lon,
    license: sourceName === 'openstreetmap' ? 'ODbL 1.0 — © les contributeurs d’OpenStreetMap' : 'Licence Ouverte 2.0 — Ville de Lyon',
    sourceUrl: 'https://example.invalid/fixture',
    sourceUpdatedAt: '2026-12-20T00:00:00Z',
    attributes: [{ key: 'ACCESSIBLE_TOILET', value: 'yes', source: 'fixture' }],
    photo: null,
  };
}
const snap = (zone: string, places: SnapshotPlace[], bbox?: [number, number, number, number]): Snapshot => ({
  meta: { zone, zoneId: zone, bbox, sources: [], counts: {} },
  places,
});

afterAll(async () => {
  await prisma.place.deleteMany({ where: { externalId: { startsWith: `node/${tag}` } } });
  await prisma.place.deleteMany({ where: { externalId: { startsWith: tag } } });
  await prisma.cultureEvent.deleteMany({ where: { source: `fixture-${tag}` } });
});

describe('Import multi-zones (Nancy + Lyon)', () => {
  it("le retrait d'une zone ne touche jamais les lieux d'une autre zone", async () => {
    const nancyA = place('openstreetmap', `node/${tag}-nancy-a`, 48.69, 6.18, 'Nancy');
    const nancyB = place('openstreetmap', `node/${tag}-nancy-b`, 48.70, 6.19, 'Nancy');
    const lyonA = place('openstreetmap', `node/${tag}-lyon-a`, 45.76, 4.84, 'Lyon');
    const lyonB = place('openstreetmap', `node/${tag}-lyon-b`, 45.75, 4.85, 'Lyon');
    await importSnapshot(snap('nancy', [nancyA, nancyB], NANCY_BBOX));
    await importSnapshot(snap('lyon', [lyonA, lyonB], LYON_BBOX));

    // Nouvel instantané de Lyon sans lyonB : lyonB retiré, Nancy intacte (même source « openstreetmap »).
    const s = await importSnapshot(snap('lyon', [lyonA], LYON_BBOX), new Date(), { retire: true });
    expect(s.retired).toBe(1);
    const ids = (await prisma.place.findMany({ where: { externalId: { startsWith: `node/${tag}` } }, select: { externalId: true } })).map((p) => p.externalId);
    expect(ids.sort()).toEqual([nancyA.externalId, nancyB.externalId, lyonA.externalId].sort());

    // Instantané ancien format (sans bbox) : retrait limité à l'enveloppe de ses lieux (+ ~5 km).
    const s2 = await importSnapshot({ meta: { zone: 'Nancy', sources: [], counts: {} }, places: [nancyA] }, new Date(), { retire: true });
    expect(s2.retired).toBe(1);
    expect(await prisma.place.count({ where: { externalId: lyonA.externalId } })).toBe(1);
    expect(await prisma.place.count({ where: { externalId: nancyB.externalId } })).toBe(0);
  });

  it('source « Ville de Lyon » : provenance, licence et attribution affichées, jamais vérifiée', async () => {
    const t = place('ville_de_lyon', `${tag}-toilette`, 45.765, 4.835, 'Lyon');
    await importSnapshot(snap('lyon', [t], LYON_BBOX));
    const p = await prisma.place.findFirstOrThrow({ where: { externalId: t.externalId }, include: { attributes: true } });
    expect(p).toMatchObject({ isDemo: false, origin: 'IMPORTED', source: 'Ville de Lyon (données ouvertes)', city: 'Lyon' });
    expect(p.attributes.every((a) => a.status === 'DECLARED' && a.verifiedAt === null)).toBe(true);
    const u = await newUser();
    const d = (await u.get(`/api/v1/places/${p.id}`)).body;
    expect(d.provenance).toMatchObject({ kind: 'real', source: 'Ville de Lyon (données ouvertes)', lastVerifiedAt: null });
    expect(d.provenance.license).toMatch(/Licence Ouverte 2.0/);
    expect(d.provenance.attribution).toMatch(/Ville de Lyon/);
  });

  it("le retrait des événements d'une zone épargne les autres zones", async () => {
    const source = `fixture-${tag}`;
    const ev = (id: string, lat: number, lon: number, city: string) => ({
      sourceId: `${tag}-${id}`, title: `Concert fixture ${id}`, types: ['Concert'], startDate: new Date(Date.now() + 5 * 86400_000).toISOString(),
      allDay: false, city, lat, lon,
    });
    const meta = (zone: string, bbox: [number, number, number, number]) => ({ source, license: 'Licence Ouverte / Etalab 2.0', url: 'https://example.invalid', fetchedAt: '2026-12-20', zone, zoneId: zone, bbox, counts: {} });
    const nancy: EventsSnapshot = { meta: meta('nancy', [48.6, 6.05, 48.76, 6.32]), events: [ev('n1', 48.69, 6.18, 'Nancy')] };
    await importEvents(nancy);
    await importEvents({ meta: meta('lyon', LYON_BBOX), events: [ev('l1', 45.76, 4.84, 'Lyon'), ev('l2', 45.77, 4.85, 'Villeurbanne')] });
    const r = await importEvents({ meta: meta('lyon', LYON_BBOX), events: [ev('l1', 45.76, 4.84, 'Lyon')] }, { retire: true });
    expect(r.retired).toBe(1);
    const left = (await prisma.cultureEvent.findMany({ where: { source }, select: { sourceId: true } })).map((e) => e.sourceId).sort();
    expect(left).toEqual([`${tag}-l1`, `${tag}-n1`]);
  });

  it('fichiers par zone : Nancy par défaut, Lyon ignoré tant que son instantané est absent', () => {
    const dir = mkdtempSync(path.join(tmpdir(), 'pilot-'));
    try {
      writeFileSync(path.join(dir, 'nancy.json'), '{}');
      writeFileSync(path.join(dir, 'nancy-events.json'), '{}');
      expect(zoneFiles(dir).map((z) => z.zone)).toEqual(['nancy']);
      writeFileSync(path.join(dir, 'lyon.json'), '{}');
      expect(zoneFiles(dir)).toEqual([
        { zone: 'nancy', places: path.join(dir, 'nancy.json'), events: path.join(dir, 'nancy-events.json') },
        { zone: 'lyon', places: path.join(dir, 'lyon.json'), events: null },
      ]);
      expect(pilotDataFiles(dir)).toEqual([path.join(dir, 'nancy.json'), path.join(dir, 'nancy-events.json'), path.join(dir, 'lyon.json')]);
      expect(cliPlaceFiles(['--all'], dir)).toEqual([path.join(dir, 'nancy.json'), path.join(dir, 'lyon.json')]);
      expect(cliPlaceFiles(['--zone', 'lyon'], dir)).toEqual([path.join(dir, 'lyon.json')]);
      expect(cliEventFiles(['--all'], dir)).toEqual([path.join(dir, 'nancy-events.json')]);
      expect(() => cliPlaceFiles(['--zone', 'paris'], dir)).toThrow(/zone inconnue/);
      expect(cliPlaceFiles([], dir)).toEqual([DEFAULT_SNAPSHOT]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it("l'empreinte de déploiement reste celle de Nancy tant que Lyon n'est pas livré", () => {
    const shipped = zoneFiles(PILOT_DIR).map((z) => z.zone);
    expect(shipped).toContain('nancy');
    if (!shipped.includes('lyon')) expect(pilotDataHash()).toBe(pilotDataHash([path.join(PILOT_DIR, 'nancy.json'), path.join(PILOT_DIR, 'nancy-events.json')]));
  });

  it('emprise de retrait : bbox explicite, sinon enveloppe élargie', () => {
    expect(retireBounds([], LYON_BBOX)).toEqual(LYON_BBOX);
    expect(retireBounds([])).toBeNull();
    const b = retireBounds([{ latitude: 45.7, longitude: 4.8 }, { latitude: 45.8, longitude: 4.9 }])!;
    expect(b[0]).toBeCloseTo(45.65);
    expect(b[3]).toBeCloseTo(4.95);
  });
});
