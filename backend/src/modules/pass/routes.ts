import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, HttpError } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { decryptJson, encryptJson } from '../../lib/crypto';
import { getFullProfile } from '../profile/service';
import { assertNeedsConsent } from '../profile/consent';
import { createShare, listShares, publicBase, revokeShare } from '../share/service';
import { EMPTY_PASS, passContentSchema, renderPass, SECTIONS, sensitiveWarnings, type PassContent, type SectionKey } from './content';

export const passRouter = Router();

export async function loadPass(userId: string): Promise<{ content: PassContent; updatedAt: Date | null }> {
  const row = await prisma.freedomPass.findUnique({ where: { userId } });
  return row ? { content: passContentSchema.parse(decryptJson(row.contentEnc, {})), updatedAt: row.updatedAt } : { content: EMPTY_PASS, updatedAt: null };
}

passRouter.get(
  '/',
  ah(async (req, res) => {
    const { content, updatedAt } = await loadPass(uid(req));
    res.json({ content, updatedAt, warnings: sensitiveWarnings(content), sections: SECTIONS });
  }),
);

passRouter.put(
  '/',
  ah(async (req, res) => {
    const userId = uid(req);
    const content = passContentSchema.parse(req.body);
    await assertNeedsConsent(userId);
    const enc = encryptJson(content);
    const row = await prisma.freedomPass.upsert({ where: { userId }, create: { userId, contentEnc: enc }, update: { contentEnc: enc } });
    res.json({ content, updatedAt: row.updatedAt, warnings: sensitiveWarnings(content) });
  }),
);

/** Supprime la carte et révoque immédiatement tous ses partages. */
passRouter.delete(
  '/',
  ah(async (req, res) => {
    const userId = uid(req);
    await prisma.$transaction([
      prisma.shareLink.updateMany({ where: { userId, kind: 'PASS', revokedAt: null }, data: { revokedAt: new Date(), snapshotEnc: null } }),
      prisma.freedomPass.deleteMany({ where: { userId } }),
    ]);
    res.status(204).end();
  }),
);

/** Suggestions tirées du profil : jamais appliquées sans action de l'utilisateur. */
passRouter.get(
  '/suggestions',
  ah(async (req, res) => {
    const p = await getFullProfile(uid(req));
    res.json({
      note: 'Suggestions issues de votre profil. Rien n’est ajouté à votre carte tant que vous ne l’acceptez pas.',
      identity: { firstName: p.displayName.split(/\s+/)[0] ?? null },
      mobility: { modes: p.mobilityModes },
      access: { needs: p.sensitive.accessNeeds },
      support: { needs: p.sensitive.needsCompanion ? ['companion_present'] : [] },
    });
  }),
);

const sectionsSchema = z.array(z.enum(SECTIONS)).min(1, 'Choisissez au moins une rubrique à partager').max(SECTIONS.length);
export const previewSchema = z.object({ sections: sectionsSchema });
export const passShareSchema = z.object({
  sections: sectionsSchema,
  /** QR code temporaire : 30 min par défaut, 7 jours au plus */
  expiresInMinutes: z.number().int().min(5).max(7 * 24 * 60).default(30),
  label: z.string().trim().max(60).nullable().optional(),
  /** Confirmation explicite exigée si un texte partagé ressemble à une donnée de santé */
  acknowledgeSensitive: z.boolean().default(false),
});

function previewOf(content: PassContent, sections: SectionKey[]) {
  const rendered = renderPass(content, sections);
  const warnings = sensitiveWarnings(content).filter((w) => sections.includes(w.section));
  const empty = sections.filter((s) => !rendered.some((r) => r.key === s));
  return { rendered, warnings, emptySections: empty };
}

passRouter.post(
  '/preview',
  ah(async (req, res) => {
    const { sections } = previewSchema.parse(req.body);
    const { content } = await loadPass(uid(req));
    res.json(previewOf(content, sections));
  }),
);

passRouter.get(
  '/shares',
  ah(async (req, res) => {
    res.json({ items: await listShares(uid(req), ['PASS']) });
  }),
);

passRouter.post(
  '/shares',
  ah(async (req, res) => {
    const body = passShareSchema.parse(req.body);
    const userId = uid(req);
    const { content } = await loadPass(userId);
    const p = previewOf(content, body.sections);
    if (!p.rendered.length) throw new HttpError(400, 'empty_pass', 'Les rubriques choisies sont vides : complétez votre carte avant de la partager.');
    if (p.warnings.length && !body.acknowledgeSensitive) {
      throw new HttpError(409, 'sensitive_content', 'Un texte choisi semble contenir une information de santé ou sensible. Relisez l’aperçu et confirmez explicitement pour le partager.', { warnings: p.warnings });
    }
    const expiresAt = new Date(Date.now() + body.expiresInMinutes * 60_000);
    // Contenu figé = exactement l'aperçu validé ; une modification ultérieure de la carte n'est pas diffusée.
    const snapshotEnc = encryptJson({ rendered: p.rendered });
    const { share, token } = await createShare(userId, 'PASS', { scope: { sections: body.sections }, expiresAt, label: body.label, snapshotEnc });
    res.status(201).json({ id: share.id, url: `${publicBase(req)}/p/${token}`, expiresAt, preview: p.rendered });
  }),
);

passRouter.delete(
  '/shares/:id',
  ah(async (req, res) => {
    await revokeShare(uid(req), z.string().uuid().parse(req.params.id), ['PASS']);
    res.status(204).end();
  }),
);
