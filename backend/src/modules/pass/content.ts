import { z } from 'zod';
import { ACCESS_NEEDS, MOBILITY_MODES } from '../profile/service';
import { classifySensitivity, type SensitiveCategory } from '../assistant/sensitivity';

/**
 * Freedom Pass : carte numérique qui aide la personne à communiquer ses besoins
 * (personnel d'un lieu, chauffeur, accompagnant occasionnel…).
 *
 * Principes :
 *  - tout est rédigé ou choisi par l'utilisateur ; rien n'est copié automatiquement du profil
 *    (des suggestions sont proposées, à accepter explicitement) ;
 *  - aucune rubrique « diagnostic » ou « informations médicales » ; si un texte libre ressemble à
 *    une donnée de santé, il est signalé et ne peut être partagé qu'après confirmation explicite ;
 *  - rien n'est partagé par défaut : chaque partage liste les rubriques choisies.
 */
export const SUPPORT_NEEDS = [
  'companion_present',
  'help_with_doors',
  'help_carrying',
  'help_reading',
  'help_paying',
  'guide_in_venue',
  'seat_while_waiting',
  'quiet_waiting_place',
  'priority_queue',
] as const;

export const COMMUNICATION_PREFS = [
  'speak_to_me_directly',
  'speak_slowly',
  'face_me',
  'write_it_down',
  'sign_language',
  'simple_words',
  'give_me_time',
  'ask_before_helping',
  'no_touch_without_asking',
  'visual_support',
] as const;

export const SECTIONS = ['identity', 'mobility', 'access', 'support', 'communication', 'practical'] as const;
export type SectionKey = (typeof SECTIONS)[number];

const text = (max: number) => z.string().trim().max(max).nullable().default(null);

export const passContentSchema = z.object({
  identity: z.object({ firstName: text(40) }).default({ firstName: null }),
  mobility: z.object({ modes: z.array(z.enum(MOBILITY_MODES)).max(6).default([]), details: text(300) }).default({ modes: [], details: null }),
  access: z.object({ needs: z.array(z.enum(ACCESS_NEEDS)).max(ACCESS_NEEDS.length).default([]), details: text(300) }).default({ needs: [], details: null }),
  support: z.object({ needs: z.array(z.enum(SUPPORT_NEEDS)).max(SUPPORT_NEEDS.length).default([]), details: text(300) }).default({ needs: [], details: null }),
  communication: z
    .object({ prefs: z.array(z.enum(COMMUNICATION_PREFS)).max(COMMUNICATION_PREFS.length).default([]), languages: z.array(z.string().trim().min(1).max(30)).max(5).default([]), details: text(300) })
    .default({ prefs: [], languages: [], details: null }),
  practical: z.object({ items: z.array(z.object({ label: z.string().trim().min(1).max(40), value: z.string().trim().min(1).max(200) })).max(6).default([]) }).default({ items: [] }),
});
export type PassContent = z.infer<typeof passContentSchema>;
export const EMPTY_PASS: PassContent = passContentSchema.parse({});

