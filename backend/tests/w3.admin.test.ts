import { describe, expect, it } from 'vitest';
import { consentingUser as newUser } from './helpers';
import { prisma } from '../src/lib/prisma';
import { addMonths, autoDeadlines } from '../src/modules/admin/deadlines';
import { GUIDE } from '../src/modules/admin/guide';

describe('Freedom Admin — calculs', () => {
  it('ajoute des mois en ramenant au dernier jour du mois', () => {
    expect(addMonths('2026-10-31', 4)).toBe('2027-02-28');
    expect(addMonths('2028-10-31', 4)).toBe('2029-02-28');
    expect(addMonths('2027-12-15', 2)).toBe('2028-02-15');
    expect(addMonths('2027-06-30', -6)).toBe('2026-12-30');
    expect(addMonths('2027-03-31', -1)).toBe('2027-02-28');
  });

  it('échéances : silence 4 mois, recours 2 mois, renouvellement RQTH 4 mois avant', () => {
    expect(autoDeadlines({ kind: 'AAH', status: 'SUBMITTED', submittedOn: '2027-01-10', decidedOn: null, rightsEndOn: null })).toEqual([
      expect.objectContaining({ autoKey: 'silence', dueOn: '2027-05-10' }),
    ]);
    expect(autoDeadlines({ kind: 'PCH', status: 'DECIDED', submittedOn: '2027-01-10', decidedOn: '2027-04-02', rightsEndOn: null })).toEqual([
      expect.objectContaining({ autoKey: 'rapo', dueOn: '2027-06-02' }),
    ]);
    expect(autoDeadlines({ kind: 'RQTH', status: 'DECIDED', submittedOn: null, decidedOn: null, rightsEndOn: '2030-09-30' })).toEqual([
      expect.objectContaining({ autoKey: 'renewal', dueOn: '2030-05-30' }),
    ]);
    // Démarche terminée : plus de renouvellement proposé.
    expect(autoDeadlines({ kind: 'CMI', status: 'CLOSED', submittedOn: null, decidedOn: null, rightsEndOn: '2030-09-30' })).toEqual([]);
  });

  it('chaque information officielle est sourcée et datée, sans montant', () => {
    for (const g of GUIDE.filter((x) => x.kind !== 'OTHER')) {
      expect(g.sources.length).toBeGreaterThan(0);
      for (const s of g.sources) {
        expect(s.url).toMatch(/^https:\/\/(www\.)?(service-public\.gouv\.fr|monparcourshandicap\.gouv\.fr|cnsa\.fr)\//);
        expect(s.readOn).toMatch(/^\d{4}-\d{2}-\d{2}$/);
      }
      expect(g.facts.join(' ')).not.toMatch(/€|euros? par mois/);
    }
  });
});

describe('Freedom Admin — API', () => {
  it('crée une démarche, calcule les échéances, coche les pièces et tient l’historique', async () => {
    const u = await newUser();
    const guide = await u.get('/api/v1/admin/guide');
    expect(guide.status).toBe(200);
    expect(guide.body.documentStorage.enabled).toBe(false);

    const c = await u.post('/api/v1/admin/cases', { kind: 'AAH', status: 'SUBMITTED', submittedOn: '2027-01-10', organism: 'MDPH fictive', reference: 'ABC-123' });
    expect(c.status).toBe(201);
    expect(c.body.title).toBe('Allocation aux adultes handicapés (AAH)');
    expect(c.body.deadlines).toEqual([expect.objectContaining({ autoKey: 'silence', dueOn: '2027-05-10', auto: true })]);
    expect(c.body.checklist.find((i: { key: string }) => i.key === 'medical')).toMatchObject({ required: true, done: false });

    // Chiffrement au repos : ni le numéro de dossier ni l'organisme en clair dans la base.
    const raw = await prisma.$queryRaw<Array<{ reference: string; organism: string }>>`SELECT "reference", "organism" FROM "AdminCase" WHERE id = ${c.body.id}`;
    expect(raw[0].reference).not.toContain('ABC');
    expect(raw[0].organism).not.toContain('fictive');

    const ck = await u.put(`/api/v1/admin/cases/${c.body.id}/checklist`, { key: 'medical', done: true });
    expect(ck.status).toBe(200);
    expect(ck.body.checklistProgress.requiredDone).toBe(1);
    expect((await u.put(`/api/v1/admin/cases/${c.body.id}/checklist`, { key: 'inconnue', done: true })).status).toBe(400);

    // Décision reçue : l'échéance « silence » disparaît, celle du recours apparaît.
    const d = await u.patch(`/api/v1/admin/cases/${c.body.id}`, { status: 'DECIDED', decidedOn: '2027-04-02', rightsEndOn: '2029-03-31' });
    expect(d.status).toBe(200);
    expect(d.body.deadlines.map((x: { autoKey: string }) => x.autoKey).sort()).toEqual(['rapo', 'renewal']);
    expect(d.body.history.map((h: { kind: string }) => h.kind)).toEqual(expect.arrayContaining(['created', 'status', 'dates']));

    // Une échéance calculée ne se supprime pas ; elle se marque comme faite.
    const rapo = d.body.deadlines.find((x: { autoKey: string }) => x.autoKey === 'rapo');
    expect((await u.del(`/api/v1/admin/deadlines/${rapo.id}`)).status).toBe(409);
    expect((await u.patch(`/api/v1/admin/deadlines/${rapo.id}`, { done: true })).body.doneAt).not.toBeNull();

    const own = await u.post(`/api/v1/admin/cases/${c.body.id}/deadlines`, { label: 'Appeler l’assistante sociale', dueOn: '2027-04-20' });
    expect(own.status).toBe(201);
    expect((await u.del(`/api/v1/admin/deadlines/${own.body.id}`)).status).toBe(204);
  });

  it('brouillon de courrier : rempli avec le dossier, jamais envoyé, inscrit à l’historique', async () => {
    const u = await newUser({ displayName: 'Camille Démo' });
    const c = await u.post('/api/v1/admin/cases', { kind: 'PCH', status: 'DECIDED', decidedOn: '2027-03-01', reference: 'PCH-42' });
    const l = await u.post(`/api/v1/admin/cases/${c.body.id}/letters`, { template: 'appeal' });
    expect(l.status).toBe(200);
    expect(l.body.body).toContain('Camille Démo');
    expect(l.body.body).toContain('PCH-42');
    expect(l.body.body).toContain('1 mars 2027');
    expect(l.body.checks.join(' ')).toContain('2 mois');
    expect(l.body.notice).toMatch(/envoie jamais à votre place/);
    const after = await u.get(`/api/v1/admin/cases/${c.body.id}`);
    expect(after.body.history[0].kind).toBe('letter');
  });

  it('isolation : une autre personne ne voit ni ne modifie mes démarches', async () => {
    const a = await newUser();
    const b = await newUser();
    const c = await a.post('/api/v1/admin/cases', { kind: 'RQTH', rightsEndOn: '2030-01-31', status: 'DECIDED' });
    const dl = c.body.deadlines[0];
    expect((await b.get(`/api/v1/admin/cases/${c.body.id}`)).status).toBe(404);
    expect((await b.patch(`/api/v1/admin/cases/${c.body.id}`, { status: 'CLOSED' })).status).toBe(404);
    expect((await b.put(`/api/v1/admin/cases/${c.body.id}/checklist`, { key: 'form', done: true })).status).toBe(404);
    expect((await b.patch(`/api/v1/admin/deadlines/${dl.id}`, { done: true })).status).toBe(404);
    expect((await b.post(`/api/v1/admin/cases/${c.body.id}/letters`, { template: 'follow_up' })).status).toBe(404);
    await b.del(`/api/v1/admin/cases/${c.body.id}`);
    expect((await a.get(`/api/v1/admin/cases/${c.body.id}`)).status).toBe(200);
    expect((await b.get('/api/v1/admin/cases')).body.items).toEqual([]);
    expect((await b.get('/api/v1/admin/upcoming?days=365')).body.items).toEqual([]);
  });

  it('concurrence : des cochages simultanés ne s’écrasent pas', async () => {
    const u = await newUser();
    const c = await u.post('/api/v1/admin/cases', { kind: 'CMI' });
    const keys = ['form', 'medical', 'id', 'address', 'photo'];
    await Promise.all(keys.map((key) => u.put(`/api/v1/admin/cases/${c.body.id}/checklist`, { key, done: true })));
    const after = await u.get(`/api/v1/admin/cases/${c.body.id}`);
    expect(after.body.checklistProgress.requiredDone).toBe(5);
  });

  it('échéances à venir, export RGPD et suppression du compte', async () => {
    const u = await newUser();
    const today = new Date().toISOString().slice(0, 10);
    const c = await u.post('/api/v1/admin/cases', { kind: 'MDPH', status: 'SUBMITTED', submittedOn: today });
    await u.post(`/api/v1/admin/cases/${c.body.id}/deadlines`, { label: 'Relancer', dueOn: today });
    const up = await u.get('/api/v1/admin/upcoming?days=30');
    expect(up.body.items.map((i: { label: string }) => i.label)).toContain('Relancer');
    const ex = await u.get('/api/v1/me/export');
    expect(ex.body.adminCases).toHaveLength(1);
    expect(ex.body.adminCases[0].deadlines.length).toBeGreaterThan(0);
    const del = await u.del('/api/v1/me', { password: u.password });
    expect([200, 204]).toContain(del.status);
    expect(await prisma.adminCase.count({ where: { id: c.body.id } })).toBe(0);
  });
});

describe('Freedom Admin — rappels sur l’appareil', () => {
  it('les échéances ouvertes rejoignent les rappels du planning (J-7, J-1 à 10 h), texte discret sur l’écran verrouillé', async () => {
    const u = await newUser();
    const now = new Date();
    const due = new Date(now.getTime() + 5 * 86_400_000).toISOString().slice(0, 10);
    const c = await u.post('/api/v1/admin/cases', { kind: 'OTHER', title: 'Démarche fictive', status: 'TO_PREPARE' });
    const d = await u.post(`/api/v1/admin/cases/${c.body.id}/deadlines`, { label: 'Envoyer le dossier fictif', dueOn: due, remindDays: [7, 1] });
    expect(d.status).toBe(201);
    const from = now.toISOString();
    const to = new Date(now.getTime() + 7 * 86_400_000).toISOString();
    const r = await u.get(`/api/v1/life/reminders?from=${encodeURIComponent(from)}&to=${encodeURIComponent(to)}`);
    expect(r.status).toBe(200);
    const mine = r.body.reminders.filter((x: { kind: string }) => x.kind === 'admin');
    // J-7 est déjà passé ; reste J-1 (à 10 h locale).
    expect(mine).toHaveLength(1);
    expect(mine[0].title).toContain('Envoyer le dossier fictif');
    expect(mine[0].publicText).not.toContain('dossier');
    expect(new Date(mine[0].at).toLocaleTimeString('fr-FR', { timeZone: 'Europe/Paris', hour: '2-digit', minute: '2-digit' })).toBe('10:00');

    // Échéance faite : plus de rappel.
    await u.patch(`/api/v1/admin/deadlines/${d.body.id}`, { done: true });
    const r2 = await u.get(`/api/v1/life/reminders?from=${encodeURIComponent(from)}&to=${encodeURIComponent(to)}`);
    expect(r2.body.reminders.filter((x: { kind: string }) => x.kind === 'admin')).toHaveLength(0);
  });
});
