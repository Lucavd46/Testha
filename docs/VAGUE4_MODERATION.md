# Vague 4 : modération de Together et accessibilité

Branche `claude/project-thread-xafchr`. Aucune fusion ni mise en ligne. Résultats de tests : [TEST_REPORT.md](../TEST_REPORT.md). Ce document n'est pas un avis juridique.

## Mesures de modération
Une mesure est toujours décidée par une personne, jamais automatiquement. Elle est liée au **compte** : supprimer puis recréer son profil Together ne l'efface pas.

| Mesure | Effet | Durée |
|---|---|---|
| Avertissement | Rien n'est bloqué | — |
| Écriture suspendue | Lire, répondre aux sorties, bloquer et signaler restent possibles ; ni message ni invitation | 1 à 365 jours |
| Accès suspendu | Together fermé, personne masquée pour les autres | 1 à 365 jours |
| Exclusion | Profil Together supprimé, impossible à recréer | Sans fin, sauf réexamen favorable |

- La personne lit le motif, l'explication, la date de fin et ce qui reste possible. Elle ne voit ni qui l'a signalée, ni qui a décidé, ni la note interne.
- Le reste d'UNLIMITED (planning, plans, démarches, carte de besoins) n'est jamais touché par une mesure.

## Réexamen
- Une demande par mesure, pendant 183 jours. La mesure continue pendant le réexamen.
- Une autre personne de la modération doit décider s'il en existe une. Sinon, la même personne peut répondre : **il faut au moins deux modérateurs pour un vrai réexamen indépendant.**
- La réponse écrite est obligatoire. Une exclusion annulée permet de recréer un profil, mais le contenu supprimé n'est pas récupérable.

## Protection des mineurs
- Together est ouvert à partir de **15 ans**, âge à partir duquel un mineur peut consentir seul au traitement de ses données en France ([CNIL](https://cnil.fr/fr/recommandation-4-rechercher-le-consentement-dun-parent-pour-les-mineurs-de-moins-de-15-ans)).
- Les 15-17 ans et les adultes ne peuvent ni entrer en contact, ni partager un groupe. Les 15-17 ans n'apparaissent pas dans l'annuaire et ne peuvent pas le consulter.
- Mois et année de naissance sont demandés une fois. Pour un adulte, aucune date n'est gardée. Pour un mineur, la date de ses 18 ans (et de ses 15 ans si besoin) est gardée : elle permet de déduire son mois de naissance.
- Les signalements concernant un mineur passent en tête de la file.
- Erreur de saisie : `npm run reset-age -- email@exemple.fr`, réservé à l'administration du serveur.
- Veille : le Conseil constitutionnel a censuré en août 2026 l'interdiction des réseaux sociaux aux moins de 15 ans ([décision 2026-911 DC](https://www.conseil-constitutionnel.fr/actualites/la-decision-en-bref-decision-n-2026-911-dc-du-14-aout-2026)). Un nouveau texte est annoncé à l'Assemblée en janvier 2027 : à relire avant toute ouverture.

## Règles de la communauté
Texte servi par l'API (`backend/src/modules/together/rules.ts`), version `2026-12-25`. Changer la version oblige chaque membre à relire et accepter. **Le texte est une proposition à relire par luca.**

## Conservation
Les extraits signalés sont effacés 183 jours après la décision, sauf réexamen en cours (tâche quotidienne de l'API).

## Limites connues
- L'âge est déclaré, pas vérifié.
- Supprimer tout son compte puis se réinscrire, ou utiliser une autre adresse, contourne une mesure. L'inscription sur invitation limite ce risque pendant la bêta.
- Aucun parcours parental ; un parent et son enfant mineur ne peuvent pas être en contact dans Together.
- La personne découvre la mesure en ouvrant Together : ni e-mail ni notification push.
- Une modération humaine et disponible reste à organiser avant toute ouverture.

## Accessibilité
Un audit automatique (`mobile/test/a11y_audit.dart`) parcourt l'arbre sémantique des écrans et cherche trois défauts : bouton sans nom, plusieurs boutons au même nom, action impossible à atteindre au clavier ou au contacteur. Corrections dans [ACCESSIBILITY.md](../ACCESSIBILITY.md). **Rien n'a été essayé avec TalkBack, un contacteur ou un téléphone physique.**