const MOBILITY_FR: Record<string, string> = {
  manual_wheelchair: 'Je me déplace en fauteuil roulant manuel',
  electric_wheelchair: 'Je me déplace en fauteuil roulant électrique',
  scooter: 'Je me déplace en scooter de mobilité',
  walking_aid: 'Je marche avec une aide (canne, déambulateur…)',
  walking: 'Je marche, avec des limites de distance ou d’effort',
  other: 'Autre mode de déplacement',
};
const ACCESS_FR: Record<string, string> = {
  step_free_entrance: 'Une entrée sans marche',
  accessible_toilet: 'Des toilettes accessibles',
  elevator: 'Un ascenseur',
  wide_door: 'Des portes assez larges',
  pmr_parking: 'Une place de stationnement PMR',
  pmr_seating: 'Un emplacement réservé (place PMR)',
  quiet_space: 'Un espace calme',
  rest_seating: 'Des sièges pour me reposer',
  companion_allowed: 'Que mon accompagnant puisse entrer avec moi',
};
const SUPPORT_FR: Record<string, string> = {
  companion_present: 'Je suis accompagné(e) : merci de nous accueillir ensemble',
  help_with_doors: 'Aide pour ouvrir les portes',
  help_carrying: 'Aide pour porter mes affaires',
  help_reading: 'Aide pour lire un document ou un panneau',
  help_paying: 'Aide pour payer ou utiliser un terminal',
  guide_in_venue: 'Être guidé(e) dans le lieu',
  seat_while_waiting: 'Pouvoir m’asseoir en attendant',
  quiet_waiting_place: 'Attendre dans un endroit calme',
  priority_queue: 'Accès à une file prioritaire si elle existe',
};
const COMM_FR: Record<string, string> = {
  speak_to_me_directly: 'Adressez-vous directement à moi',
  speak_slowly: 'Parlez lentement et clairement',
  face_me: 'Placez-vous face à moi quand vous parlez',
  write_it_down: 'Écrivez si je vous le demande',
  sign_language: 'Je communique en langue des signes (LSF)',
  simple_words: 'Utilisez des phrases courtes et des mots simples',
  give_me_time: 'Laissez-moi le temps de répondre',
  ask_before_helping: 'Demandez-moi avant de m’aider',
  no_touch_without_asking: 'Ne touchez ni moi ni mon fauteuil / mon aide sans me demander',
  visual_support: 'Montrez-moi (images, gestes, plan) si possible',
};
export const SECTION_TITLES: Record<SectionKey, string> = {
  identity: 'Prénom',
  mobility: 'Mobilité',
  access: 'Accessibilité des lieux : j’ai besoin de',
  support: 'Accompagnement',
  communication: 'Pour communiquer avec moi',
  practical: 'Informations pratiques',
};
export const LABELS = { mobility: MOBILITY_FR, access: ACCESS_FR, support: SUPPORT_FR, communication: COMM_FR };

export interface RenderedSection {
  key: SectionKey;
  title: string;
  lines: string[];
}

/** Rendu exact de ce qui sera montré (identique dans l'aperçu, le lien public et la carte hors ligne). */
export function renderPass(c: PassContent, sections: readonly SectionKey[]): RenderedSection[] {
  const out: RenderedSection[] = [];
  for (const key of SECTIONS) {
    if (!sections.includes(key)) continue;
    let lines: string[] = [];
    if (key === 'identity') lines = c.identity.firstName ? [c.identity.firstName] : [];
    if (key === 'mobility') lines = [...c.mobility.modes.map((m) => MOBILITY_FR[m]), ...(c.mobility.details ? [c.mobility.details] : [])];
    if (key === 'access') lines = [...c.access.needs.map((m) => ACCESS_FR[m]), ...(c.access.details ? [c.access.details] : [])];
    if (key === 'support') lines = [...c.support.needs.map((m) => SUPPORT_FR[m]), ...(c.support.details ? [c.support.details] : [])];
    if (key === 'communication') {
      lines = [
        ...c.communication.prefs.map((m) => COMM_FR[m]),
        ...(c.communication.languages.length ? [`Langues : ${c.communication.languages.join(', ')}`] : []),
        ...(c.communication.details ? [c.communication.details] : []),
      ];
    }
    if (key === 'practical') lines = c.practical.items.map((i) => `${i.label} : ${i.value}`);
    if (lines.length) out.push({ key, title: SECTION_TITLES[key], lines });
  }
  return out;
}

/** Catégories qui ne doivent jamais partir sans confirmation explicite. */
const GUARDED: SensitiveCategory[] = ['health', 'disability_detail', 'identifier', 'biometric', 'justice', 'religion', 'politics', 'sexuality', 'ethnicity', 'union'];

export interface SensitiveWarning {
  section: SectionKey;
  field: string;
  categories: SensitiveCategory[];
}

/** Repère les textes libres qui ressemblent à une donnée de santé ou à une autre donnée sensible. */
export function sensitiveWarnings(c: PassContent): SensitiveWarning[] {
  const fields: Array<[SectionKey, string, string | null]> = [
    ['identity', 'firstName', c.identity.firstName],
    ['mobility', 'details', c.mobility.details],
    ['access', 'details', c.access.details],
    ['support', 'details', c.support.details],
    ['communication', 'details', c.communication.details],
    ...c.practical.items.map((i, n) => ['practical', `items.${n}`, `${i.label} ${i.value}`] as [SectionKey, string, string]),
  ];
  const out: SensitiveWarning[] = [];
  for (const [section, field, value] of fields) {
    if (!value) continue;
    const r = classifySensitivity(value);
    const cats = r.categories.filter((x) => GUARDED.includes(x));
    if (cats.length) out.push({ section, field, categories: cats });
  }
  return out;
}
