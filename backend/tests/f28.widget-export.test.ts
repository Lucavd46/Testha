import { describe, expect, it } from 'vitest';
import { newUser, grantNeeds } from './helpers';

/** F28 « Rendre le planning utilisable depuis Android ». Tout est fictif. */
const at = (h: number) => { const d = new Date(Date.now() + h * 3600_000); d.setUTCSeconds(0, 0); return d.toISOString(); };
const steps = async (u: any) => (await u.get('/api/v1/life/next-steps')).body;
const add = async (u: any, title: string, h: number, more: object = {}) => (await u.post('/api/v1/calendar', { title, category: 'PERSONAL', startAt: at(h), endAt: at(h + 1), ...more })).body;

describe('F28 — prochaines étapes pour le widget', () => {
  it('dans l’ordre, huit au plus, sans note ; déplacer et supprimer se voient aussitôt', async () => {
    const u = await newUser();
    const b = await add(u, 'Second fictif', 5, { location: 'Lieu fictif', notes: 'note fictive privée' }), a = await add(u, 'Premier fictif', 2);
    for (let i = 0; i < 9; i++) await add(u, `Plus tard ${i}`, 24 + i * 2);
    let v = await steps(u);
    expect([v.items.length, v.items.slice(0, 2).map((i: any) => [i.id, i.title, i.location])]).toEqual([8, [[a.id, 'Premier fictif', null], [b.id, 'Second fictif', 'Lieu fictif']]]);
    expect(JSON.stringify(v)).not.toContain('privée');
    await u.patch(`/api/v1/calendar/${a.id}`, { title: 'Premier fictif', category: 'PERSONAL', startAt: at(6), endAt: at(7) });
    v = await steps(u);
    expect(v.items.slice(0, 2).map((i: any) => i.id)).toEqual([b.id, a.id]);
    await u.del(`/api/v1/calendar/${b.id}`);
    expect((await steps(u)).items[0].id).toBe(a.id);
    // Même règle que l'accueil.
    expect((await u.get('/api/v1/home')).body.next.id).toBe(a.id);
  });
  it('un soin porte un nom neutre, sans lieu', async () => {
    const u = await newUser();
    await grantNeeds(u);
    await add(u, 'Soin fictif très privé', 2, { category: 'CARE', location: 'Cabinet fictif' });
    const v = await steps(u);
    expect([v.items[0].title, v.items[0].location]).toEqual(['Rendez-vous', null]);
  });
});

describe('F28 — copier un seul élément', () => {
  it('texte exact, identifiant stable après un déplacement, détails exclus', async () => {
    const u = await newUser(), other = await newUser();
    const e = await add(u, 'Concert, fictif', 3, { location: 'Salle fictive', notes: 'note fictive privée' });
    const ask = (who: any, startAt: string, more: object) => who.post('/api/v1/life/export/item', { id: e.id, startAt, detail: 'title', ...more });
    const one = (await ask(u, e.startAt, {})).body;
    expect([one.title, one.location, one.timeZone]).toEqual(['Concert, fictif', null, 'Europe/Paris']);
    expect(one.ics).toContain('SUMMARY:Concert\\, fictif\r\n');
    expect(one.ics).toContain(`UID:${e.id}@unlimited\r\n`);
    expect(one.ics).toContain(`DTSTART:${e.startAt.replace(/[-:]/g, '').replace(/\.\d{3}/, '')}\r\n`);
    expect(one.ics.match(/BEGIN:VEVENT/g)).toHaveLength(1);
    const busy = (await ask(u, e.startAt, { detail: 'busy' })).body;
    expect(busy.ics).toContain('SUMMARY:Occupé');
    expect(one.ics + busy.ics).not.toMatch(/Salle|privée/);
    expect((await ask(u, e.startAt, { detail: 'place', title: 'Sortie' })).body.ics).toMatch(/SUMMARY:Sortie\r\nLOCATION:Salle fictive/);
    // Déplacé : l'ancienne heure est refusée, la nouvelle garde le même identifiant.
    await u.patch(`/api/v1/calendar/${e.id}`, { title: 'Concert, fictif', category: 'PERSONAL', startAt: at(9), endAt: at(10) });
    expect((await ask(u, e.startAt, {})).body.error.code).toBe('item_changed');
    const again = (await ask(u, at(9), {})).body;
    const seq = (s: string) => Number(/SEQUENCE:(\d+)/.exec(s)![1]);
    expect([again.uid, seq(again.ics) >= seq(one.ics)]).toEqual([one.uid, true]);
    expect((await ask(other, at(9), {})).status).toBe(409);
  });
  it('un soin sort sous un nom neutre, sauf titre écrit par la personne', async () => {
    const u = await newUser();
    await grantNeeds(u);
    const e = await add(u, 'Soin fictif', 3, { category: 'CARE' });
    const v = (await u.post('/api/v1/life/export/item', { id: e.id, startAt: e.startAt, detail: 'title' })).body;
    expect([v.title, v.neutral, v.ics.includes('Soin')]).toEqual(['Rendez-vous', true, false]);
  });
});
