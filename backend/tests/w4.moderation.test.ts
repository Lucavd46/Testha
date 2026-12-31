import { randomUUID } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { adultConsent, newUser, type TestUser } from './helpers';
import { prisma } from '../src/lib/prisma';
import { encryptText } from '../src/lib/crypto';
import { purgeEvidence } from '../src/modules/moderation/together';
import { agePolicy } from '../src/modules/together/safety';

const root = '/api/v1/together';
const mod = '/api/v1/moderation';
const DAY = 86400_000;
const thisYear = new Date().getFullYear();
const teen = { ...adultConsent, birth: { year: thisYear - 16, month: 1 } };
const why = 'Messages insistants après un refus clair.';

async function join(u: TestUser, alias: string, extra: object = {}) {
  const r = await u.put(root + '/me', { alias, interests: ['concerts'], ...adultConsent, ...extra });
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return r.body.id as string;
}
async function moderator() {
  const m = await newUser();
  await prisma.user.update({ where: { id: m.userId }, data: { role: 'MODERATOR' } });
  return m;
}
const dash = async (u: TestUser) => (await u.get(root)).body;
async function friends(a: TestUser, b: TestUser, pa: string, pb: string) {
  expect((await a.post(root + '/invitations', { profileId: pb })).status).toBe(204);
  const c = (await dash(b)).connections.find((x: any) => x.profile.id === pa);
  expect((await b.post(root + '/connections/' + c.id + '/accept')).status).toBe(204);
  return c.id as string;
}
/** Signale puis sanctionne ; renvoie la mesure telle que la personne la voit. */
async function sanction(reporter: TestUser, target: TestUser, profileId: string, m: TestUser, body: object) {
  expect((await reporter.post(root + '/reports', { profileId, reason: 'HARASSMENT' })).status).toBe(204);
  const report = await prisma.togetherReport.findFirstOrThrow({ where: { reportedId: target.userId, status: 'OPEN' } });
  const r = await m.post(`${mod}/together/${report.id}/decision`, body);
  expect(r.status, JSON.stringify(r.body)).toBe(204);
  return { report, sanction: (await target.get(root + '/sanctions')).body.items[0] };
}

