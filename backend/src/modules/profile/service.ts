import { HttpError } from '../../lib/errors';
import { findStop } from '../move/transit';
import { isValidTimeZone } from '../../lib/tz';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { AI_CONSENT_VERSION, consentRequired, NEEDS_CONSENT_VERSION, writesNeeds } from './consentText';
import { decryptJson, encryptJson } from '../../lib/crypto';

/** Besoins d'accessibilité fonctionnels (jamais de diagnostic). */
export const ACCESS_NEEDS = [
  'step_free_entrance',
  'accessible_toilet',
  'elevator',
  'wide_door',
  'pmr_parking',
  'pmr_seating',
  'quiet_space',
  'rest_seating',
  'companion_allowed',
] as const;

export const MOBILITY_MODES = ['manual_wheelchair', 'electric_wheelchair', 'scooter', 'walking_aid', 'walking', 'other'] as const;
export const TRANSPORT_PREFS = ['public_transport', 'adapted_transport', 'taxi', 'car', 'walking', 'driven_by_relative'] as const;

const time = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure au format HH:MM');

export const routineSchema = z.object({
  label: z.string().trim().min(1).max(80),
  startTime: time,
  endTime: time,
  /** 0 = dimanche … 6 = samedi */
  days: z.array(z.number().int().min(0).max(6)).min(1),
  /** Non déplaçable par l'application (soins, aide humaine…) */
  fixed: z.boolean().default(true),
});
export type Routine = z.infer<typeof routineSchema>;

/**
 * Freedom Life : contraintes horaires personnelles et préférences de rappel.
 * Toutes les heures sont locales (fuseau du profil).
 */
export const lifeSettingsSchema = z.object({
  /** Pas d'activité proposée avant / après ces heures */
  dayStart: time.default('08:00'),
  dayEnd: time.default('22:00'),
  /** Pause minimale souhaitée entre deux activités (minutes) */
  minBreakMinutes: z.number().int().min(0).max(240).default(0),
  /** Nombre maximal d'activités par jour (soins et aides non comptés), null = pas de limite */
  maxActivitiesPerDay: z.number().int().min(1).max(20).nullable().default(null),
  /** Rappels par défaut pour un nouvel élément (minutes avant) */
  defaultReminderMinutes: z.array(z.number().int().min(0).max(10080)).max(5).default([60]),
  /** Heures calmes : rappels non urgents en silencieux */
  quietStart: time.nullable().default('22:00'),
  quietEnd: time.nullable().default('07:30'),
  /** Afficher le titre des rappels sur l'écran verrouillé (désactivé par défaut) */
  lockScreenDetails: z.boolean().default(false),
});
export type LifeSettings = z.infer<typeof lifeSettingsSchema>;

export const sensitiveSchema = z.object({
  accessNeeds: z.array(z.enum(ACCESS_NEEDS)).default([]),
  /** Besoins indispensables (sous-ensemble). null = tous les besoins déclarés sont indispensables. */
  essentialNeeds: z.array(z.enum(ACCESS_NEEDS)).nullable().default(null),
  minDoorWidthCm: z.number().int().min(50).max(150).nullable().default(null),
  /** Hauteur de marche ou de seuil franchissable, en cm. 0 : aucune. */
  maxStepCm: z.number().int().min(0).max(30).nullable().default(null),
  needsCompanion: z.boolean().default(false),
  companionNotes: z.string().max(500).nullable().default(null),
  routines: z.array(routineSchema).max(30).default([]),
  /** Temps de préparation avant une sortie, en minutes */
  prepTimeMinutes: z.number().int().min(0).max(240).nullable().default(null),
  /** Freedom Move : arrêt de départ habituel (identifiant GTFS ; préfixé « tcl: » à Lyon), plutôt qu'une adresse. */
  homeStopId: z.string().max(40).nullable().default(null),
  /** Distance maximale acceptée à pied / en fauteuil jusqu'à un arrêt, en minutes. */
  maxWalkMinutes: z.number().int().min(2).max(30).default(10),
  /** Heure limite de retour au domicile (HH:MM), facultative. */
  returnBy: time.nullable().default(null),
  /** Marge de correspondance souhaitée (minutes). */
  transferBufferMinutes: z.number().int().min(1).max(20).default(4),
  /** Phase 3 : contraintes horaires et rappels Freedom Life */
  life: lifeSettingsSchema.default(lifeSettingsSchema.parse({})),
});
export type Sensitive = z.infer<typeof sensitiveSchema>;

/** Mise à jour partielle : aucun défaut, seuls les champs envoyés sont modifiés. */
const sensitivePatchSchema = z.object({
  accessNeeds: z.array(z.enum(ACCESS_NEEDS)),
  essentialNeeds: z.array(z.enum(ACCESS_NEEDS)).nullable(),
  minDoorWidthCm: z.number().int().min(50).max(150).nullable(),
  maxStepCm: z.number().int().min(0).max(30).nullable(),
  needsCompanion: z.boolean(),
  companionNotes: z.string().max(500).nullable(),
  routines: z.array(routineSchema).max(30),
  prepTimeMinutes: z.number().int().min(0).max(240).nullable(),
  homeStopId: z.string().max(40).nullable(),
  maxWalkMinutes: z.number().int().min(2).max(30),
  returnBy: time.nullable(),
  transferBufferMinutes: z.number().int().min(1).max(20),
  life: lifeSettingsSchema.partial(),
}).partial();

export const interactionSchema = z.object({
  reduceMotion: z.boolean().default(false),
  largeText: z.boolean().default(false),
  highContrast: z.boolean().default(false),
  voiceFirst: z.boolean().default(false),
  theme: z.enum(['system', 'light', 'dark']).default('system'),
});

