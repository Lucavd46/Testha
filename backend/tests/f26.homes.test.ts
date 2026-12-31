import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { monthly, priceFor } from '../src/modules/homes/calc';
import { readAd } from '../src/modules/homes/read';
import { newUser, needsConsent } from './helpers';

/** F26 « Comparer des logements pendant une visite ». Logements, prix et mesures fictifs. */
const API = '/api/v1/homes';
type U = Awaited<ReturnType<typeof newUser>>;
const person = async (sensitive: object = { minDoorWidthCm: 80, maxStepCm: 2, accessNeeds: ['step_free_entrance', 'elevator'] }) => {
  const u = await newUser();
  await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive });
  return u;
};
const day = (n = 0) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
const info = (rent: number | null, charges: number | null, more: object = {}) => ({ rentCents: rent && rent * 100, chargesCents: charges === null ? null : charges * 100, depositCents: null, availableFrom: null, floor: 2, area: null, ...more });
const add = async (u: U, name: string, i: object, more: object = {}) => (await u.post(API, { clientId: randomUUID(), name, info: i, ...more })).body;
const visit = (u: U, id: string, answers: Record<string, [unknown, string?]>, visitId = randomUUID(), on = day()) =>
  u.post(`${API}/${id}/visits`, { visitId, on, answers: Object.entries(answers).map(([key, [value, note]]) => ({ key, label: key, value: typeof value === 'number' ? { value, unit: 'cm' } : value, note: note ?? null })) });
const crit = async (u: U, change: object) => u.post(`${API}/search/changes`, { version: (await u.get(`${API}/search`)).body.version, change });
const edit = async (u: U, id: string, change: object) => u.post(`${API}/${id}/changes`, { version: (await u.get(`${API}/${id}`)).body.version, change });
const row = (h: any, key: string) => h.rows.find((r: any) => r.key === key);
const fixtures: Record<string, unknown> = {};

describe('F26 — montants', () => {
  it('des charges inconnues ne valent pas zéro', () => {
    const m = { rentCents: 70000, chargesCents: null, depositCents: null };
    expect(monthly(m)).toEqual({ cents: 70000, complete: false, text: '700 € par mois, charges inconnues' });
    expect([priceFor(m, 75000), priceFor(m, 69900), priceFor({ ...m, chargesCents: 0 }, 70000), priceFor({ ...m, rentCents: null }, 1)]).toEqual(['unknown', 'over', 'in', 'unknown']);
  });
});

describe('F26 — lecture d’une annonce collée', () => {
  const read = (t: string) => Object.fromEntries(readAd(t, '2027-01-10').map((f) => [f.field, f.value]));
  it('montants, étage, ascenseur, date', () => {
    expect(read('T2 fictif au 3e étage avec ascenseur. Loyer : 1 250,50 € + charges 80 €. Dépôt de garantie 1250 €. Douche à l’italienne. Disponible le 1er mars.')).toEqual({ rent: 125050, charges: 8000, deposit: 125000, floor: 3, lift: 'yes', shower: 'yes', available: '2027-03-01' });
    expect(read('Studio en RDC, 640 € CC, libre le 15/02/2027')).toEqual({ rent: 64000, charges: 0, floor: 0, available: '2027-02-15' });
  });
  it('dans le doute, rien n’est proposé', () => {
    expect(read('Charges comprises. Charges 60 €. Du rez-de-chaussée au 4e étage. Disponible le 31/02/2027')).toEqual({});
    expect(read('Voir https://exemple.invalid/loyer-900€/3e-étage')).toEqual({});
    expect(read('Sans ascenseur, deux marches à l’entrée')).toEqual({ lift: 'no', street_path: 'no' });
  });
});

