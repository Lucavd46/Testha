import { config } from '../../config';

/**
 * Information « Vos données », lue avant l'inscription et disponible dans Profil.
 *
 * Version courte de docs/juridique/POLITIQUE_CONFIDENTIALITE.md, texte PROVISOIRE non relu par un juriste :
 * ce qui n'est pas décidé est écrit « à compléter », jamais inventé. Changer le texte impose de changer la version.
 */
export const PRIVACY_VERSION = '2026-12-27';
/** Version de la phrase « J'ai au moins N ans ». */
export const AGE_DECLARATION_VERSION = '2026-12-27';

const TO_COMPLETE = 'À compléter avant l’ouverture de la bêta';

export const privacyText = () => ({
  version: PRIVACY_VERSION,
  title: 'Vos données',
  notice: 'Texte provisoire, pas encore relu par un juriste.',
  intro: 'UNLIMITED vous aide à préparer vos sorties et votre planning. Vous choisissez ce que vous écrivez. Vous pouvez ne rien dire sur votre handicap.',
  sections: [
    {
      title: 'Ce que nous utilisons, et pourquoi',
      points: [
        'E-mail, prénom ou pseudo, mot de passe (illisible pour nous), type d’appareil : ouvrir et protéger votre compte.',
        'Ville, centres d’intérêt, favoris, planning et plans : proposer et organiser vos sorties.',
        'Messages au Copilot et ce que vous lui demandez de retenir : vous répondre.',
        'Together : pseudo, messages, groupes et sorties, pour vous mettre en relation. Votre mois et votre année de naissance y sont demandés pour protéger les mineurs. Ils ne sont pas gardés si vous êtes adulte.',
        'Avis, obstacles et corrections sur un lieu : aider les autres.',
        'Retours de bêta : corriger l’application. Rien n’est ajouté à votre insu.',
        'Journaux techniques : sécurité et pannes.',
      ],
    },
    {
      title: 'Vos informations liées au handicap',
      points: [
        'Besoins, moyens de déplacement, accompagnement, Freedom Pass, soins, aides et démarches : jamais enregistrés sans votre accord, demandé à part.',
        'Vous pouvez refuser. L’application marche, avec des suggestions moins adaptées.',
        'Vous pouvez changer d’avis dans Profil, puis Consentements. Ces informations sont alors effacées.',
        'Nous ne demandons ni diagnostic ni document médical. N’en écrivez pas dans les zones libres.',
      ],
    },
    {
      title: 'Qui les voit',
      points: [
        'Vous, et les personnes à qui vous envoyez un lien. Vous pouvez couper un lien, mais pas effacer ce qui a déjà été lu.',
        'Les membres de Together, pour ce que vous y écrivez. Les autres utilisateurs, pour vos avis : votre prénom ou pseudo s’affiche.',
        'La modération, pour un signalement et l’extrait transmis.',
        'Nous ne vendons rien et ne faisons aucune publicité ciblée.',
      ],
    },
    {
      title: 'Services extérieurs',
      points: [
        'La carte (OpenFreeMap) et les photos (Wikimedia) sont chargées directement par votre téléphone : ces services voient votre adresse IP et, pour la carte, la zone regardée. Ils ne reçoivent rien de votre compte.',
        'Le Copilot est un programme automatique. Une IA extérieure n’est jamais utilisée sans votre accord.',
        'Votre position n’est lue que si vous appuyez sur « Ajouter ma position » dans un message à un proche. Elle va dans ce message, pas sur nos serveurs. Le lien ouvre une carte OpenStreetMap chez la personne qui le reçoit.',
        'Vos phrases sont lues à voix haute par une voix installée sur votre téléphone, sans réseau.',
        'La voix est reconnue sur votre téléphone. Si ce n’est pas possible, elle est désactivée.',
      ],
    },
    {
      title: 'Combien de temps',
      points: [
        'Jusqu’à ce que vous les effaciez, ou que vous supprimiez votre compte.',
        'Une conversation avec le Copilot disparaît après 90 jours sans activité. Un extrait signalé est effacé 183 jours après la décision, sauf réexamen en cours.',
        'Un retour de bêta est effacé 90 jours après son traitement, et au plus tard un an après son envoi.',
      ],
    },
    {
      title: 'Sécurité',
      points: [
        'Les échanges avec le serveur sont chiffrés. Vos besoins et vos textes personnels sont chiffrés dans la base.',
        'Votre e-mail, les dates, les catégories, le type de démarche et vos moyens de déplacement ne le sont pas : l’application s’en sert pour fonctionner.',
        'Together n’est pas chiffré de bout en bout : l’équipe qui détient la clé pourrait techniquement lire les messages.',
      ],
    },
    {
      title: 'Vos droits',
      points: [
        'Voir, corriger, récupérer et effacer vos informations, retirer un accord : Profil, puis Confidentialité et données.',
        'Limiter leur usage ou vous y opposer : écrivez au contact ci-dessous, dès qu’il sera indiqué.',
        'Vous n’êtes pas d’accord avec nous ? Vous pouvez écrire à la CNIL (cnil.fr).',
      ],
    },
    {
      title: 'Âge',
      points: [`Il faut avoir au moins ${config.BETA_MIN_AGE} ans pour créer un compte. Votre âge n’est pas vérifié : vous le déclarez. Together n’est jamais ouvert avant 15 ans.`],
    },
  ],
  /** Informations obligatoires qui manquent encore : affichées comme telles, jamais inventées. */
  missing: [
    { label: 'Responsable de vos données (nom, statut, adresse)', value: TO_COMPLETE },
    { label: 'Contact pour vos questions et vos droits', value: TO_COMPLETE },
    { label: 'Hébergeur du service', value: TO_COMPLETE },
    { label: 'Transferts hors de l’Union européenne', value: TO_COMPLETE },
    { label: 'Durée après la fin de la bêta', value: TO_COMPLETE },
  ],
  emergency: 'Danger ? N’utilisez pas UNLIMITED. Appelez le 112, ou envoyez un SMS au 114.',
});