describe('Vague 4 — sanctions graduées', () => {
  it('avertissement : motif lisible, rien n’est bloqué, confirmation de lecture', async () => {
    const [a, b, m] = [await newUser(), await newUser(), await moderator()];
    await join(a, 'Alice'); const pb = await join(b, 'Bruno');
    const { sanction: s } = await sanction(a, b, pb, m, { decision: 'warn', explanation: why, note: 'note interne secrète' });
    expect(s).toMatchObject({ kind: 'WARNING', reason: 'HARASSMENT', explanation: why, state: 'ACTIVE', acknowledged: false, canAppeal: true, endsAt: null });
    const seen = JSON.stringify([(await b.get(root + '/sanctions')).body, await dash(b)]);
    for (const secret of [a.userId, m.userId, 'note interne', 'Alice', 'moderatorId', 'reportId']) expect(seen).not.toContain(secret);
    expect((await dash(b)).sanction.id).toBe(s.id);
    expect((await b.post(root + '/groups', { clientId: randomUUID(), name: 'Encore possible' })).status).toBe(200);
    expect((await a.post(`${root}/sanctions/${s.id}/acknowledge`)).status).toBe(404);
    expect((await b.post(`${root}/sanctions/${s.id}/acknowledge`)).status).toBe(204);
    expect((await dash(b)).sanction).toBeUndefined();
    const raw = await prisma.$queryRaw<{ explanationEnc: string }[]>`SELECT "explanationEnc" FROM "TogetherSanction" WHERE "id" = ${s.id}`;
    expect(raw[0].explanationEnc).toMatch(/^v1\./);
  });

  it('écriture suspendue : lire et se protéger restent possibles, puis tout revient à la fin', async () => {
    const [a, b, m] = [await newUser(), await newUser(), await moderator()];
    const pa = await join(a, 'Alice'), pb = await join(b, 'Bruno');
    const link = await friends(a, b, pa, pb);
    const { sanction: s } = await sanction(a, b, pb, m, { decision: 'restrict', days: 7, explanation: why });
    expect(Date.parse(s.endsAt) - Date.parse(s.createdAt)).toBe(7 * DAY);
    const say = () => b.post(`${root}/connections/${link}/messages`, { clientId: randomUUID(), content: 'Bonjour' });
    const blocked = await say();
    expect(blocked.status).toBe(403);
    expect(blocked.body.error.code).toBe('together_restricted');
    expect((await b.post(root + '/groups', { clientId: randomUUID(), name: 'Nouveau groupe' })).status).toBe(403);
    expect((await b.post(root + '/invitations', { profileId: pa })).status).toBe(403);
    expect((await b.put(root + '/me', { alias: 'Insulte', acceptPublicProfile: true })).status).toBe(403);
    // Majuscules et barre finale : pas de contournement.
    expect((await b.post(`${root.replace('together', 'Together')}/GROUPS/`, { clientId: randomUUID(), name: 'Nouveau groupe' })).status).toBe(403);
    expect((await b.get(`${root}/connections/${link}/thread`)).status).toBe(200);
    expect((await b.post(root + '/reports', { profileId: pa, reason: 'OTHER' })).status).toBe(204);
    expect((await b.put(root + '/blocks', { profileId: pa })).status).toBe(204);
    await prisma.togetherSanction.update({ where: { id: s.id }, data: { endsAt: new Date(Date.now() - 1000) } });
    expect((await b.post(root + '/groups', { clientId: randomUUID(), name: 'Nouveau groupe' })).status).toBe(200);
    expect((await b.get(root + '/sanctions')).body.items[0].state).toBe('ENDED');
  });

  it('accès suspendu : invisible et non joignable, export et suppression toujours ouverts', async () => {
    const [a, b, c, m] = [await newUser(), await newUser(), await newUser(), await moderator()];
    const pa = await join(a, 'Alice'); await join(c, 'Chloe');
    const alias = 'Bruno ' + randomUUID().replace(/[^a-f]/g, '').slice(0, 8);
    const pb = await join(b, alias, { discoverable: true });
    await friends(a, b, pa, pb);
    const listed = async () => (await c.get(root + '/discover?q=' + encodeURIComponent(alias))).body.items.length;
    expect(await listed()).toBe(1);
    await sanction(a, b, pb, m, { decision: 'suspend', days: 30, explanation: why });
    expect(await listed()).toBe(0);
    expect((await c.post(root + '/invitations', { profileId: pb })).status).toBe(404);
    for (const path of ['/groups', '/discover', '/activity', '/notifications']) {
      const r = await b.get(root + path);
      expect([path, r.status, r.body.error?.code]).toEqual([path, 403, 'together_suspended']);
    }
    const d = await dash(b);
    expect(d.connections).toEqual([]);
    expect(d.sanction.kind).toBe('SUSPENSION');
    const exp = (await b.get('/api/v1/me/export')).body;
    expect(exp.together.connections).toHaveLength(1);
    expect(exp.togetherSanctions[0].explanation).toBe(why);
    // Le reste de l'application n'est jamais touché.
    expect((await b.get('/api/v1/home')).status).toBe(200);
    // Supprimer puis recréer le profil ne lève pas la suspension.
    expect((await b.del(root + '/me')).status).toBe(204);
    expect((await b.put(root + '/me', { alias: 'Bruno neuf', acceptPublicProfile: true })).body.error.code).toBe('together_suspended');
  });

  it('exclusion : le profil retiré ne peut plus être recréé (faille signalée en V4)', async () => {
    const [a, b, m] = [await newUser(), await newUser(), await moderator()];
    await join(a, 'Alice'); const pb = await join(b, 'Bruno');
    await sanction(a, b, pb, m, { decision: 'remove', explanation: why });
    expect((await dash(b)).me).toBeNull();
    const again = await b.put(root + '/me', { alias: 'Bruno bis', ...adultConsent });
    expect([again.status, again.body.error.code]).toEqual([403, 'together_excluded']);
    expect(await prisma.togetherProfile.count({ where: { userId: b.userId } })).toBe(0);
    expect((await b.get('/api/v1/me/profile')).status).toBe(200);
  });

  it('décision : durée cohérente, une seule décision passe en concurrence, historique visible', async () => {
    const [a, b, m, m2, plain] = [await newUser(), await newUser(), await moderator(), await moderator(), await newUser()];
    await join(a, 'Alice'); const pb = await join(b, 'Bruno');
    await sanction(a, b, pb, m, { decision: 'warn', explanation: why });
    expect((await a.post(root + '/reports', { profileId: pb, reason: 'SPAM' })).status).toBe(204);
    // Par identifiant : d'autres « Bruno » peuvent rester dans la file après une exécution précédente.
    const { id } = await prisma.togetherReport.findFirstOrThrow({ where: { reportedId: b.userId, status: 'OPEN' } });
    const item = (await m.get(mod + '/together')).body.items.find((x: any) => x.id === id);
    expect(item).toMatchObject({ previous: { WARNING: 1 }, active: null, minorInvolved: false });
    expect(JSON.stringify(item)).not.toContain(b.userId);
    const url = `${mod}/together/${item.id}/decision`;
    expect((await plain.post(url, { decision: 'warn' })).status).toBe(403);
    expect((await m.post(url, { decision: 'suspend', explanation: why })).status).toBe(400);
    expect((await m.post(url, { decision: 'warn', days: 3, explanation: why })).status).toBe(400);
    expect((await m.post(url, { decision: 'reject', explanation: why })).status).toBe(400);
    const both = await Promise.all([m.post(url, { decision: 'restrict', days: 1, explanation: why }), m2.post(url, { decision: 'suspend', days: 1, explanation: why })]);
    expect(both.map((r) => r.status).sort()).toEqual([204, 409]);
    expect(await prisma.togetherSanction.count({ where: { userId: b.userId } })).toBe(2);
  });
});

