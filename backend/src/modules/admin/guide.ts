import type { AdminKind } from '@prisma/client';

/**
 * Informations officielles de Freedom Admin.
 *
 * Chaque fait vient d'une page officielle citée avec sa date de vérification par l'éditeur
 * (« Vérifié le … » sur service-public.gouv.fr) et la date à laquelle UNLIMITED l'a relue.
 * Aucun montant n'est affiché : ils changent chaque année et l'application renvoie vers la source.
 * À relire au moins tous les six mois (voir docs/FREEDOM_ADMIN.md).
 */
export interface Source {
  label: string;
  url: string;
  /** Date de vérification indiquée par l'éditeur de la page, si elle est publiée */
  publisherCheckedOn: string | null;
  /** Date de relecture par UNLIMITED */
  readOn: string;
}

export interface ChecklistItem {
  key: string;
  label: string;
  required: boolean;
  /** Âge maximal du document au dépôt, quand la source officielle le fixe */
  maxAgeMonths?: number;
  /** Précision affichée sous la pièce */
  hint?: string;
}

export interface GuideEntry {
  kind: AdminKind;
  name: string;
  short: string;
  facts: string[];
  checklist: ChecklistItem[];
  /** Renouvellement : mois avant la fin des droits, et si cette durée vient de la source ou d'une marge conseillée */
  renewal: { monthsBefore: number; basis: 'source' | 'advice'; text: string };
  sources: Source[];
}

const READ_ON = '2026-12-24';

const SRC_FORM: Source = {
  label: 'Service-Public : Demande ou renouvellement de prestations Handicap (cerfa 15692*01)',
  url: 'https://www.service-public.gouv.fr/particuliers/vosdroits/R19993',
  publisherCheckedOn: '2026-07-13',
  readOn: READ_ON,
};
const SRC_RAPO: Source = {
  label: 'CNSA : contester une décision de la MDPH (fiche en Facile à lire)',
  url: 'https://www.cnsa.fr/sites/default/files/2024-06/Fiche-accessible-en-Facile_A_lire_Voies-Recours_MDPH-Demande-Refusee.pdf',
  publisherCheckedOn: null,
  readOn: READ_ON,
};

/** Pièces communes à tout dossier MDPH (source : fiche R19993). */
const COMMON: ChecklistItem[] = [
  { key: 'form', label: 'Formulaire de demande (cerfa 15692*01), complété et signé', required: true },
  { key: 'medical', label: 'Certificat médical (cerfa 15695) de moins d’un an', required: true, maxAgeMonths: 12, hint: 'Rempli par votre médecin.' },
  { key: 'id', label: 'Copie recto verso d’une pièce d’identité ou d’un titre de séjour en cours de validité', required: true },
  { key: 'address', label: 'Copie d’un justificatif de domicile', required: true, hint: 'Si vous êtes hébergé·e : attestation sur l’honneur de la personne qui vous héberge.' },
  { key: 'hearing', label: 'Bilan auditif (volet 1 du certificat)', required: false },
  { key: 'vision', label: 'Bilan ophtalmologique (volet 2 du certificat)', required: false },
];

export const COMMON_FACTS = [
  'La MDPH répond dans un délai de 4 mois. Sans réponse au bout de 4 mois, la demande est considérée comme rejetée.',
  'Pour contester une décision : recours administratif préalable obligatoire (RAPO) dans les 2 mois après la notification. La MDPH a 2 mois pour répondre ; sans réponse, le recours est refusé.',
];

