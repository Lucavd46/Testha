import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { accessLevel, checkNeeds, evidenceIssue, type Attr } from '../src/modules/places/accessibility';
import { parseIntent } from '../src/modules/planner/intent';
import { factsOf, weakestOf } from '../src/modules/planner/outingIntent';
import { catalogue } from '../src/lib/catalogue';
import { newUser, needsConsent, type TestUser } from './helpers';

const NOW = new Date(2026, 11, 30, 12, 0);
const DAY = 86_400_000;
/** Mêmes règles que la bêta : Nancy seule, preuves exigées. */
const nancyOnlyFor = (run: () => void) => catalogue({ get: () => 'nancy-v1' } as never, { vary() {}, set() { return this; } } as never, run);

describe('ce que l’app comprend', () => {
  it('« rentré avant 00 h 30 » est une limite de retour, jamais l’heure du concert', () => {
    const i = parseIntent('Concert samedi avec deux amis, 45 euros maximum, rentré avant 00 h 30', NOW);
    expect(i).toMatchObject({ startTime: '20:00', timeExplicit: false, returnBy: '00:30', budgetCents: 4500, companionsLabel: 'avec 2 amis' });
    expect(i.date.getDay()).toBe(6);
  });
  it.each([
    ['ciné vendredi, retour avant minuit', '00:00', null],
    ['resto demain à 19h30, rentrer à 23h', '23:00', null],
    ['bar samedi budget 20 €', undefined, 2000],
  ])('« %s »', (text, returnBy, budget) => {
    const i = parseIntent(text, NOW);
    expect(i.returnBy).toBe(returnBy);
    expect(i.budgetCents ?? null).toBe(budget);
  });
  it('une heure de début dite reste l’heure de début', () => {
    expect(parseIntent('resto demain à 19h30, rentrer à 23h', NOW)).toMatchObject({ startTime: '19:30', timeExplicit: true });
    expect(parseIntent('concert samedi à 21h', NOW).returnBy).toBeUndefined();
  });
});

describe('Acceslibre sans date : déclaré, jamais mieux', () => {
  const undated = (value: string, key: Attr['key'] = 'ENTRANCE_STEP_FREE'): Attr => ({ key, value, status: 'DECLARED', source: 'Acceslibre', collectedAt: null, verifiedAt: null });
  const needs = { accessNeeds: ['step_free_entrance' as const], minDoorWidthCm: null };
  it('reste déclaré ; un « non » écarte le lieu', () => nancyOnlyFor(() => {
    expect(checkNeeds([undated('yes')], needs, NOW)[0]).toMatchObject({ result: 'met', status: 'DECLARED' });
    expect(checkNeeds([undated('no')], needs, NOW)[0]!.result).toBe('unmet');
    expect(accessLevel([undated('no')], NOW)).toBe('not_accessible');
    expect(accessLevel([undated('2', 'STEPS_COUNT')], NOW)).toBe('not_accessible');
    expect(accessLevel([undated('yes'), undated('yes', 'ACCESSIBLE_TOILET')], NOW)).toBe('declared_accessible');
  }));
  it('un signalement ouvert retire le « oui » mais jamais le « non »', () => {
    expect(evidenceIssue(undated('yes'), NOW, ['WORKS'])).toBeTruthy();
    expect(evidenceIssue(undated('no'), NOW, ['WORKS'])).toBeNull();
  });
  it('un relevé dit « vérifié » sans date reste écarté', () => {
    expect(evidenceIssue({ ...undated('yes'), status: 'VERIFIED' }, NOW, [])).toBe('Date manquante');
  });
});

/** Vingt façons de ne pas savoir. Aucune ne doit devenir un « oui ». */
const base = { key: 'ENTRANCE_STEP_FREE', value: 'yes', status: 'VERIFIED', source: 'Relevé', verifiedAt: new Date(NOW.getTime() - DAY), collectedAt: null } satisfies Attr;
const unknowns: [string, Attr[], ('WORKS' | 'CLOSED' | 'OBSTACLE' | 'INACCURATE_INFO')[]?][] = [
  ['aucune information', []],
  ['autre information seulement', [{ ...base, key: 'PMR_PARKING' }]],
  ['statut inconnu', [{ ...base, status: 'UNKNOWN' }]],
  ['valeur nulle', [{ ...base, value: null }]],
  ['valeur vide', [{ ...base, value: '' }]],
  ['valeur « inconnu »', [{ ...base, value: 'inconnu' }]],
  ['valeur « unknown »', [{ ...base, value: 'unknown' }]],
  ['valeur non reconnue', [{ ...base, value: 'plutôt oui' }]],
  ['source nulle', [{ ...base, source: null }]],
  ['source vide', [{ ...base, source: '  ' }]],
  ['source « inconnue »', [{ ...base, source: 'inconnue' }]],
  ['vérifié sans date', [{ ...base, verifiedAt: null }]],
  ['date future', [{ ...base, verifiedAt: new Date(NOW.getTime() + DAY) }]],
  ['vérification périmée', [{ ...base, verifiedAt: new Date(NOW.getTime() - 200 * DAY) }]],
  ['déclaration périmée', [{ ...base, status: 'DECLARED', collectedAt: new Date(NOW.getTime() - 200 * DAY) }]],
  ['information contestée', [{ ...base, contested: true }]],
  ['travaux signalés', [base], ['WORKS']],
  ['obstacle signalé', [base], ['OBSTACLE']],
  ['fermeture signalée', [base], ['CLOSED']],
  ['de plain-pied et deux marches', [base, { ...base, key: 'STEPS_COUNT', value: '2' }]],
];