describe('Vague 4 — recours', () => {
  it('un seul recours, traité par une autre personne, réponse visible et accès rendu', async () => {
    const [a, b, m, m2] = [await newUser(), await newUser(), await moderator(), await moderator()];
    await join(a, 'Alice'); const pb = await join(b, 'Bruno');
    const { sanction: s } = await sanction(a, b, pb, m, { decision: 'remove', explanation: why });
    const url = `${root}/sanctions/${s.id}/appeal`;
    expect((await a.post(url, { message: 'Ce n’est pas ma sanction' })).status).toBe(404);
    expect((await b.post(url, { message: 'non' })).status).toBe(400);
    const twice = await Promise.all([1, 2].map(() => b.post(url, { message: 'Il y a erreur sur la personne.' })));
    expect(twice.map((r) => r.status).sort()).toEqual([204, 409]);
    const mine = (await m.get(mod + '/appeals')).body.items.find((x: any) => x.message === 'Il y a erreur sur la personne.' && x.mine);
    expect(mine).toMatchObject({ canDecide: false, kind: 'EXCLUSION', explanation: why });
    expect(JSON.stringify(mine)).not.toContain(b.userId);
    const decide = `${mod}/appeals/${mine.id}/decision`;
    expect((await m.post(decide, { decision: 'overturn', reply: 'Je change d’avis.' })).body.error.code).toBe('same_moderator');
    expect((await m2.post(decide, { decision: 'overturn' })).status).toBe(400);
    expect((await b.get(mod + '/appeals')).status).toBe(403);
    expect((await m2.post(decide, { decision: 'overturn', reply: 'Vous aviez raison, mesure annulée.' })).status).toBe(204);
    expect((await m2.post(decide, { decision: 'uphold', reply: 'Finalement, maintenue.' })).status).toBe(409);
    const d = await dash(b);
    expect(d.sanction).toMatchObject({ state: 'LIFTED', canAppeal: false, appeal: { status: 'OVERTURNED', reply: 'Vous aviez raison, mesure annulée.' } });
    await join(b, 'Bruno retour');
  });

  it('recours refusé : la mesure continue ; délai dépassé : plus de recours', async () => {
    const [a, b, m, m2] = [await newUser(), await newUser(), await moderator(), await moderator()];
    await join(a, 'Alice'); const pb = await join(b, 'Bruno');
    const { sanction: s } = await sanction(a, b, pb, m, { decision: 'suspend', days: 10, explanation: why });
    expect((await b.post(`${root}/sanctions/${s.id}/appeal`, { message: 'Je conteste cette mesure.' })).status).toBe(204);
    const appeal = await prisma.togetherAppeal.findUniqueOrThrow({ where: { sanctionId: s.id } });
    expect(appeal.messageEnc).toMatch(/^v1\./);
    expect((await m2.post(`${mod}/appeals/${appeal.id}/decision`, { decision: 'uphold', reply: 'Les faits sont établis.' })).status).toBe(204);
    expect((await b.get(root + '/groups')).status).toBe(403);
    const old = await prisma.togetherSanction.create({ data: { userId: b.userId, kind: 'WARNING', reason: 'SPAM', createdAt: new Date(Date.now() - 184 * DAY) } });
    expect((await b.post(`${root}/sanctions/${old.id}/appeal`, { message: 'Je conteste cette mesure.' })).body.error.code).toBe('appeal_closed');
  });

  it('les extraits signalés sont effacés après le délai, sauf recours en attente', async () => {
    const [a, b] = [await newUser(), await newUser()];
    const make = (status: 'OPEN' | 'RESOLVED', days: number) => prisma.togetherReport.create({ data: {
      reporterId: a.userId, reportedId: b.userId, reportedAlias: 'Bruno', reason: 'SPAM', evidenceEnc: encryptText('extrait'), status, moderatedAt: status === 'OPEN' ? null : new Date(Date.now() - days * DAY),
    } });
    const [open, recent, old, contested] = [await make('OPEN', 0), await make('RESOLVED', 100), await make('RESOLVED', 200), await make('RESOLVED', 200)];
    await prisma.togetherSanction.create({ data: { userId: b.userId, kind: 'WARNING', reason: 'SPAM', reportId: contested.id, appeal: { create: { messageEnc: encryptText('Je conteste.') } } } });
    await purgeEvidence();
    const kept = async (id: string) => (await prisma.togetherReport.findUniqueOrThrow({ where: { id } })).evidenceEnc !== null;
    expect([await kept(open.id), await kept(recent.id), await kept(old.id), await kept(contested.id)]).toEqual([true, true, false, true]);
  });
});

