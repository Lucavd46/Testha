import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { newUser } from './helpers';

describe('Horizon 2.0 — tableau de bord et carte', () => {
  it('tableau de bord : suggestions courtes, événements, étapes de personnalisation', async () => {
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { interests: ['concerts'] });
    const r = await u.get('/api/v1/home');
    expect(r.status).toBe(200);
    // Les puces de suggestion tiennent sur une ligne (texte jamais tronqué).
    expect(r.body.suggestions.every((s: string) => s.length <= 24)).toBe(true);
    expect(Array.isArray(r.body.upcomingEvents)).toBe(true);
    expect(r.body.upcomingEvents.every((e: any) => e.types.some((t: string) => ['Concert', 'Musique'].includes(t)))).toBe(true);
    expect(r.body.setup.find((s: any) => s.id === 'mobility').done).toBe(false);
    expect(r.body.mobility).toBeNull();
  });

  it('recherche par zone visible de la carte, paginée', async () => {
    const u = await newUser();
    const p = await prisma.place.findFirstOrThrow({ where: { isDemo: true } });
    const box = `minLat=${p.latitude - 0.001}&maxLat=${p.latitude + 0.001}&minLng=${p.longitude - 0.001}&maxLng=${p.longitude + 0.001}`;
    const r = await u.get(`/api/v1/places?${box}&dataset=all`);
    expect(r.body.items.map((x: any) => x.id)).toContain(p.id);
    expect(r.body.items.every((x: any) => Math.abs(x.latitude - p.latitude) <= 0.001 && Math.abs(x.longitude - p.longitude) <= 0.001)).toBe(true);
    const all = await u.get('/api/v1/places?dataset=all&limit=2&offset=0');
    expect(all.body.items).toHaveLength(2);
    expect(all.body.total).toBeGreaterThan(2);
    const page2 = await u.get('/api/v1/places?dataset=all&limit=2&offset=2');
    expect(page2.body.items[0].id).not.toBe(all.body.items[0].id);
  });
});
