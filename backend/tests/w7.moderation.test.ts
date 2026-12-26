import { randomUUID } from 'node:crypto';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { adultConsent, newUser, type TestUser } from './helpers';
import { prisma } from '../src/lib/prisma';
import { encryptText } from '../src/lib/crypto';

const root = '/api/v1/together';
const mod = '/api/v1/moderation';
const MIN = 60_000, DAY = 86400_000;
const teen = { ...adultConsent, birth: { year: new Date().getFullYear() - 16, month: 1 } };
const why = 'Messages insistants après un refus clair.';

// Les autres fichiers laissent des modérateurs dans la base de test : on ne compte que ceux du test en cours.
let others: string[] = [];
beforeEach(async () => {
  others = (await prisma.user.findMany({ where: { role: 'MODERATOR' }, select: { id: true } })).map((u) => u.id);
  await prisma.user.updateMany({ where: { id: { in: others } }, data: { role: 'USER' } });
});
afterEach(async () => {
  await prisma.user.updateMany({ where: { role: 'MODERATOR' }, data: { role: 'USER' } });
  await prisma.user.updateMany({ where: { id: { in: others } }, data: { role: 'MODERATOR' } });
});

async function moderator() {
  const m = await newUser();
  await prisma.user.update({ where: { id: m.userId }, data: { role: 'MODERATOR' } });
  return m;
}
async function join(u: TestUser, alias: string, extra: object = {}) {
  const r = await u.put(root + '/me', { alias, interests: ['concerts'], ...adultConsent, ...extra });
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return r.body.id as string;
}
/** Signalement direct en base : le parcours complet est couvert par les vagues 1 à 4. */
const report = (reporter: TestUser, target: TestUser, data: object = {}) => prisma.togetherReport.create({ data: {
  reporterId: reporter.userId, reportedId: target.userId, reportedAlias: 'Bruno', reason: 'HARASSMENT', ...data,
} });
const decide = (m: TestUser, id: string, body: object) => m.post(`${mod}/together/${id}/decision`, body);
const suspend = { decision: 'suspend', days: 30, explanation: why };
/** Suspension prise par [m] ; renvoie la mesure. */
async function suspended(a: TestUser, b: TestUser, m: TestUser, body: object = suspend) {
  const r = await report(a, b);
  expect((await decide(m, r.id, body)).status).toBe(204);
  return prisma.togetherSanction.findUniqueOrThrow({ where: { reportId: r.id } });
}
async function history(m: TestUser, filter = 'all') {
  const items: any[] = [];
  let next: string | null = null;
  do {
    const r = await m.get(`${mod}/history?filter=${filter}${next ? `&before=${encodeURIComponent(next)}` : ''}`);
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body.items.length).toBeLessThanOrEqual(20);
    items.push(...r.body.items);
    next = r.body.next;
  } while (next);
  return items;
}