describe('Vague 4 — âge et règles', () => {
  it('calcul d’âge : jamais trop tôt, aucune date gardée pour un adulte', () => {
    const now = new Date('2026-12-25T12:00:00Z');
    expect(agePolicy({ year: 1990, month: 6 }, now)).toEqual({ eligibleFrom: null, adultFrom: null });
    // Né en décembre 2011 : 15 ans en décembre 2026, admis au 1er janvier 2027 (heure de Paris).
    expect(agePolicy({ year: 2011, month: 12 }, now).eligibleFrom?.toISOString()).toBe('2026-12-31T23:00:00.000Z');
    expect(agePolicy({ year: 2011, month: 11 }, now)).toEqual({ eligibleFrom: null, adultFrom: new Date('2029-11-30T23:00:00.000Z') });
    expect(agePolicy({ year: 2008, month: 12 }, now).adultFrom).not.toBeNull();
    expect(agePolicy({ year: 2008, month: 11 }, now).adultFrom).toBeNull();
  });

  it('âge et règles obligatoires ; moins de 15 ans refusé sans seconde chance ; rien de public', async () => {
    const u = await newUser(), child = await newUser();
    const base = { alias: 'Camille', acceptPublicProfile: true };
    expect((await u.put(root + '/me', { ...base, acceptRules: adultConsent.acceptRules })).body.error.code).toBe('together_birth_required');
    expect((await u.put(root + '/me', { ...base, birth: adultConsent.birth })).body.error.code).toBe('together_rules_required');
    expect((await u.put(root + '/me', { ...base, ...adultConsent, acceptRules: 'ancienne' })).body.error.code).toBe('together_rules_required');
    expect((await u.put(root + '/me', { ...base, ...adultConsent, birth: { year: thisYear + 1, month: 1 } })).status).toBe(400);
    const rules = (await u.get(root + '/rules')).body;
    expect(rules.version).toBe(adultConsent.acceptRules);
    const me = await u.put(root + '/me', { ...base, ...adultConsent });
    expect(Object.keys(me.body).sort()).toEqual(['alias', 'discoverable', 'id', 'interests']);
    // Déjà déclaré : une simple modification ne redemande rien.
    expect((await u.put(root + '/me', { ...base, alias: 'Camille B' })).status).toBe(200);

    const young = { ...base, ...adultConsent, birth: { year: thisYear - 12, month: 1 } };
    expect((await child.put(root + '/me', young)).body.error.code).toBe('together_too_young');
    expect((await child.put(root + '/me', { ...base, ...adultConsent })).body.error.code).toBe('together_too_young');
    expect(await dash(child)).toMatchObject({ me: null, tooYoung: true });
  });

  it('mineurs et adultes : aucun contact, aucun groupe commun, pas d’annuaire', async () => {
    const [adult, t1, t2, t3] = [await newUser(), await newUser(), await newUser(), await newUser()];
    const pa = await join(adult, 'Adulte');
    expect((await t1.put(root + '/me', { alias: 'Ado', ...teen, discoverable: true })).body.error.code).toBe('together_minor_directory');
    const p1 = await join(t1, 'Ado un', teen), p2 = await join(t2, 'Ado deux', teen);
    expect((await dash(t1)).minor).toBe(true);
    expect((await t1.get(root + '/discover')).body.error.code).toBe('together_minor_directory');
    const unknown = await adult.post(root + '/invitations', { profileId: randomUUID() });
    const refused = await adult.post(root + '/invitations', { profileId: p1 });
    expect([refused.status, refused.body]).toEqual([unknown.status, unknown.body]); // Indiscernable d'un code inconnu.
    expect((await t1.post(root + '/invitations', { profileId: pa })).status).toBe(404);
    const link = await friends(t1, t2, p1, p2);
    expect(link).toBeTruthy();

    // t1 devient majeur : ses contacts restent, mais un adulte ne peut pas rejoindre son groupe avec un mineur.
    const g = `${root}/groups/${(await t1.post(root + '/groups', { clientId: randomUUID(), name: 'Entre amis' })).body.id}`;
    expect((await t1.post(g + '/invitations', { profileId: p2 })).status).toBe(204);
    expect((await t2.post(g + '/accept')).status).toBe(204);
    await prisma.togetherEligibility.update({ where: { userId: t1.userId }, data: { adultFrom: new Date(Date.now() - 1000) } });
    await friends(t1, adult, p1, pa);
    expect((await t1.post(g + '/invitations', { profileId: pa })).status).toBe(404);
    // Même contrôle à l'acceptation, si une invitation existait déjà.
    await prisma.togetherGroupMember.create({ data: { groupId: g.split('/').pop()!, profileId: pa } });
    expect((await adult.post(g + '/accept')).status).toBe(404);
    // Une demande en attente ne passe pas non plus la frontière.
    const p3 = await join(t3, 'Ado trois', teen);
    expect((await t2.post(root + '/invitations', { profileId: p3 })).status).toBe(204);
    await prisma.togetherEligibility.update({ where: { userId: t3.userId }, data: { adultFrom: new Date(Date.now() - 1000) } });
    const pending = (await dash(t3)).connections[0];
    expect((await t3.post(`${root}/connections/${pending.id}/accept`)).status).toBe(404);
  });

  it('profil d’avant la vague 4 : masqué jusqu’à confirmation, remis à zéro si des mineurs y sont mêlés', async () => {
    const [old, other] = [await newUser(), await newUser()];
    const alias = 'Ancien ' + randomUUID().replace(/[^a-f]/g, '').slice(0, 8);
    const po = await join(old, alias, { discoverable: true }), px = await join(other, 'Autre');
    await friends(old, other, po, px);
    const third = await newUser(); await join(third, 'Tiers');
    await prisma.togetherEligibility.delete({ where: { userId: old.userId } });
    expect((await dash(old)).mustConfirm).toBe(true);
    expect((await old.get(root + '/groups')).body.error.code).toBe('together_confirm');
    expect((await third.get(root + '/discover?q=' + encodeURIComponent(alias))).body.items).toEqual([]);
    expect((await third.post(root + '/invitations', { profileId: po })).status).toBe(404);
    expect(await join(old, alias)).toBe(po); // Adulte : profil et contacts conservés.
    expect((await dash(old)).connections).toHaveLength(1);
    await prisma.togetherEligibility.delete({ where: { userId: old.userId } });
    expect(await join(old, alias, teen)).not.toBe(po);
    expect((await dash(old)).connections).toEqual([]);
    expect((await dash(other)).connections).toEqual([]);
  });

  it('un signalement qui concerne un mineur passe en premier', async () => {
    const [a, b, t1, t2, m] = [await newUser(), await newUser(), await newUser(), await newUser(), await moderator()];
    await join(a, 'Alice'); const pb = await join(b, 'Bruno');
    await join(t1, 'Ado un', teen); const p2 = await join(t2, 'Ado deux', teen);
    expect((await a.post(root + '/reports', { profileId: pb, reason: 'SPAM' })).status).toBe(204);
    expect((await t1.post(root + '/reports', { profileId: p2, reason: 'OTHER' })).status).toBe(204);
    const items = (await m.get(mod + '/together')).body.items as any[];
    const last = items.map((x) => x.minorInvolved || x.reason === 'MINOR_SAFETY').lastIndexOf(true);
    expect(last).toBeGreaterThanOrEqual(0);
    expect(items.slice(0, last + 1).every((x) => x.minorInvolved || x.reason === 'MINOR_SAFETY')).toBe(true);
    expect((await a.get('/api/v1/me/export')).body.togetherEligibility).toMatchObject({ adultFrom: null, eligibleFrom: null });
  });
});