describe('20 inconnues, 0 invention', () => {
  it('la liste compte bien vingt cas', () => expect(unknowns).toHaveLength(20));
  it.each(unknowns)('%s', (_name, attrs, reports = []) => nancyOnlyFor(() => {
    const checks = checkNeeds(attrs, { accessNeeds: ['step_free_entrance'], minDoorWidthCm: null }, NOW, [...reports]);
    expect(checks[0]!.result).toBe('unknown');
    expect(accessLevel(attrs, NOW, [...reports])).toBe('unknown');
    const facts = factsOf(checks);
    expect(facts[0]!.level).toBe('unknown');
    expect(weakestOf(facts, true)).toBe('Entrée sans marche : inconnu, à vérifier.');
  }));
});

describe('POST /planner/outing-intents', () => {
  const tag = randomUUID().slice(0, 8);
  const ids = Array.from({ length: 5 }, () => randomUUID());
  let u: TestUser;
  const ask = (body: object) => u.post('/api/v1/planner/outing-intents', body).set('X-Seuil-Catalogue', 'nancy-v1');
  beforeAll(async () => {
    u = await newUser();
    await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { accessNeeds: ['step_free_entrance', 'accessible_toilet'] } }).expect(200);
    const place = (i: number, entrance: string | null, toilet: string | null) => prisma.place.create({ data: {
      id: ids[i]!, name: `Musée ${tag} ${i}`, address: '1 rue du Test', category: 'MUSEUM', city: 'Nancy', latitude: 48.69, longitude: 6.18,
      attributes: { create: [
        ...(entrance ? [{ key: 'ENTRANCE_STEP_FREE' as const, value: entrance, status: 'DECLARED' as const, source: 'Acceslibre' }] : []),
        ...(toilet ? [{ key: 'ACCESSIBLE_TOILET' as const, value: toilet, status: 'DECLARED' as const, source: 'Acceslibre' }] : []),
      ] },
    } });
    await place(0, 'yes', 'yes');
    await place(1, 'no', 'yes');
    await place(2, 'yes', 'no');
    await place(3, null, null);
    await place(4, 'yes', null);
  });
  afterAll(async () => { await prisma.place.deleteMany({ where: { id: { in: ids } } }); });

  it('trois choix au plus, sans les lieux dont un obstacle est déclaré, point faible en premier', async () => {
    const before = await prisma.plan.count({ where: { userId: u.userId } });
    const r = await ask({ text: 'musée demain à 14h avec un ami' }).expect(200);
    expect(r.body.understood).toMatchObject({ activity: 'musée', startTime: '14:00', city: 'Nancy', assumed: [] });
    expect(r.body.choices.length).toBeLessThanOrEqual(3);
    const got = r.body.choices.map((c: { placeId: string }) => c.placeId);
    expect(got).toContain(ids[0]);
    expect(got).not.toContain(ids[1]);
    expect(got).not.toContain(ids[2]);
    for (const c of r.body.choices) {
      expect(c.facts.every((f: { level: string }) => f.level !== 'verified')).toBe(true);
      expect(c.weakest).toMatch(/inconnu, à vérifier|déclaré, jamais vérifié sur place/);
      expect(c).toMatchObject({ schedule: 'asked', price: 'Prix inconnu' });
    }
    expect(await prisma.plan.count({ where: { userId: u.userId } })).toBe(before);
  });
  it('dit ce qui est supposé et accepte une correction', async () => {
    const a = await ask({ text: 'un musée' }).expect(200);
    expect(a.body.understood.assumed).toEqual(expect.arrayContaining(['date', 'startTime']));
    const b = await ask({ text: 'un musée', startTime: '15:00', returnBy: '18:00' }).expect(200);
    expect(b.body.understood).toMatchObject({ startTime: '15:00', returnBy: '18:00' });
    expect(b.body.understood.assumed).not.toContain('startTime');
  });
  it('ne devine pas un type de sortie', async () => {
    const r = await ask({ text: 'quelque chose de sympa' }).expect(200);
    expect(r.body).toMatchObject({ choices: [], understood: { activity: null } });
    expect(r.body.kinds).toHaveLength(6);
  });
  it('refuse une entrée invalide et un visiteur non connecté', async () => {
    await ask({ text: 'musée', startTime: '25:00' }).expect(400);
    await ask({ text: 'musée', autre: 1 }).expect(400);
  });
});