describe('Vague 7 — droits', () => {
  it('sans rôle : 403 partout, rien ne change, aucune mise en cache', async () => {
    const [a, b, m, plain] = [await newUser(), await newUser(), await moderator(), await newUser()];
    const s = await suspended(a, b, m);
    const r = await report(a, b);
    const calls = [
      plain.get(mod + '/overview'), plain.get(mod + '/history'), plain.get(`${mod}/together/${r.id}`),
      plain.post(`${mod}/together/${r.id}/claim`), plain.del(`${mod}/together/${r.id}/claim`), plain.post(`${mod}/sanctions/${s.id}/lift`, { reason: why }),
      b.post(`${mod}/sanctions/${s.id}/lift`, { reason: why }),
    ];
    for (const x of await Promise.all(calls)) {
      expect([x.status, x.body.error.code, x.headers['cache-control']]).toEqual([403, 'forbidden', 'no-store']);
    }
    expect((await prisma.togetherReport.findUniqueOrThrow({ where: { id: r.id } })).claimedById).toBeNull();
    expect((await prisma.togetherSanction.findUniqueOrThrow({ where: { id: s.id } })).liftedAt).toBeNull();
    for (const path of ['/overview', '/history', `/together/${r.id}`, '/together', '/appeals', '/contributions']) {
      expect((await m.get(mod + path)).headers['cache-control'], path).toBe('no-store');
    }
  });

  it('jamais sur ce qui me concerne, comme personne signalée ou comme auteur du signalement', async () => {
    const [a, m, m2] = [await newUser(), await moderator(), await moderator()];
    const against = await report(a, m), mine = await report(m, a);
    for (const r of [against, mine]) {
      for (const x of [await m.get(`${mod}/together/${r.id}`), await m.post(`${mod}/together/${r.id}/claim`), await decide(m, r.id, suspend)]) {
        expect([x.status, x.body.error.code]).toEqual([403, 'self_moderation']);
      }
    }
    for (const r of [against, mine]) expect((await decide(m2, r.id, suspend)).status).toBe(204);
    const ids = (await prisma.togetherSanction.findMany({ where: { reportId: { in: [against.id, mine.id] } } })).map((s) => s.id);
    for (const id of ids) expect((await m.post(`${mod}/sanctions/${id}/lift`, { reason: why })).body.error.code).toBe('self_moderation');
    const seen = (await history(m)).map((x) => x.id), all = (await history(m2)).map((x) => x.id);
    for (const id of ids) { expect(seen).not.toContain(id); expect(all).toContain(id); }
  });

  it('réexamen : la personne qui avait signalé ne décide pas, même modératrice', async () => {
    const [b, m, reporter] = [await newUser(), await moderator(), await moderator()];
    const s = await suspended(reporter, b, m);
    expect((await b.post(`${root}/sanctions/${s.id}/appeal`, { message: 'Je conteste cette mesure.' })).status).toBe(204);
    const { id } = await prisma.togetherAppeal.findUniqueOrThrow({ where: { sanctionId: s.id } });
    expect((await reporter.get(mod + '/appeals')).body.items.map((x: any) => x.id)).not.toContain(id);
    const reply = { decision: 'uphold', reply: 'Les faits sont établis.' };
    expect((await reporter.post(`${mod}/appeals/${id}/decision`, reply)).body.error.code).toBe('self_moderation');
    // Personne d'autre n'est disponible : l'auteur de la mesure peut répondre, plutôt que personne.
    expect((await m.get(mod + '/appeals')).body.items.find((x: any) => x.id === id).canDecide).toBe(true);
    const third = await moderator();
    expect((await m.get(mod + '/appeals')).body.items.find((x: any) => x.id === id).canDecide).toBe(false);
    expect((await m.post(`${mod}/appeals/${id}/decision`, reply)).body.error.code).toBe('same_moderator');
    expect((await third.post(`${mod}/appeals/${id}/decision`, reply)).status).toBe(204);
  });
});

describe('Vague 7 — vue d’ensemble', () => {
  it('compteurs, mineurs, ancienneté, réexamens pour moi, équipe trop petite', async () => {
    const [a, b, t, m] = [await newUser(), await newUser(), await newUser(), await moderator()];
    await join(t, 'Ado', teen);
    const before = (await m.get(mod + '/overview')).body;
    expect(before.team).toEqual({ moderators: 1, needsMore: true });
    const oldest = new Date('2020-01-01T10:00:00.000Z');
    const old = await report(a, b, { createdAt: oldest });
    await report(t, a);
    await report(a, m); // Me concerne : jamais compté pour moi.
    const m2 = await moderator();
    const s = await suspended(t, b, m);
    expect((await b.post(`${root}/sanctions/${s.id}/appeal`, { message: 'Je conteste cette mesure.' })).status).toBe(204);
    expect((await m2.post(`${mod}/together/${old.id}/claim`)).status).toBe(200);
    const [mine, hers] = [(await m.get(mod + '/overview')).body, (await m2.get(mod + '/overview')).body];
    expect(mine.together.count - before.together.count).toBe(2);
    expect(mine.together.urgent - before.together.urgent).toBe(1);
    expect(mine.together.oldestAt).toBe(oldest.toISOString());
    expect(mine.together.claimedByOthers - before.together.claimedByOthers).toBe(1);
    expect(hers.together.claimedByMe).toBe(1);
    expect(mine.activeMeasures - before.activeMeasures).toBe(1);
    expect(mine.team).toEqual({ moderators: 2, needsMore: false });
    expect(mine.appeals.count - before.appeals.count).toBe(1);
    expect(hers.appeals.forMe).toBe(mine.appeals.forMe + 1);
    for (const k of ['contributions', 'reports', 'obstacles']) expect(typeof mine[k].count).toBe('number');
    await prisma.togetherReport.delete({ where: { id: old.id } });
  });
});

