/**
 * Règles de la communauté Together. Servies par l'API pour que le texte lu et la version acceptée
 * soient toujours les mêmes. Changer le texte sur le fond = changer la version : chaque membre
 * doit alors relire et accepter avant de continuer.
 */
export const RULES_VERSION = '2026-12-25';
export const MIN_AGE = 15;

export const communityRules = {
  version: RULES_VERSION,
  title: 'Règles de la communauté',
  intro: 'Together sert à sortir et à se rencontrer en confiance. Ces règles s’appliquent à tous les membres, de la même façon.',
  sections: [
    {
      title: 'Ce que nous attendons',
      items: [
        'Parler aux autres avec respect, y compris en cas de désaccord.',
        'Accepter un refus ou une absence de réponse, sans insister.',
        'Ne jamais demander à quelqu’un de justifier son handicap, sa santé ou ses besoins.',
        'Garder pour vous ce qu’une personne vous confie.',
      ],
    },
    {
      title: 'Ce qui est interdit',
      items: [
        'Le harcèlement, les menaces, les insultes et la haine, notamment liée au handicap.',
        'Les contenus sexuels non demandés, et tout contenu sexuel concernant un mineur.',
        'Les arnaques, les demandes d’argent et la publicité.',
        'Se faire passer pour quelqu’un d’autre ou mentir sur son âge.',
      ],
    },
    {
      title: 'Âge',
      items: [
        `Together est ouvert à partir de ${MIN_AGE} ans.`,
        'Les membres de 15 à 17 ans et les adultes ne peuvent pas entrer en contact ni partager un groupe.',
        'Les membres de 15 à 17 ans n’apparaissent jamais dans l’annuaire et ne peuvent pas le consulter.',
      ],
    },
    {
      title: 'En cas de problème',
      items: [
        'Vous pouvez bloquer ou signaler une personne à tout moment. Elle ne saura pas qui l’a signalée.',
        'Une personne de la modération lit chaque signalement. Aucune sanction n’est automatique.',
        'Selon la gravité : avertissement, écriture suspendue, accès suspendu, exclusion.',
        'La personne concernée reçoit le motif et peut demander un réexamen une fois pour chaque mesure.',
      ],
    },
    {
      title: 'En cas de danger',
      items: [
        'UNLIMITED n’est pas un service d’urgence. En danger immédiat, appelez le 112, ou le 114 par SMS si vous ne pouvez pas parler ou entendre.',
      ],
    },
  ],
} as const;
