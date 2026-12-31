// F11 : lien d'invitation à un groupe. Limité dans le temps, révocable, aperçu puis adhésion explicite.
// Tout échec répond la même chose : rien ne dit si le code est faux, expiré, révoqué ou si une personne m'a bloqué.
import { createHash, randomInt } from 'node:crypto';
import { Router, type Request } from 'express';
import { z } from 'zod';
import { type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { notifyProfile } from '../push/service';
import { blockedUsers, groupAccess, groupLimit, groupUnavailable, member, pair, serial, snapshot } from './core';
import { accessStatus, canMeet, sameAgeGroup } from './safety';

export const linksRouter = Router();
const id = (req: Request, name = 'id') => z.string().uuid().parse(req.params[name]);
const HOUR = 3600_000;
const MAX_ACTIVE = 5;

/** 12 caractères sans I, L, O ni U : facile à dicter, 60 bits. */
const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const newCode = () => Array.from({ length: 12 }, () => ALPHABET[randomInt(32)]).join('');
/** Accepte les espaces, tirets, minuscules et les confusions courantes (O/0, I/L/1). */
export const normalizeCode = (s: string) => s.toUpperCase().replace(/[^0-9A-Z]/g, '').replace(/O/g, '0').replace(/[IL]/g, '1');
const hash = (code: string) => createHash('sha256').update(`together-link:${code}`).digest('hex');

export const linkSchema = z.object({
  role: z.enum(['PARTICIPANT', 'READER']).default('PARTICIPANT'),
  hours: z.union([z.literal(1), z.literal(24), z.literal(72), z.literal(168)]).default(24),
}).strict();
const code = z.string().trim().min(1).max(40);
export const linkPreviewSchema = z.object({ code }).strict();
export const linkJoinSchema = z.object({ code, accept: z.literal(true, { message: 'Votre accord explicite est requis' }) }).strict();

const unusable = () => new HttpError(404, 'link_unusable', 'Ce code ne permet pas de rejoindre un groupe. Il est peut-être expiré ou fermé : demandez-en un nouveau.');
const active = () => ({ revokedAt: null, expiresAt: { gt: new Date() } });
const linkDto = { id: true, role: true, expiresAt: true, createdAt: true, uses: true } as const;

async function owned(tx: Tx, req: Request) {
  const a = await groupAccess(tx, uid(req), id(req));
  if (!a.isOwner) throw groupUnavailable();
  return a;
}

linksRouter.get('/groups/:id/links', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => {
    const a = await owned(tx, req);
    return { items: await tx.togetherGroupLink.findMany({ where: { groupId: a.group.id, ...active() }, orderBy: { createdAt: 'desc' }, select: linkDto }) };
  }));
}));

linksRouter.post('/groups/:id/links', ah(async (req, res) => {
  const { role, hours } = linkSchema.parse(req.body ?? {});
  const plain = newCode();
  const link = await serial(async (tx) => {
    const a = await owned(tx, req);
    const where = { groupId: a.group.id };
    await tx.togetherGroupLink.deleteMany({ where: { ...where, OR: [{ expiresAt: { lte: new Date() } }, { revokedAt: { not: null } }] } });
    if ((await tx.togetherGroupLink.count({ where })) >= MAX_ACTIVE) throw new HttpError(409, 'link_limit', 'Cinq liens sont déjà ouverts. Fermez-en un d’abord.');
    return tx.togetherGroupLink.create({ data: { ...where, codeHash: hash(plain), role, expiresAt: new Date(Date.now() + hours * HOUR) }, select: linkDto });
  });
  // Seule fois où le code est lisible.
  res.status(201).json({ ...link, code: plain.match(/.{4}/g)!.join('-') });
}));

linksRouter.delete('/groups/:id/links/:linkId', ah(async (req, res) => {
  await serial(async (tx) => {
    const a = await owned(tx, req);
    const closed = await tx.togetherGroupLink.updateMany({ where: { id: id(req, 'linkId'), groupId: a.group.id, ...active() }, data: { revokedAt: new Date() } });
    if (!closed.count) throw notFound('Lien');
  });
  res.status(204).end();
}));

/** Groupe visé par un code, si la personne peut vraiment le rejoindre. Mêmes règles d'âge, de blocage et de sanction que l'invitation. */
async function resolve(tx: Tx, userId: string, text: string) {
  const me = await member(tx, userId);
  const link = await tx.togetherGroupLink.findFirst({
    where: { codeHash: hash(normalizeCode(text)), ...active() },
    include: { group: { include: { owner: { select: { id: true, alias: true, userId: true } }, members: { select: { id: true, profileId: true, joinedAt: true, profile: { select: { userId: true } } } } } } },
  });
  if (!link) throw unusable();
  const { group } = link;
  const joined = group.members.filter((m) => m.joinedAt);
  const own = group.members.find((m) => m.profileId === me.id);
  if (own?.joinedAt) return { me, link, group, own };
  const excluded = await blockedUsers(tx, userId);
  if (group.members.some((m) => excluded.includes(m.profile.userId))) throw unusable();
  if (!await canMeet(tx, userId, group.owner.userId) || !await sameAgeGroup(tx, [userId, ...joined.map((m) => m.profile.userId)])) throw unusable();
  // Avant 18 ans, un code ne suffit pas : il faut déjà être en contact accepté avec l'organisateur.
  if ((await accessStatus(tx, userId, true)).fields.minor) {
    const contact = await tx.togetherConnection.findUnique({ where: { lowId_highId: pair(me.id, group.owner.id) }, select: { acceptedAt: true } });
    if (!contact?.acceptedAt) throw unusable();
  }
  return { me, link, group, own };
}

linksRouter.post('/links/preview', ah(async (req, res) => {
  const { code: text } = linkPreviewSchema.parse(req.body);
  res.json(await snapshot(async (tx) => {
    const { link, group, own } = await resolve(tx, uid(req), text);
    // Comme une invitation : ni les membres, ni les sorties, avant d'avoir accepté.
    return { groupName: group.name, owner: { id: group.owner.id, alias: group.owner.alias }, role: link.role, expiresAt: link.expiresAt, alreadyMember: !!own?.joinedAt, groupId: own?.joinedAt ? group.id : null };
  }));
}));

linksRouter.post('/links/join', ah(async (req, res) => {
  const { code: text } = linkJoinSchema.parse(req.body);
  const out = await serial(async (tx) => {
    const { me, link, group, own } = await resolve(tx, uid(req), text);
    if (own?.joinedAt) return { groupId: group.id, ownerId: null };
    if (!own && (group.members.length >= 20 || await tx.togetherGroupMember.count({ where: { profileId: me.id } }) >= 20)) throw groupLimit();
    if (own) await tx.togetherGroupMember.update({ where: { id: own.id }, data: { joinedAt: new Date() } });
    else await tx.togetherGroupMember.create({ data: { groupId: group.id, profileId: me.id, role: link.role, joinedAt: new Date() } });
    await tx.togetherGroupLink.update({ where: { id: link.id }, data: { uses: { increment: 1 } } });
    return { groupId: group.id, ownerId: group.ownerId };
  });
  res.json({ groupId: out.groupId });
  if (out.ownerId) notifyProfile(uid(req), out.ownerId);
}));