describe('Vague 7 — dossier', () => {
  it('mesures précédentes, sans identité ni identifiant ; le message n’est plus montré après la décision', async () => {
    const [a, b, c, m, m2] = [await newUser({ displayName: 'Alice Secrète' }), await newUser(), await newUser(), await moderator(), await moderator()];
    await join(a, 'Alice'); await join(b, 'Bruno neuf');
    const s = await suspended(a, b, m, { ...suspend, note: 'note interne' });
    await prisma.togetherSanction.create({ data: { userId: b.userId, kind: 'WARNING', reason: 'SPAM', createdAt: new Date(Date.now() - 400 * DAY) } });
    await report(c, b);
    const r = await report(a, b, { evidenceEnc: encryptText('Réponds-moi !') });
    const d = (await m2.get(`${mod}/together/${r.id}`)).body;
    expect(d).toMatchObject({ status: 'OPEN', evidence: 'Réponds-moi !', reportedAlias: 'Bruno', currentAlias: 'Bruno neuf', otherOpenReports: 1, claim: null, previous: { SUSPENSION: 1 } });
    expect(d.measures).toHaveLength(1); // L'avertissement de plus d'un an n'est plus montré.
    expect(d.measures[0]).toMatchObject({ id: s.id, kind: 'SUSPENSION', state: 'ACTIVE', explanation: why, author: 'OTHER', appeal: null });
    expect((await m.get(`${mod}/together/${r.id}`)).body.measures[0].author).toBe('ME');
    const raw = JSON.stringify([d, (await m2.get(mod + '/overview')).body, await history(m2)]);
    for (const secret of [a.userId, b.userId, c.userId, m.userId, m2.userId, a.email, m.email, 'Alice', 'reporterId', 'reportedId', 'moderatorId', 'claimedById', 'liftedById']) expect(raw).not.toContain(secret);
    expect((await decide(m2, r.id, { decision: 'reject' })).status).toBe(204);
    expect((await m.get(`${mod}/together/${r.id}`)).body).toMatchObject({ status: 'REJECTED', evidence: null });
    expect((await m.get(`${mod}/together/${randomUUID()}`)).status).toBe(404);
    expect((await m.get(`${mod}/together/pas-un-code`)).status).toBe(400);
  });
});

describe('Vague 7 — prise en charge', () => {
  it('concurrence : une seule personne l’obtient, l’autre ne peut pas décider', async () => {
    const [a, b, m, m2] = [await newUser(), await newUser(), await moderator(), await moderator()];
    const r = await report(a, b);
    const both = await Promise.all([m, m2].map((x) => x.post(`${mod}/together/${r.id}/claim`)));
    expect(both.map((x) => x.status).sort()).toEqual([200, 409]);
    const [winner, loser] = both[0].status === 200 ? [m, m2] : [m2, m];
    expect(both.find((x) => x.status === 409)!.body.error.code).toBe('report_claimed');
    const list = async (u: TestUser) => (await u.get(mod + '/together')).body.items.find((x: any) => x.id === r.id).claim;
    expect(await list(winner)).toMatchObject({ mine: true });
    expect(await list(loser)).toMatchObject({ mine: false });
    expect((await decide(loser, r.id, suspend)).body.error.code).toBe('report_claimed');
    expect((await loser.del(`${mod}/together/${r.id}/claim`)).status).toBe(204); // Sans effet sur celle d'une autre personne.
    expect((await list(winner)).mine).toBe(true);
    expect((await decide(winner, r.id, suspend)).status).toBe(204);
    expect(await prisma.togetherReport.findUniqueOrThrow({ where: { id: r.id } })).toMatchObject({ claimedById: null, claimedAt: null, status: 'RESOLVED' });
    expect((await loser.post(`${mod}/together/${r.id}/claim`)).body.error.code).toBe('already_moderated');
  });

  it('ne bloque jamais : libération, expiration sans prolongation, rôle retiré, compte supprimé', async () => {
    const [a, b, m, m2] = [await newUser(), await newUser(), await moderator(), await moderator()];
    const r = await report(a, b);
    const url = `${mod}/together/${r.id}/claim`;
    const first = (await m.post(url)).body.claim;
    expect(Date.parse(first.until) - Date.now()).toBeLessThanOrEqual(30 * MIN);
    await prisma.togetherReport.update({ where: { id: r.id }, data: { claimedAt: new Date(Date.now() - 20 * MIN) } });
    // Redemander ne prolonge pas.
    expect(Date.parse((await m.post(url)).body.claim.until) - Date.now()).toBeLessThan(11 * MIN);
    expect((await m2.post(url)).status).toBe(409);
    expect((await m.del(url)).status).toBe(204);
    expect((await m2.post(url)).status).toBe(200);
    await prisma.togetherReport.update({ where: { id: r.id }, data: { claimedAt: new Date(Date.now() - 31 * MIN) } });
    expect((await m.get(`${mod}/together/${r.id}`)).body.claim).toBeNull();
    expect((await m.post(url)).status).toBe(200);
    await prisma.user.update({ where: { id: m.userId }, data: { role: 'USER' } });
    expect((await m2.post(url)).status).toBe(200);
    expect((await m2.del('/api/v1/me', { password: m2.password })).status).toBe(204);
    const m3 = await moderator();
    expect((await decide(m3, r.id, { decision: 'reject' })).status).toBe(204);
  });
});

