// Sécurité de Freedom Together : âge, règles acceptées, sanctions et recours.
// Tout est lié au compte, jamais au profil : supprimer puis recréer un profil n'efface rien.
import { Router, type NextFunction, type Request, type Response } from 'express';
import { z } from 'zod';
import type { TogetherSanctionKind } from '@prisma/client';
import { prisma, type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { decryptText, encryptText } from '../../lib/crypto';
import { ah, HttpError, notFound } from '../../lib/errors';
import { localParts, zoned } from '../../lib/tz';
import { serial } from './core';
import { MIN_AGE, RULES_VERSION, communityRules } from './rules';

const DAY = 86400_000;
/** Délai pour contester une mesure. Les extraits signalés sont gardés au moins aussi longtemps. */
export const APPEAL_DAYS = 183;

// ── Âge et règles ──
export const birthSchema = z.object({
  year: z.number().int().min(1900).max(2100),
  month: z.number().int().min(1).max(12),
}).strict();
export type Birth = z.infer<typeof birthSchema>;

/**
 * Seuls le mois et l'année sont demandés. L'âge est atteint au premier jour du mois suivant,
 * donc jamais trop tôt. Seules les dates encore à venir sont enregistrées : aucune pour un adulte,
 * et pour un mineur de quoi déduire son mois de naissance (indispensable pour appliquer la règle).
 */
export function agePolicy(birth: Birth, now = new Date()) {
  const turns = (age: number) => zoned(birth.year + age, birth.month + 1, 1);
  const future = (d: Date) => (d > now ? d : null);
  return { eligibleFrom: future(turns(MIN_AGE)), adultFrom: future(turns(18)) };
}

type Eligibility = { eligibleFrom: Date | null; adultFrom: Date | null; rulesVersion: string | null };
export const isMinor = (e: Pick<Eligibility, 'adultFrom'> | null | undefined, now = new Date()) => Boolean(e?.adultFrom && e.adultFrom > now);
const ready = (e: Eligibility | null, now = new Date()): e is Eligibility => Boolean(e && e.rulesVersion === RULES_VERSION && !(e.eligibleFrom && e.eligibleFrom > now));

export const tooYoung = () => new HttpError(403, 'together_too_young', `Together est ouvert à partir de ${MIN_AGE} ans. Le reste d’UNLIMITED reste accessible.`);

/** Première déclaration d'âge (définitive dans l'application) et acceptation des règles en vigueur. */
export async function confirmAccess(tx: Tx, userId: string, input: { birth?: Birth; acceptRules?: string }): Promise<{ refused: boolean; minor: boolean }> {
  const now = new Date();
  const known = await tx.togetherEligibility.findUnique({ where: { userId } });
  const accepted = input.acceptRules === RULES_VERSION;
  if (!known && !input.birth) throw new HttpError(400, 'together_birth_required', 'Indiquez votre mois et votre année de naissance');
  if (known?.rulesVersion !== RULES_VERSION && !accepted) throw new HttpError(400, 'together_rules_required', 'Lisez et acceptez les règles de la communauté');
  let age = known;
  if (!age) {
    const { year, month } = localParts(now);
    if (input.birth!.year > year || (input.birth!.year === year && input.birth!.month > month)) throw new HttpError(400, 'together_birth_invalid', 'Cette date de naissance est dans le futur');
    age = await tx.togetherEligibility.create({ data: { userId, ...agePolicy(input.birth!, now) } });
  }
  // La date de refus est conservée : une seconde déclaration ne permet pas de contourner l'âge minimum.
  if (age.eligibleFrom && age.eligibleFrom > now) {
    await tx.togetherProfile.deleteMany({ where: { userId } });
    return { refused: true, minor: true };
  }
  if (!known) await dropUncheckedProfile(tx, userId, isMinor(age, now));
  if (accepted && known?.rulesVersion !== RULES_VERSION) {
    await tx.togetherEligibility.update({ where: { userId }, data: { rulesVersion: RULES_VERSION, rulesAcceptedAt: now } });
  }
  return { refused: false, minor: isMinor(age, now) };
}

/** Profil créé avant la déclaration d'âge : on repart de zéro si des mineurs et des adultes y seraient mêlés. */
async function dropUncheckedProfile(tx: Tx, userId: string, minor: boolean) {
  const me = await tx.togetherProfile.findUnique({ where: { userId }, select: { id: true } });
  if (!me) return;
  const mixed = minor || await tx.togetherProfile.count({ where: {
    user: { togetherEligibility: { adultFrom: { gt: new Date() } } },
    OR: [
      { lowLinks: { some: { highId: me.id } } }, { highLinks: { some: { lowId: me.id } } },
      { groupMembers: { some: { group: { members: { some: { profileId: me.id } } } } } },
    ],
  } }) > 0;
  if (mixed) await tx.togetherProfile.delete({ where: { id: me.id } });
}

// ── Sanctions ──
const LOCKING: TogetherSanctionKind[] = ['SUSPENSION', 'EXCLUSION'];
export const running = (now = new Date()) => ({ liftedAt: null, OR: [{ endsAt: null }, { endsAt: { gt: now } }] });

/** Mesure la plus grave en cours (un avertissement ne limite rien). */
export function activeSanction(tx: Tx, userId: string) {
  return tx.togetherSanction.findFirst({
    where: { userId, kind: { in: ['RESTRICTION', ...LOCKING] }, ...running() },
    orderBy: [{ kind: 'desc' }, { endsAt: { sort: 'desc', nulls: 'first' } }],
    include: { appeal: true },
  });
}
export const isLocked = async (tx: Tx, userId: string) => (await tx.togetherSanction.count({ where: { userId, kind: { in: LOCKING }, ...running() } })) > 0;

/** Filtre de l'annuaire : adultes déclarés, règles acceptées, sans suspension. */
export const listedUser = () => ({
  togetherEligibility: { is: { rulesVersion: RULES_VERSION, OR: [{ adultFrom: null }, { adultFrom: { lte: new Date() } }] } },
  togetherSanctions: { none: { kind: { in: LOCKING }, ...running() } },
});

/** Mineurs et adultes ne partagent jamais une relation ni un groupe. Un âge non déclaré ne correspond à personne. */
export async function sameAgeGroup(tx: Tx, userIds: string[]) {
  const ids = [...new Set(userIds)];
  const rows = await tx.togetherEligibility.findMany({ where: { userId: { in: ids } } });
  return rows.length === ids.length && new Set(rows.map((r) => isMinor(r))).size === 1;
}

/** Mise en relation possible : même tranche d'âge, règles acceptées, aucune suspension. */
export async function canMeet(tx: Tx, a: string, b: string) {
  if (!await sameAgeGroup(tx, [a, b])) return false;
  return ready(await tx.togetherEligibility.findUnique({ where: { userId: b } })) && !await isLocked(tx, b);
}

/** Mesure qui limite réellement quelque chose : la seule que l'on peut lever avant la fin. */
export const effectiveSanction = () => ({ kind: { in: ['RESTRICTION', ...LOCKING] as TogetherSanctionKind[] }, ...running() });
export const sanctionState = (s: { liftedAt: Date | null; endsAt: Date | null }, now = new Date()) =>
  s.liftedAt ? 'LIFTED' : s.endsAt && s.endsAt <= now ? 'ENDED' : 'ACTIVE';

type SanctionRow = NonNullable<Awaited<ReturnType<typeof activeSanction>>>;
/** Ce que la personne sanctionnée peut lire : jamais l'auteur du signalement, ni la note interne, ni le modérateur. */
export function sanctionDto(s: SanctionRow) {
  const now = new Date();
  return {
    id: s.id, kind: s.kind, reason: s.reason, explanation: decryptText(s.explanationEnc), createdAt: s.createdAt, endsAt: s.endsAt,
    state: sanctionState(s, now),
    // Levée anticipée décidée par la modération, hors réexamen.
    liftReason: decryptText(s.liftReasonEnc),
    acknowledged: s.acknowledgedAt !== null,
    canAppeal: !s.appeal && !s.liftedAt && now.getTime() - s.createdAt.getTime() < APPEAL_DAYS * DAY,
    appeal: s.appeal ? { status: s.appeal.status, message: decryptText(s.appeal.messageEnc), reply: decryptText(s.appeal.replyEnc), createdAt: s.appeal.createdAt, decidedAt: s.appeal.decidedAt } : null,
  };
}

export const mySanctions = async (tx: Tx, userId: string) =>
  (await tx.togetherSanction.findMany({ where: { userId }, orderBy: { createdAt: 'desc' }, include: { appeal: true } })).map(sanctionDto);

/** État affiché en tête de Together. Rien n'est ajouté pour un membre sans particularité. */
export async function accessStatus(tx: Tx, userId: string, hasProfile: boolean) {
  const [age, active, unread] = await Promise.all([
    tx.togetherEligibility.findUnique({ where: { userId } }),
    activeSanction(tx, userId),
    tx.togetherSanction.findFirst({ where: { userId, acknowledgedAt: null }, orderBy: { createdAt: 'desc' }, include: { appeal: true } }),
  ]);
  const shown = active ?? unread;
  const now = new Date();
  return {
    locked: Boolean(active && LOCKING.includes(active.kind)),
    fields: {
      ...(shown ? { sanction: sanctionDto(shown) } : {}),
      ...(age ? { ageDeclared: true } : {}),
      ...(isMinor(age) ? { minor: true } : {}),
      ...(age?.eligibleFrom && age.eligibleFrom > now ? { tooYoung: true } : {}),
      ...(hasProfile && !ready(age) ? { mustConfirm: true } : {}),
    },
  };
}

// ── Garde commune à toutes les routes Together ──
const uuid = '[0-9a-fA-F-]{36}';
const re = (s: string) => new RegExp(`^${s}/?$`);
/** Toujours ouvert : comprendre sa situation, la contester, effacer ses données, débloquer. */
const ALWAYS: [string, RegExp][] = [
  ['GET', re('')], ['GET', re('/rules')], ['GET', re('/sanctions')], ['GET', re('/reports')],
  ['POST', re(`/sanctions/${uuid}/(acknowledge|appeal)`)],
  ['DELETE', re('/me')], ['DELETE', re(`/blocks/${uuid}`)],
];
/** Écriture suspendue : se protéger, répondre à une sortie et régler ses préférences restent possibles. */
const QUIET: [string, RegExp][] = [
  ['PUT', re('/blocks')], ['POST', re('/reports')], ['POST', re('/.+/report')], ['POST', re('/.+/read')],
  ['PUT', re('/notifications')], ['PUT', re('/groups/[^/]+/preferences')], ['PUT', re('/groups/[^/]+/outings/[^/]+/rsvp')],
  // Dire si je viens, sans texte libre ; calculs pour moi seul ; fermer un lien.
  ['PUT', re('/groups/[^/]+/meets/[^/]+/answer')], ['POST', re('/groups/[^/]+/meets/[^/]+/(feasibility|alternatives|cancel)')],
  ['PUT', re('/groups/[^/]+/consults/[^/]+/answer')], ['DELETE', re('/groups/[^/]+/consults/[^/]+/answer')], ['POST', re('/groups/[^/]+/consults/[^/]+/cancel')],
  ['POST', re('/groups/[^/]+/outings/[^/]+/cancel')], ['POST', re('/connections/[^/]+/outings/[^/]+/decision')],
];
const matches = (list: [string, RegExp][], req: Request) => list.some(([m, r]) => m === req.method && r.test(req.path === '/' ? '' : req.path));

/** Refus commun d'un accès suspendu ou retiré. */
export const lockedError = (kind: TogetherSanctionKind) => (kind === 'EXCLUSION'
  ? new HttpError(403, 'together_excluded', 'Votre accès à Together a été retiré par la modération. Vous pouvez demander un réexamen.')
  : new HttpError(403, 'together_suspended', 'Votre accès à Together est suspendu. Ouvrez Together pour voir le motif et la date de fin.'));

export async function safetyGuard(req: Request, _res: Response, next: NextFunction) {
  try {
    if (matches(ALWAYS, req)) return next();
    const userId = uid(req);
    const active = await activeSanction(prisma, userId);
    if (active && LOCKING.includes(active.kind)) throw lockedError(active.kind);
    if (req.method === 'PUT' && req.path === '/me') {
      if (active) throw restricted();
      return next();
    }
    const profile = await prisma.togetherProfile.findUnique({ where: { userId }, select: { user: { select: { togetherEligibility: true } } } });
    // Sans profil, chaque route répond elle-même « créez d'abord votre profil ».
    if (profile && !ready(profile.user.togetherEligibility)) throw new HttpError(403, 'together_confirm', 'Confirmez votre âge et les règles de la communauté pour continuer');
    if (active && req.method !== 'GET' && req.method !== 'DELETE' && !matches(QUIET, req)) throw restricted();
    next();
  } catch (e) {
    next(e);
  }
}
const restricted = () => new HttpError(403, 'together_restricted', 'Vous pouvez lire, mais pas écrire ni inviter pour le moment. Ouvrez Together pour voir le motif et la date de fin.');

// ── Routes de la personne concernée ──
export const appealSchema = z.object({ message: z.string().trim().min(10, 'Expliquez votre demande en quelques mots').max(1000) }).strict();
export const safetyRouter = Router();

safetyRouter.get('/rules', (_req, res) => { res.json(communityRules); });

safetyRouter.get('/sanctions', ah(async (req, res) => {
  res.json({ items: await mySanctions(prisma, uid(req)) });
}));

safetyRouter.post('/sanctions/:id/acknowledge', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const userId = uid(req);
  await serial(async (tx) => {
    if (!await tx.togetherSanction.count({ where: { id, userId } })) throw notFound('Mesure');
    await tx.togetherSanction.updateMany({ where: { id, userId, acknowledgedAt: null }, data: { acknowledgedAt: new Date() } });
  });
  res.status(204).end();
}));

safetyRouter.post('/sanctions/:id/appeal', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { message } = appealSchema.parse(req.body);
  const userId = uid(req);
  await serial(async (tx) => {
    const s = await tx.togetherSanction.findFirst({ where: { id, userId }, include: { appeal: true } });
    if (!s) throw notFound('Mesure');
    if (s.appeal) throw new HttpError(409, 'appeal_exists', 'Vous avez déjà demandé un réexamen de cette mesure');
    if (!sanctionDto(s).canAppeal) throw new HttpError(409, 'appeal_closed', 'Cette mesure ne peut plus être réexaminée');
    await tx.togetherAppeal.create({ data: { sanctionId: id, messageEnc: encryptText(message) } });
    await tx.togetherSanction.updateMany({ where: { id, acknowledgedAt: null }, data: { acknowledgedAt: new Date() } });
  });
  res.status(204).end();
}));
