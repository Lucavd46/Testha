import { HttpError } from '../../lib/errors';
import type { Sensitive } from './service';

/**
 * Consentement explicite et distinct pour les informations liées au handicap (RGPD, article 9).
 *
 * Il est séparé de l'acceptation de la politique de confidentialité, jamais coché d'avance, daté, versionné,
 * et se retire aussi simplement qu'il se donne : le retrait efface les informations concernées.
 * Changer le texte impose de changer la version : l'accord est alors redemandé.
 */
export const NEEDS_CONSENT_VERSION = '2026-12-27';

export const needsConsentText = {
  version: NEEDS_CONSENT_VERSION,
  title: 'Votre accord pour vos besoins, vos soins et vos démarches',
  intro: 'Vos besoins, vos déplacements, vos soins, vos aides et vos démarches (AAH, PCH…) peuvent révéler un handicap. La loi les protège comme des données de santé : nous avons besoin de votre accord.',
  points: [
    'Ce que l’accord couvre : besoins d’accessibilité, moyens de déplacement, marche maximale, temps de préparation, arrêt habituel, heure de retour, accompagnement, routines du profil, Freedom Pass, soins, aides et démarches.',
    'À quoi ils servent : trouver des lieux et des trajets adaptés, préparer vos sorties et votre Freedom Pass, organiser vos soins et vos aides, suivre vos démarches.',
    'Qui les voit : vous seul, et les personnes à qui vous envoyez votre Freedom Pass ou votre planning. Ils ne sont jamais vendus, jamais utilisés pour de la publicité.',
    'Comment ils sont protégés : vos besoins et les textes que vous écrivez sont chiffrés dans notre base. Vos moyens de déplacement, les dates et les catégories (soin, aide, type de démarche) ne le sont pas : l’application s’en sert pour fonctionner.',
    'Vous pouvez retirer votre accord quand vous voulez, dans Profil puis Consentements. Tout ce que l’accord couvre est alors effacé. Seules restent la date et la version de votre accord et de son retrait.',
    'Sans votre accord, l’application fonctionne, avec des suggestions moins adaptées.',
  ],
  checkbox: 'J’accepte qu’UNLIMITED utilise ces informations pour adapter l’application à mes besoins',
} as const;

/** Champs du profil couverts par l'accord. */
export const COVERED = ['accessNeeds', 'essentialNeeds', 'minDoorWidthCm', 'maxStepCm', 'needsCompanion', 'companionNotes', 'routines', 'maxWalkMinutes', 'prepTimeMinutes', 'homeStopId', 'returnBy'] as const satisfies readonly (keyof Sensitive)[];
/** Valeur d'origine de la marche maximale : l'envoyer ne dit rien de la personne. */
const DEFAULT_WALK_MINUTES = 10;
const filled = (v: unknown) => (Array.isArray(v) ? v.length > 0 : v !== null && v !== undefined && v !== false);

/** Vrai si la mise à jour enregistre au moins une information couverte (effacer ne demande aucun accord). */
export function writesNeeds(input: { mobilityModes?: unknown[]; transportPrefs?: unknown[]; sensitive?: Partial<Record<keyof Sensitive, unknown>> }) {
  return filled(input.mobilityModes ?? []) || filled(input.transportPrefs ?? []) || COVERED.some((k) => filled(input.sensitive?.[k]) && !(k === 'maxWalkMinutes' && input.sensitive?.[k] === DEFAULT_WALK_MINUTES));
}

/** Élément de planning ou routine qui révèle un soin ou une aide humaine. */
export const revealsCare = (i: { category: string; prescribed?: boolean | null; helperId?: string | null }) =>
  i.category === 'CARE' || i.category === 'HUMAN_AID' || !!i.prescribed || !!i.helperId;

/** Accord pour l'IA externe du Copilot : change avec la phrase affichée dans Consentements. */
export const AI_CONSENT_VERSION = '2026-12-27';

export const consentRequired = () =>
  new HttpError(403, 'needs_consent_required', 'Votre accord est nécessaire avant d’enregistrer vos besoins, vos soins, vos aides ou vos démarches (Profil, Consentements).');