describe('Vague 7 — historique', () => {
  it('décisions de chaque type, auteur désigné sans nom, filtres et pages sans trou ni doublon', async () => {
    const [a, b, m, m2] = [await newUser(), await newUser(), await moderator(), await moderator()];
    const s = await suspended(a, b, m, { ...suspend, note: 'à surveiller' });
    const other = await suspended(a, b, m);
    expect((await b.post(`${root}/sanctions/${other.id}/appeal`, { message: 'Je conteste cette mesure.' })).status).toBe(204);
    const appeal = await prisma.togetherAppeal.findUniqueOrThrow({ where: { sanctionId: other.id } });
    expect((await m2.post(`${mod}/appeals/${appeal.id}/decision`, { decision: 'overturn', reply: 'Mesure annulée après relecture.' })).status).toBe(204);
    const refused = await report(a, b);
    expect((await decide(m2, refused.id, { decision: 'reject', note: 'rien à reprocher' })).status).toBe(204);
    expect((await m2.post(`${mod}/sanctions/${s.id}/lift`, { reason: 'Situation réglée entre les deux personnes.' })).status).toBe(204);
    // Même milliseconde : l'ordre reste stable d'une page à l'autre.
    const at = new Date();
    await prisma.togetherReport.createMany({ data: Array.from({ length: 45 }, () => ({ reporterId: a.userId, reportedId: b.userId, reportedAlias: 'Bruno', reason: 'SPAM' as const, status: 'REJECTED' as const, moderatedAt: at, moderatorId: m.userId })) });

    const all = await history(m);
    const keys = all.map((x) => x.type + x.id);
    expect(new Set(keys).size).toBe(keys.length);
    expect(all.filter((x) => x.type === 'DISMISSAL' && x.at === at.toISOString())).toHaveLength(45);
    const dates = all.map((x) => Date.parse(x.at));
    expect([...dates].sort((x, y) => y - x)).toEqual(dates);
    const find = (type: string, id: string) => all.find((x) => x.type === type && x.id === id);
    expect(find('MEASURE', s.id)).toMatchObject({ author: 'ME', kind: 'SUSPENSION', state: 'LIFTED', canLift: false, text: why, note: 'à surveiller', alias: 'Bruno' });
    expect(find('LIFT', s.id)).toMatchObject({ author: 'OTHER', text: 'Situation réglée entre les deux personnes.' });
    expect(find('LIFT', other.id)).toBeUndefined(); // Déjà présent comme réexamen.
    expect(find('APPEAL', appeal.id)).toMatchObject({ author: 'OTHER', outcome: 'OVERTURNED', text: 'Mesure annulée après relecture.' });
    expect(find('DISMISSAL', refused.id)).toMatchObject({ author: 'OTHER', note: 'rien à reprocher', text: null });
    expect(JSON.stringify(all)).not.toContain('@');
    for (const [filter, type] of [['measures', 'MEASURE'], ['dismissals', 'DISMISSAL'], ['appeals', 'APPEAL'], ['lifts', 'LIFT']]) {
      const items = await history(m, filter);
      expect(items.map((x) => x.type + x.id)).toEqual(all.filter((x) => x.type === type).map((x) => x.type + x.id));
    }
    for (const bad of ['?filter=tout', '?before=hier', `?before=2026-99-99T00:00:00.000Z~${randomUUID()}~LIFT`]) expect((await m.get(mod + '/history' + bad)).status, bad).toBe(400);
    // La note interne est chiffrée en base.
    expect((await prisma.togetherReport.findUniqueOrThrow({ where: { id: refused.id } })).moderationNote).toMatch(/^v1\./);
    // L'auteur d'une décision dont le compte est supprimé devient anonyme ; la décision reste.
    expect((await m2.del('/api/v1/me', { password: m2.password })).status).toBe(204);
    expect((await history(m, 'lifts')).find((x) => x.id === s.id).author).toBeNull();
  });

  it('mesures en cours : une ancienne exclusion reste visible, pas les avertissements ni les mesures finies', async () => {
    const [b, m] = [await newUser(), await moderator()];
    const make = (kind: 'WARNING' | 'EXCLUSION' | 'RESTRICTION', days: number, endsAt: Date | null = null) =>
      prisma.togetherSanction.create({ data: { userId: b.userId, kind, reason: 'SPAM', createdAt: new Date(Date.now() - days * DAY), endsAt } });
    const [old, warn, done] = [await make('EXCLUSION', 500), await make('WARNING', 1), await make('RESTRICTION', 10, new Date(Date.now() - DAY))];
    const active = (await history(m, 'active')).filter((x) => [old.id, warn.id, done.id].includes(x.id));
    expect(active).toHaveLength(1);
    expect(active[0]).toMatchObject({ id: old.id, canLift: true, author: null, alias: null });
    expect((await history(m)).map((x) => x.id)).not.toContain(old.id);
  });
});

