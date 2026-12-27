import { Router } from 'express';
import type { Prisma } from '@prisma/client';
import { z } from 'zod';
import { uid } from '../../lib/auth';
import { ah, HttpError } from '../../lib/errors';
import { prisma, type Tx } from '../../lib/prisma';
import { assertNeedsConsent } from '../profile/consent';

/**
 * F24 : phrases à montrer ou à faire lire, dans l'ordre choisi. Le téléphone garde sa propre copie et marche sans serveur ;
 * ici, une sauvegarde privée et chiffrée. Aucun affichage, aucune lecture et aucun destinataire n'est enregistré.
 */
const line = (max: number) => z.string().trim().min(1).max(max);
const phrase = z.object({ id: z.string().regex(/^[\w-]{1,40}$/), text: line(280), label: line(40).nullable().default(null), home: z.boolean(), hidden: z.boolean().default(false) }).strict();
export const phrasesSchema = z
  .object({
    /** 0 : première sauvegarde. */
    version: z.number().int().min(0),
    voice: z.enum(['off', 'ask', 'auto']),
    phrases: z.array(phrase).max(40).refine((l) => new Set(l.map((p) => p.id)).size === l.length, 'Deux phrases ont le même identifiant'),
  })
  .strict();

const saved = async (userId: string) => {
  const row = await prisma.phraseBoard.findUnique({ where: { userId } });
  return { version: row?.version ?? 0, board: (row?.content ?? null) as { voice: string; phrases: z.infer<typeof phrase>[] } | null };
};

export const phrasesRouter = Router();
phrasesRouter.get('/', ah(async (req, res) => void res.json(await saved(uid(req)))));
phrasesRouter.put('/', ah(async (req, res) => {
  const userId = uid(req), { version, ...board } = phrasesSchema.parse(req.body);
  await assertNeedsConsent(userId);
  const content = board as unknown as Prisma.InputJsonValue;
  // La copie actuelle est jointe : le téléphone réunit les deux listes au lieu d'en perdre une.
  const moved = async () => new HttpError(409, 'phrases_changed', 'Vos phrases ont changé sur un autre appareil', { ...(await saved(userId)) });
  if (!version) await prisma.phraseBoard.create({ data: { userId, content } }).catch(async (e: { code?: string }) => { throw e.code === 'P2002' ? await moved() : e; });
  else if (!(await prisma.phraseBoard.updateMany({ where: { userId, version }, data: { content, version: { increment: 1 } } })).count) throw await moved();
  res.json(await saved(userId));
}));
export const erasePhrases = (tx: Tx, userId: string) => tx.phraseBoard.deleteMany({ where: { userId } });
export const phrasesExport = (userId: string) => prisma.phraseBoard.findUnique({ where: { userId }, omit: { userId: true } });
