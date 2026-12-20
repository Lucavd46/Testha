# Phase 3 « Freedom Life & Community » — changements (lot 1 : Life et Pass)

Branche `claude/project-thread-w0u6i1`, dérivée de `claude/unlimited-v2` (PR #1, **non fusionnée**). Lot du 20 décembre 2026. Les fonctions et tests existants (Freedom Planner, Copilot, Night, Move, Horizon 2.0) sont conservés.

Comme demandé, ce lot **priorise Freedom Life et Freedom Pass**. Freedom Together, Freedom Admin, Horizon 3.0 et l'extension à Lyon **ne sont pas commencés** : ils attendent la validation de ces premiers parcours. Résultats de tests réels : [TEST_REPORT.md](TEST_REPORT.md).

Aucune donnée, disponibilité ou résultat n'est inventé : les disponibilités des aides sont celles que la personne déclare, et l'app dit « inconnue » quand rien n'est déclaré.

## Freedom Life (agenda de vie)

### Backend (`backend/src/modules/life/`)
- **Routines récurrentes** (`LifeRoutine`) : quotidienne, hebdomadaire (jours choisis, toutes les N semaines) ou mensuelle (jour du mois ramené au dernier jour du mois si besoin). Début et fin facultatifs, durée, temps de préparation, rappels, aide associée.
  - **Exceptions** par date (`RoutineException`) : « pas cette fois » (SKIP) ou déplacement ponctuel (MOVE).
  - Titres, notes et lieux chiffrés en base comme les autres champs personnels.
- **Aides humaines et accompagnateurs** (`Helper`) : rôle (aide à domicile, aidant, infirmier·e, proche, accompagnateur, transport, autre), créneaux de disponibilité déclarés par jour, absences. Nom, téléphone et notes chiffrés.
- **Événements enrichis** : soin prescrit, aide associée, temps de préparation, rappels (minutes avant), source et identifiant externe pour l'import ICS.
- **Détection de conflits** (`agenda.ts`) :
  - chevauchements, préparation qui empiète sur l'activité précédente, même aide réservée deux fois ;
  - alertes : aide hors de ses créneaux déclarés ou absente, activité hors des heures choisies, pause trop courte, trop d'activités dans la journée ;
  - **résolution proposée** : créneau libre le plus proche pour l'élément déplaçable. Un soin, une aide humaine, un soin prescrit ou un élément fixe **n'est jamais déplacé**.
- **Résumé intelligent de la journée** (`summary.ts`) : premier rendez-vous, aides prévues, temps libre, points d'attention.
- **Rappels** (`GET /life/reminders`) : début et début de préparation. Le texte public est générique (« Rappel UNLIMITED à 09:00 »). Heures calmes réglables, jamais appliquées aux soins et aides importants.
- **Synchronisation calendrier** : export iCalendar (`/life/export.ics`) et **import ICS** avec aperçu (`dryRun` par défaut). Les événements récurrents importés sont ignorés et signalés plutôt qu'approximés.
- **Partage sélectif du planning** : lien en lecture seule ou abonnement ICS, par catégories, niveau de détail (occupé/libre ou titres), lieux en option, expiration obligatoire, révocation immédiate. Jamais les notes.
- **Réglages** (profil chiffré, `sensitive.life`) : heures de journée, pause minimale, maximum d'activités, rappels par défaut, heures calmes, détails sur l'écran verrouillé (désactivés par défaut).
- **Copilot** : outils `organize_around_wish` et `day_summary`, locaux uniquement.
  - « Organise-moi un cinéma jeudi soir » propose jusqu'à 3 créneaux compatibles avec les soins, aides, préparations et réglages. Il dit si un accompagnateur est disponible d'après ses créneaux déclarés, sinon « inconnu ».
  - « Le créneau 2 » prépare un brouillon Freedom Planner. **Aucun soin prescrit n'est modifié.**

### Mobile (`mobile/lib/features/life/`)
- Onglet **Planning** remplacé par Freedom Life : vues **Jour / Semaine / Mois**, conflits avec bouton « Appliquer (HH:MM) », alertes, résumé du jour.
- Rangée unique de raccourcis (Routines, Aides, Horaires et rappels, Partager et synchroniser) : la navigation principale ne change pas.
- « Pas cette fois » sur une occurrence ; modifier ou supprimer un soin prescrit demande une confirmation explicite.
- **Rappels locaux** (`flutter_local_notifications`) : programmés sur l'appareil pour les 7 prochains jours (50 au plus). Sur l'écran verrouillé, le titre est générique par défaut, pas le nom de l'activité.
- **Consultation hors ligne** : 31 jours d'agenda et le résumé du jour gardés dans un cache chiffré (`flutter_secure_storage`). Un bandeau indique la date du dernier enregistrement. Le cache et les rappels sont effacés à la déconnexion.
- Accueil : sections « Ma journée » et « Freedom Pass » (masquables et réordonnables comme les autres).

## Freedom Pass (carte de besoins)

### Backend (`backend/src/modules/pass/`, `share/`)
- **Carte** (`FreedomPass`, contenu entièrement chiffré) : prénom, mobilité, accessibilité des lieux, accompagnement, préférences de communication et langues, informations pratiques choisies par la personne.
- **Aucune information médicale demandée ni partagée automatiquement** :
  - les rubriques sont des besoins (« une entrée sans marche »), pas des diagnostics ;
  - un texte libre qui ressemble à une donnée de santé ou sensible (classifieur `sensitivity.ts`) est signalé. Le partage est **refusé (409)** sans confirmation explicite ;
  - suggestions depuis le profil uniquement sur demande, jamais copiées sans accord.
- **Partage par QR code temporaire** :
  - la personne choisit les rubriques (au moins une), un **aperçu exact** est fourni ;
  - durée de 5 minutes à 7 jours (30 minutes par défaut) ;
  - le contenu partagé est **figé et chiffré** au moment du partage ;
  - **révocation immédiate**. Lien expiré ou révoqué : 410, et le contenu figé est effacé ;
  - jeton aléatoire, seule son empreinte SHA-256 est stockée ; 20 partages actifs au plus.
- **Pages publiques** `/p/:token` (carte) et `/s/:token` (planning) : HTML échappé, `no-store`, `noindex`, `no-referrer`, limite de 60 requêtes/min. Le handicap n'y est jamais une information obligatoire.
- Export RGPD : routines, aides, partages (sans jetons) et carte inclus. « Effacer mes données sensibles » supprime aussi la carte et révoque ses QR codes.

### Mobile (`mobile/lib/features/pass/`)
- Carte, affichage **plein écran sans réseau**, éditeur avec reprise facultative depuis le profil.
- Partage : **rien n'est coché par défaut**, aperçu exact, case de confirmation si un texte semble sensible, QR code avec compte à rebours, « Révoquer maintenant », copie du lien. Liste des QR codes actifs.
- Accès depuis Profil et l'accueil, pas d'onglet supplémentaire.

## Coffre-fort documentaire
Non activé, comme demandé : aucun stockage de documents médicaux réels avant validation juridique et sécurité. Rien n'a été préparé côté stockage dans ce lot (Freedom Admin attend la validation des parcours Life/Pass).

## Données, migrations, API
- Migration `20261220100000_p3_life_pass` (7 tables, colonnes ajoutées à `CalendarEvent`).
- OpenAPI `3.0.0-p3` : toutes les nouvelles opérations (tags Freedom Life, Freedom Pass, Partages publics). Le test qui compare la spécification aux routes Express couvre aussi les routes publiques.
- Seed inchangé : la démo n'invente ni routine, ni aide, ni disponibilité.

## Hébergement
Rien n'a été mis en ligne. Le backend distant n'a pas pu être « vérifié » : il n'existe pas, puisque l'hébergement attend l'avis juridique demandé le 20 décembre (PR #2 en brouillon). Les QR codes ne sont donc lisibles que sur le réseau du serveur de test.