describe('Vague 7 — levée anticipée', () => {
  it('motif obligatoire, chiffré, lu par la personne ; accès rendu ; une seule levée passe', async () => {
    const [a, b, m, m2] = [await newUser(), await newUser(), await moderator(), await moderator()];
    await join(b, 'Bruno');
    const s = await suspended(a, b, m);
    expect((await b.post(`${root}/sanctions/${s.id}/acknowledge`)).status).toBe(204);
    expect((await b.get(root + '/groups')).status).toBe(403);
    const url = `${mod}/sanctions/${s.id}/lift`;
    expect((await m.post(url, { reason: 'ok' })).status).toBe(400);
    expect((await m.post(url)).status).toBe(400);
    const reason = 'La situation est réglée, vous pouvez revenir.';
    const both = await Promise.all([m, m2].map((x) => x.post(url, { reason })));
    expect(both.map((x) => x.status).sort()).toEqual([204, 409]);
    expect((await b.get(root + '/groups')).status).toBe(200);
    // De nouveau à lire, avec le motif, sans dire qui a décidé.
    const seen = (await b.get(root)).body.sanction;
    expect(seen).toMatchObject({ id: s.id, state: 'LIFTED', liftReason: reason, acknowledged: false, canAppeal: false });
    expect(JSON.stringify(seen)).not.toMatch(new RegExp(`${m.userId}|${m2.userId}|liftedBy`));
    expect((await b.get('/api/v1/me/export')).body.togetherSanctions[0].liftReason).toBe(reason);
    expect((await prisma.togetherSanction.findUniqueOrThrow({ where: { id: s.id } })).liftReasonEnc).toMatch(/^v1\./);
  });

  it('refusée pour un avertissement, une mesure terminée ou un réexamen en attente ; une exclusion levée rend le profil possible', async () => {
    const [a, b, c, m] = [await newUser(), await newUser(), await newUser(), await moderator()];
    await join(b, 'Bruno'); await join(c, 'Chloé');
    const lift = (id: string) => m.post(`${mod}/sanctions/${id}/lift`, { reason: 'Mesure levée avant la fin.' });
    const warning = await suspended(a, b, m, { decision: 'warn', explanation: why });
    expect((await lift(warning.id)).body.error.code).toBe('not_liftable');
    const over = await suspended(a, b, m);
    await prisma.togetherSanction.update({ where: { id: over.id }, data: { endsAt: new Date(Date.now() - 1000) } });
    expect((await lift(over.id)).body.error.code).toBe('not_liftable');
    expect((await lift(randomUUID())).status).toBe(404);
    const contested = await suspended(a, b, m);
    expect((await b.post(`${root}/sanctions/${contested.id}/appeal`, { message: 'Je conteste cette mesure.' })).status).toBe(204);
    expect((await lift(contested.id)).body.error.code).toBe('appeal_open');
    expect((await history(m, 'active')).find((x) => x.id === contested.id)).toMatchObject({ canLift: false, appealOpen: true });
    const out = await suspended(a, c, m, { decision: 'remove', explanation: why });
    expect((await c.put(root + '/me', { alias: 'Chloé', ...adultConsent })).body.error.code).toBe('together_excluded');
    expect((await lift(out.id)).status).toBe(204);
    await join(c, 'Chloé');
  });
});