describe('F26 — comparer', () => {
  it('recette : trois visites, un ascenseur non mesuré, une marche bloquante, filtre, largeur, export', async () => {
    const u = await person();
    await crit(u, { op: 'criterion', key: 'lift_depth', level: 'must', want: { value: 120, unit: 'cm' } });
    const good = await add(u, 'Rue fictive des Lilas', info(720, 60)), noLift = await add(u, 'Rue fictive du Port', info(650, null)), step = await add(u, 'Rue fictive Haute', info(480, 20));
    const easy = { street_path: ['yes'], entrance_width: [95], entrance_sill: [0], lift: ['yes'], lift_door: [85], lift_depth: [130], door_width: [84], door_sill: [1], inner_door: [82], bath_width: [83], bath_sill: [0], shower: ['yes'] } as Record<string, [unknown, string?]>;
    const { lift_depth: _d, ...unmeasured } = easy;
    await visit(u, good.id, { ...easy, door_width: [84, 'Note privée fictive : odeur de peinture'] });
    await visit(u, noLift.id, unmeasured);
    await visit(u, step.id, { ...easy, entrance_sill: [15] });
    const all = (await u.get(API)).body;
    expect(all.items.map((h: any) => [h.name, h.verdict])).toEqual([['Rue fictive des Lilas', 'ok'], ['Rue fictive du Port', 'to_check'], ['Rue fictive Haute', 'blocked']]);
    expect(all.items[1].toCheck).toEqual(['Profondeur de l’ascenseur']);
    expect(all.items[2].blocked).toEqual([{ kind: 'criterion', key: 'entrance_sill', label: 'Seuil de l’entrée de l’immeuble', why: '15 cm. 13 cm de trop.', works: [] }]);

    // Filtre : au plus 700 €. Le moins cher reste bloqué, le montant incomplet est gardé et dit.
    const cheap = (await u.get(`${API}?maxCents=70000`)).body;
    expect([cheap.hidden, cheap.items.map((h: any) => [h.name, h.verdict, h.priceUnknown])]).toEqual([1, [['Rue fictive du Port', 'to_check', true], ['Rue fictive Haute', 'blocked', false]]]);

    // Largeur requise modifiée : les mesures ne bougent pas, les verdicts si.
    await crit(u, { op: 'criterion', key: 'door_width', want: { value: 86, unit: 'cm' } });
    const tighter = (await u.get(`${API}/${good.id}`)).body;
    expect([tighter.verdict, row(tighter, 'door_width').cell.text, tighter.blocked[0].why]).toEqual(['blocked', '84 cm', '84 cm. Il manque 2 cm.']);
    await crit(u, { op: 'criterion', key: 'door_width', want: { value: 80, unit: 'cm' } });

    // Questions du logement choisi : ni note, ni repère, ni autre logement.
    await edit(u, noLift.id, { op: 'notes', notes: 'Note privée fictive : agence pressée' });
    const asked = (await u.get(`${API}/${noLift.id}`)).body;
    expect(asked.questions.map((q: any) => q.key)).toEqual(['charges', 'available', 'lift_depth', 'turning', 'kitchen_space']);
    expect(asked.message).toContain('profondeur intérieure de l’ascenseur');
    for (const secret of ['privée', 'pressée', '120', '80', 'Lilas', 'indispensable', 'fauteuil']) expect(asked.message).not.toContain(secret);
    fixtures.list = (await u.get(API)).body; fixtures.home = asked; fixtures.blocked = (await u.get(`${API}/${step.id}`)).body; fixtures.good = (await u.get(`${API}/${good.id}`)).body;
  });

  it('des travaux envisagés ne lèvent pas un point bloquant ; l’accord n’est demandé que sur choix', async () => {
    const u = await person(), h = await add(u, 'Fictif', info(500, 0));
    await visit(u, h.id, { street_path: ['no'] });
    const id = randomUUID();
    const w = (await edit(u, h.id, { op: 'work', id, label: 'Rampe amovible', key: 'street_path', costCents: 35000, ask: false })).body;
    expect([w.verdict, w.blocked[0].works, w.worksText]).toEqual(['blocked', ['Rampe amovible (350 €)'], '350 € notés']);
    expect(w.message).not.toContain('Rampe');
    const asked = (await edit(u, h.id, { op: 'work', id, label: 'Rampe amovible', key: 'street_path', costCents: null, ask: true })).body;
    expect([asked.works.length, asked.worksText, asked.message.includes('Accepteriez-vous ces travaux : Rampe amovible ?')]).toEqual([1, '1 sans prix', true]);
  });

  it('un avantage dit par l’annonce reste à vérifier ; un défaut annoncé est retenu ; la visite tranche', async () => {
    const u = await person();
    const h = await add(u, 'Fictif', info(500, 0), { ad: 'https://exemple.invalid Bel appartement', adFacts: [{ key: 'lift', value: 'yes' }, { key: 'street_path', value: 'no' }] });
    expect([row(h, 'lift').cell.state, h.toCheck.includes('Ascenseur utilisable'), h.blocked.map((b: any) => b.key)]).toEqual(['ad', true, ['street_path']]);
    const v = (await visit(u, h.id, { lift: ['yes'], street_path: ['yes'] })).body;
    expect([row(v, 'lift').cell.state, row(v, 'street_path').cell.state, v.facts.filter((f: any) => f.aside).length]).toEqual(['ok', 'ok', 2]);
    // Le bailleur dit autre chose que la mesure : à la personne de trancher.
    const o = (await edit(u, h.id, { op: 'addFact', fact: { key: 'lift', value: 'no', source: 'phone' } })).body;
    expect([row(o, 'lift').cell.state, o.toCheck.includes('Ascenseur utilisable')]).toEqual(['opposed', true]);
  });

  it('rez-de-chaussée : l’ascenseur est sans objet, et n’est ni demandé ni bloquant', async () => {
    const u = await person(), h = await add(u, 'Fictif', info(500, 0, { floor: 0 }));
    expect([row(h, 'lift').cell.state, h.toCheck.includes('Ascenseur utilisable'), h.message.includes('ascenseur')]).toEqual(['none', false, false]);
  });

  it('trajets et budget indispensables', async () => {
    const u = await person({}), id = randomUUID(), h = await add(u, 'Fictif', info(900, null));
    await crit(u, { op: 'destination', id, label: 'Lieu fictif privé', maxMinutes: 30, must: true });
    await crit(u, { op: 'budget', maxCents: 80000, must: true });
    let v = (await u.get(`${API}/${h.id}`)).body;
    expect([v.toCheck, v.blocked.map((b: any) => b.why)]).toEqual([['Trajet : Lieu fictif privé'], ['100 € de plus que votre maximum, sans compter les charges.']]);
    v = (await edit(u, h.id, { op: 'travel', destinationId: id, travel: { minutes: 45, stepFree: 'yes', how: 'Bus' } })).body;
    expect(v.blocked.find((b: any) => b.kind === 'travel').why).toBe('15 min de plus que votre maximum.');
    expect(v.message).not.toContain('Lieu fictif privé');
  });

  it('visite rejouée : une seule fois, même si la fiche a changé ; critère retiré gardé en note ; unité vérifiée', async () => {
    const u = await person(), h = await add(u, 'Fictif', info(500, 0)), id = randomUUID();
    await crit(u, { op: 'addCriterion', label: 'Balcon', group: 'home', kind: 'yes', level: 'wish' });
    const own = (await u.get(`${API}/search`)).body.criteria.find((c: any) => c.custom).key;
    await crit(u, { op: 'removeCriterion', key: own });
    await edit(u, h.id, { op: 'status', status: 'dropped' });
    const body = { door_width: [82.5], [own]: ['yes', 'plein sud'] } as Record<string, [unknown, string?]>;
    await visit(u, h.id, body, id);
    const v = (await visit(u, h.id, body, id)).body;
    expect([v.facts.length, v.visits.length, v.status, v.notes, row(v, 'door_width').cell.text]).toEqual([1, 1, 'dropped', `${own} : oui. plein sud`, '82,5 cm']);
    const wrong = await visit(u, h.id, { door_width: [8] });
    expect([wrong.status, wrong.body.error.code, wrong.body.error.details]).toEqual([422, 'check_unit', { key: 'door_width' }]);
  });

  it('critères : mesure exigée avant « indispensable », version vérifiée, départ d’après le profil', async () => {
    const u = await person();
    const s = (await u.get(`${API}/search`)).body;
    fixtures.search = s;
    expect([s.version, s.criteria.filter((c: any) => c.level === 'must').length, s.criteria.find((c: any) => c.key === 'door_width').want]).toEqual([0, 10, 800]);
    expect((await crit(u, { op: 'criterion', key: 'turning', level: 'must' })).body.error.code).toBe('want_first');
    await crit(u, { op: 'margin', value: { value: 3, unit: 'cm' } });
    expect((await u.post(`${API}/search/changes`, { version: 0, change: { op: 'moveIn', day: null } })).body.error.code).toBe('search_changed');
  });

  it('privé, chiffré, exporté, effacé avec l’accord', async () => {
    const u = await person(), other = await person(), h = await add(u, 'Adresse fictive', info(500, 0), { ad: 'Annonce fictive' });
    expect([(await other.get(`${API}/${h.id}`)).status, (await other.del(`${API}/${h.id}`)).status, (await visit(other, h.id, { lift: ['yes'] })).status]).toEqual([404, 404, 404]);
    const raw = JSON.stringify(await prisma.$queryRaw`SELECT "name", "content" FROM "HomeListing" WHERE "id" = ${h.id}`);
    expect(raw).not.toMatch(/fictive|50000/);
    const x = (await u.get('/api/v1/me/export')).body.homes;
    expect([x.homes[0].name, x.homes[0].content.ad]).toEqual(['Adresse fictive', 'Annonce fictive']);
    await crit(u, { op: 'moveIn', day: day(30) });
    await u.del('/api/v1/me/consents/needs');
    expect([await prisma.homeListing.count({ where: { userId: u.userId } }), await prisma.homeSearch.count({ where: { userId: u.userId } })]).toEqual([0, 0]);
    expect((await u.post(API, { clientId: randomUUID(), name: 'X', info: info(1, 1) })).status).toBe(403);
    if (process.env.FIXTURES) { mkdirSync('../mobile/test/fixtures', { recursive: true }); writeFileSync('../mobile/test/fixtures/homes.json', `${JSON.stringify(fixtures, null, 1)}\n`); }
  });
});
