import { Prisma } from '@prisma/client';
import type { prisma } from '../../lib/prisma';

/** Fin : les versions et propositions gardées pour la sortie sont effacées, et les rappels s'arrêtent. */
export const endSession = (db: Pick<typeof prisma, 'outingSession' | 'outingRevision'>, where: { id?: string; planId?: string | { in: string[] }; userId: string }) =>
  db.outingRevision
    .deleteMany({ where: { session: where } })
    .then(() => db.outingSession.updateMany({ where: { ...where, state: 'ACTIVE' }, data: { state: 'ENDED', endedAt: new Date(), pending: Prisma.DbNull, remindersOn: false } }));