export const GUIDE: GuideEntry[] = [
  {
    kind: 'MDPH',
    name: 'Dossier MDPH',
    short: 'Une seule demande à la MDPH pour plusieurs droits (AAH, PCH, RQTH, CMI…).',
    facts: [
      'Le même formulaire (cerfa 15692*01) sert pour une première demande ou un renouvellement.',
      'La demande se fait en ligne si votre MDPH le propose, ou par courrier à la MDPH de votre lieu de résidence.',
      ...COMMON_FACTS,
    ],
    checklist: COMMON,
    renewal: { monthsBefore: 6, basis: 'advice', text: 'Marge conseillée par UNLIMITED : le délai d’instruction est de 4 mois.' },
    sources: [SRC_FORM, SRC_RAPO],
  },
  {
    kind: 'AAH',
    name: 'Allocation aux adultes handicapés (AAH)',
    short: 'Revenu minimum, décidé par la CDAPH et versé par la Caf ou la MSA.',
    facts: [
      'Taux d’incapacité d’au moins 80 %, ou de 50 à 79 % avec une restriction substantielle et durable d’accès à un emploi.',
      'À partir de 20 ans (16 ans si vous n’êtes plus à la charge de vos parents pour les prestations familiales).',
      'Durée : de 1 à 10 ans (ou à vie si le handicap ne peut pas évoluer favorablement) pour un taux d’au moins 80 % ; de 1 à 2 ans (jusqu’à 5 ans) entre 50 et 79 %.',
      'Une demande d’AAH déclenche aussi une procédure de RQTH, sans démarche supplémentaire.',
      ...COMMON_FACTS,
    ],
    checklist: COMMON,
    renewal: { monthsBefore: 6, basis: 'advice', text: 'Marge conseillée par UNLIMITED : le délai d’instruction est de 4 mois.' },
    sources: [
      { label: 'Service-Public : Allocation aux adultes handicapés (AAH)', url: 'https://www.service-public.gouv.fr/particuliers/vosdroits/F12242', publisherCheckedOn: '2026-09-14', readOn: READ_ON },
      SRC_FORM,
      SRC_RAPO,
    ],
  },
  {
    kind: 'PCH',
    name: 'Prestation de compensation du handicap (PCH)',
    short: 'Finance des aides : humaine, technique, logement ou véhicule, charges spécifiques, animalière.',
    facts: [
      'Difficulté absolue pour une activité essentielle, ou difficulté grave pour au moins deux, définitive ou d’au moins un an.',
      'Pas de condition de ressources, mais elles déterminent le taux de prise en charge.',
      'Demande avant 60 ans (au-delà sous conditions : critères remplis avant 60 ans ou activité professionnelle).',
      'Décidée par la CDAPH, versée en général par le conseil départemental.',
      ...COMMON_FACTS,
    ],
    checklist: COMMON,
    renewal: { monthsBefore: 6, basis: 'advice', text: 'Marge conseillée par UNLIMITED : le délai d’instruction est de 4 mois.' },
    sources: [
      { label: 'Service-Public : Prestation de compensation du handicap (PCH)', url: 'https://www.service-public.gouv.fr/particuliers/vosdroits/F14202', publisherCheckedOn: '2026-07-01', readOn: READ_ON },
      SRC_FORM,
      SRC_RAPO,
    ],
  },
  {
    kind: 'RQTH',
    name: 'Reconnaissance de la qualité de travailleur handicapé (RQTH)',
    short: 'Ouvre des mesures pour trouver ou garder un emploi (poste adapté, horaires…). Jamais obligatoire pour travailler.',
    facts: [
      'Dès 16 ans (15 ans pour un apprentissage).',
      'Durée de 1 à 10 ans, renouvelable, ou à vie si le handicap ne peut pas évoluer favorablement.',
      'Le renouvellement n’est pas automatique : il se demande 4 mois avant la date de fin.',
      'Vous n’êtes pas obligé·e d’en parler à votre employeur.',
      ...COMMON_FACTS,
    ],
    checklist: COMMON,
    renewal: { monthsBefore: 4, basis: 'source', text: 'Service-Public : renouvellement à demander 4 mois avant la date de fin.' },
    sources: [
      { label: 'Service-Public : Qu’est-ce que la RQTH ?', url: 'https://www.service-public.gouv.fr/particuliers/vosdroits/F1650', publisherCheckedOn: '2026-03-24', readOn: READ_ON },
      SRC_FORM,
      SRC_RAPO,
    ],
  },
  {
    kind: 'CMI',
    name: 'Carte mobilité inclusion (CMI)',
    short: 'Trois mentions : invalidité, priorité, stationnement.',
    facts: [
      'Invalidité : taux d’au moins 80 % ou pension d’invalidité de 3e catégorie avec majoration tierce personne.',
      'Priorité : taux inférieur à 80 % et station debout pénible. Stationnement : marche très limitée ou accompagnement nécessaire.',
      'Durée de 1 à 20 ans, ou sans limite si la situation ne peut pas évoluer.',
      'Une photo d’identité de moins de 6 mois est transmise à l’Imprimerie nationale, qui fabrique la carte.',
      'L’ancienne carte d’invalidité reste valable jusqu’au 31 décembre 2026.',
      'En cas de refus : recours dans les 2 mois auprès du président du conseil départemental.',
    ],
    checklist: [...COMMON, { key: 'photo', label: 'Photo d’identité de moins de 6 mois (envoyée à l’Imprimerie nationale)', required: true }],
    renewal: { monthsBefore: 6, basis: 'source', text: 'Mon Parcours Handicap : renouvellement 4 à 6 mois avant l’expiration.' },
    sources: [
      { label: 'Mon Parcours Handicap : CMI mention invalidité', url: 'https://www.monparcourshandicap.gouv.fr/aides/la-carte-mobilite-inclusion-mention-invalidite', publisherCheckedOn: '2026-10-09', readOn: READ_ON },
      SRC_FORM,
    ],
  },
  {
    kind: 'OTHER',
    name: 'Autre démarche',
    short: 'Suivi libre : dates, échéances, notes.',
    facts: [],
    checklist: [],
    renewal: { monthsBefore: 3, basis: 'advice', text: 'Marge par défaut, modifiable par une échéance personnelle.' },
    sources: [],
  },
];

export const guideFor = (kind: AdminKind) => GUIDE.find((g) => g.kind === kind)!;

export const DOCUMENT_STORAGE = {
  enabled: false,
  reason:
    'UNLIMITED ne reçoit jamais le contenu de vos pièces : son hébergement attend une validation juridique et technique (données de santé). Une copie chiffrée peut rester sur ce téléphone. Gardez vos originaux chez vous ou sur le téléservice de votre MDPH.',
};
