import type { AdminCase } from '@prisma/client';
import { guideFor } from './guide';

export const LETTER_TEMPLATES = ['follow_up', 'appeal', 'renewal_cover'] as const;
export type LetterTemplate = (typeof LETTER_TEMPLATES)[number];

const fmt = (d: string | null) => (d ? new Date(`${d}T12:00:00Z`).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }) : '[date]');

export interface LetterDraft {
  template: LetterTemplate;
  subject: string;
  body: string;
  /** Ce qu'il faut compléter ou vérifier avant l'envoi */
  checks: string[];
}

/**
 * Brouillons de courriers : jamais envoyés par UNLIMITED. Les crochets [ ] signalent ce que la personne complète.
 * Aucun élément médical n'est inséré automatiquement.
 */
export function draftLetter(template: LetterTemplate, c: Pick<AdminCase, 'kind' | 'title' | 'organism' | 'reference' | 'submittedOn' | 'decidedOn' | 'rightsEndOn'>, fullName: string): LetterDraft {
  const g = guideFor(c.kind);
  const org = c.organism?.trim() || 'Maison départementale des personnes handicapées';
  const ref = c.reference?.trim() ? `Dossier n° ${c.reference.trim()}` : 'Dossier n° [numéro de dossier]';
  const head = `${fullName}\n[Adresse]\n[Téléphone ou adresse électronique]\n\n${org}\n[Adresse de l’organisme]\n\n[Lieu], le [date]\n\n`;
  const sign = `\n\nJe vous prie d’agréer, Madame, Monsieur, l’expression de mes salutations distinguées.\n\n${fullName}`;
  const checks = ['Compléter les passages entre crochets.', 'Relire avant tout envoi : UNLIMITED n’envoie rien à votre place.'];
  switch (template) {
    case 'follow_up':
      return {
        template,
        subject: `Objet : demande d’information sur l’avancement de mon dossier — ${ref}`,
        body: `${head}Objet : demande d’information sur l’avancement de mon dossier\n${ref}\n\nMadame, Monsieur,\n\nLe ${fmt(c.submittedOn)}, j’ai déposé une demande (${g.name}) auprès de vos services. Je souhaiterais connaître l’état d’avancement de son instruction et, le cas échéant, la liste des pièces manquantes.${sign}`,
        checks,
      };
    case 'appeal':
      return {
        template,
        subject: `Objet : recours administratif préalable obligatoire — ${ref}`,
        body: `${head}Lettre recommandée avec accusé de réception\n\nObjet : recours administratif préalable obligatoire\n${ref}\n\nMadame, Monsieur,\n\nPar une décision notifiée le ${fmt(c.decidedOn)}, concernant ma demande (${g.name}), [résumer la décision]. Je conteste cette décision pour les raisons suivantes :\n\n[Expliquer pourquoi la décision ne correspond pas à votre situation. Vous pouvez joindre des pièces nouvelles.]\n\nJe vous demande de bien vouloir réexaminer ma demande.${sign}`,
        checks: [...checks, 'Le recours doit être envoyé dans les 2 mois après la notification de la décision.', 'Joignez une copie de la décision contestée.'],
      };
    case 'renewal_cover':
      return {
        template,
        subject: `Objet : demande de renouvellement — ${ref}`,
        body: `${head}Objet : demande de renouvellement (${g.name})\n${ref}\n\nMadame, Monsieur,\n\nMes droits actuels prennent fin le ${fmt(c.rightsEndOn)}. Vous trouverez ci-joint ma demande de renouvellement (formulaire cerfa 15692*01) accompagnée des pièces demandées.${sign}`,
        checks: [...checks, 'Joindre le formulaire et un certificat médical de moins d’un an.'],
      };
  }
}
