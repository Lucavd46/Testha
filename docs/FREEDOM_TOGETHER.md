# Freedom Together — lot 1 (Codex)

Branche de travail empilée sur `codex/beta-auth-reliability`, dont la CI complète était verte au démarrage du lot. Aucun déploiement, fusion ni publication en production.

## Parcours
Profil → Freedom Together → créer un pseudo distinct → sélectionner éventuellement des centres d’intérêt → consentement explicite. L'annuaire est désactivé par défaut ; le membre peut partager son code UUID (non lié à l'identifiant de compte). Le code reste valable tant que son profil Together existe. Une personne peut aussi apparaître volontairement dans l'annuaire, filtrable par pseudo et centres d'intérêt. Les invitations reçues doivent être acceptées explicitement. Retrait, annulation et refus sont disponibles. Le blocage coupe les connexions et invitations des deux côtés et masque les profils de l'annuaire réciproque ; débloquer ne restaure rien.

## Confidentialité et modération
- Champs communautaires séparés : pseudo, intérêts prédéfinis, visibilité choisie ; pas de reprise automatique du profil fonctionnel. Pas de localisation, e-mail, photo, date de naissance, diagnostic, besoins, routines ou planning exposés.
- Seuls les comptes avec un profil Together peuvent chercher ou inviter. Les DTO publics sont des sélections explicites. Aucune exposition du compte sous-jacent ; le code est un identifiant social, pas un secret d'authentification.
- Limite des demandes, débit par compte et transactions sérialisables pour les actions concurrentes. Blocages liés aux comptes et conservés lors du retrait/rétablissement d'un profil. L'alias mémorisé au blocage n'est pas actualisé si l'autre membre change de profil.
- Signalement à quatre motifs sans description libre ; seul le rôle MODERATOR peut voir la file, retirer le profil social signalé ou refuser le signalement. L'identité du déclarant n'est pas renvoyée. Le retrait par un modérateur ne bannit pas le compte et n'empêche pas une recréation de profil ; mécanisme de sanctions et recours à prévoir avant un lancement public.
- Suppression du profil Together : relations et profil supprimés, blocages et traces de signalements conservés. Suppression du compte : cascades. Export personnel enrichi ; jamais d'identité du déclarant d'un signalement reçu.
- En l'état : bêta privée uniquement. Prévoir règles de communauté, politique de modération, traitement des abus, personnes mineures, durée de conservation des signalements, vérification UX avec utilisateurs concernés avant ouverture publique.

## Validation
Tests backend : opt-in, projection publique, requêtes croisées, autorisation du destinataire, isolation des comptes, concurrence, blocage persistant, signalement et modération, export/cascade.
Tests Flutter : parcours de consentement, invitation, acceptation et confirmation du blocage, 320 dp à 200 %.
Les tests nécessitent les dépendances CI (PostgreSQL/Prisma, Flutter). Ils ne sont pas déclarés réussis avant exécution sur GitHub Actions. Aucun test physique ni TalkBack dans ce lot.

## Prochain lot
Groupes / sorties partagées puis messagerie privée, avec autorisation après acceptation, contrôle de blocage à chaque lecture/écriture, modération et notifications non intrusives. Ne jamais synchroniser des données médicales ou le planning privé sans instruction explicite.