export const profileUpdateSchema = z.object({
  displayName: z.string().trim().min(1).max(60).optional(),
  city: z.string().trim().max(80).nullable().optional(),
  timeZone: z.string().trim().max(64).refine(isValidTimeZone, 'Fuseau horaire inconnu').optional(),
  mobilityModes: z.array(z.enum(MOBILITY_MODES)).optional(),
  transportPrefs: z.array(z.enum(TRANSPORT_PREFS)).optional(),
  interests: z.array(z.string().trim().min(1).max(40)).max(30).optional(),
  interactionPrefs: z
    .object({ reduceMotion: z.boolean(), largeText: z.boolean(), highContrast: z.boolean(), voiceFirst: z.boolean(), theme: z.enum(['system', 'light', 'dark']) })
    .partial()
    .optional(),
  sensitive: sensitivePatchSchema.optional(),
  onboardingCompleted: z.boolean().optional(),
  aiExternalConsent: z.boolean().optional(),
  /** Accord explicite : la version du texte lu par la personne (voir consent.ts). Le retrait passe par DELETE /me/consents/needs. */
  needsConsent: z.literal(NEEDS_CONSENT_VERSION, { message: 'Le texte de l’accord a changé : relisez-le avant d’accepter.' }).optional(),
});

export const EMPTY_SENSITIVE: Sensitive = sensitiveSchema.parse({});

export async function getFullProfile(userId: string) {
  const user = await prisma.user.findUniqueOrThrow({ where: { id: userId }, include: { profile: true } });
  const p = user.profile ?? (await prisma.profile.create({ data: { userId } }));
  return {
    displayName: user.displayName,
    email: user.email,
    role: user.role,
    privacyAcceptedAt: user.privacyAcceptedAt,
    privacyVersion: user.privacyVersion,
    ageDeclaration: user.ageDeclaredAt ? { version: user.ageVersion, threshold: user.ageThreshold, declaredAt: user.ageDeclaredAt } : null,
    city: p.city,
    timeZone: p.timeZone,
    mobilityModes: p.mobilityModes,
    transportPrefs: p.transportPrefs,
    interests: p.interests,
    interactionPrefs: interactionSchema.parse(p.interactionPrefs ?? {}),
    sensitive: sensitiveSchema.parse(decryptJson(p.sensitiveEnc, {})),
    onboardingCompleted: p.onboardingCompleted,
    aiExternalConsent: p.aiExternalConsent,
    needsConsent: { granted: p.needsConsentVersion === NEEDS_CONSENT_VERSION, version: p.needsConsentVersion, acceptedAt: p.needsConsentAt, withdrawnAt: p.needsConsentWithdrawnAt },
  };
}
export type FullProfile = Awaited<ReturnType<typeof getFullProfile>>;

export async function updateProfile(userId: string, input: z.infer<typeof profileUpdateSchema>) {
  const current = await getFullProfile(userId);
  if (!input.needsConsent && !current.needsConsent.granted && writesNeeds(input)) throw consentRequired();
  const stopId = input.sensitive?.homeStopId;
  if (stopId) {
    if (!findStop(stopId)) throw new HttpError(400, 'unknown_stop', 'Arrêt inconnu');
  }
  let sensitive = input.sensitive
    ? sensitiveSchema.parse({ ...current.sensitive, ...input.sensitive, life: { ...current.sensitive.life, ...(input.sensitive.life ?? {}) } })
    : undefined;
  if (sensitive?.essentialNeeds) {
    // Un besoin indispensable doit faire partie des besoins déclarés.
    sensitive = { ...sensitive, essentialNeeds: sensitive.essentialNeeds.filter((n) => sensitive!.accessNeeds.includes(n)) };
  }
  const interaction = input.interactionPrefs
    ? interactionSchema.parse({ ...current.interactionPrefs, ...input.interactionPrefs })
    : undefined;
  await prisma.$transaction(async (tx) => {
    if (input.displayName) await tx.user.update({ where: { id: userId }, data: { displayName: input.displayName } });
    const now = new Date();
    // Accord et trace ensemble. La condition est dans l'UPDATE : un double appui n'écrit qu'une ligne, et la date d'origine est gardée.
    if (input.needsConsent) {
      const given = await tx.profile.updateMany({
        where: { userId, OR: [{ needsConsentVersion: null }, { needsConsentVersion: { not: input.needsConsent } }] },
        data: { needsConsentVersion: input.needsConsent, needsConsentAt: now, needsConsentWithdrawnAt: null },
      });
      if (given.count) await tx.consentRecord.create({ data: { userId, type: 'NEEDS', version: input.needsConsent, granted: true, createdAt: now } });
    }
    if (input.aiExternalConsent !== undefined) {
      const changed = await tx.profile.updateMany({ where: { userId, aiExternalConsent: !input.aiExternalConsent }, data: { aiExternalConsent: input.aiExternalConsent } });
      if (changed.count) await tx.consentRecord.create({ data: { userId, type: 'AI_EXTERNAL', version: AI_CONSENT_VERSION, granted: input.aiExternalConsent, createdAt: now } });
    }
    await tx.profile.update({
      where: { userId },
      data: {
        city: input.city,
        timeZone: input.timeZone,
        mobilityModes: input.mobilityModes,
        transportPrefs: input.transportPrefs,
        interests: input.interests,
        interactionPrefs: interaction,
        sensitiveEnc: sensitive ? encryptJson(sensitive) : undefined,
        onboardingCompleted: input.onboardingCompleted,
      },
    });
  });
  return getFullProfile(userId);
}
