# Phase 2 « Freedom Intelligence » — changements

Branche `claude/unlimited-v2` (PR #1, **non fusionnée**), lot du 19 décembre 2026. Un seul agent Claude a tenu les six rôles demandés, l'un après l'autre (voir [AGENTS.md](AGENTS.md)). Les fonctionnalités et tests existants sont conservés.

Résultats de tests réels : [TEST_REPORT.md](TEST_REPORT.md). Sources et licences : [DATA_SOURCES.md](DATA_SOURCES.md).

## Agent 1 — Architecture et fiabilisation
- **Données fictives exclues partout en production** (`SHOW_DEMO_DATA=false`) : lieux, recherche, événements, tableau de bord, Copilot et planificateur. Une fuite par le paramètre `includeDemo` a été corrigée. Tests : `p2.demo-exclusion.test.ts`.
- **Validation de plan sûre en concurrence.** Un verrou consultatif PostgreSQL par utilisateur et un verrou optimiste sur `updatedAt` couvrent validation, recalcul et modification. Deux plans sur le même créneau validés en même temps : un seul passe, l'autre reçoit 409. Validation et annulation simultanées ne laissent jamais d'événement orphelin. Tests : `p2.concurrency.test.ts`.
- **OpenAPI 3.1** sur `GET /api/v1/openapi.json`, généré depuis les schémas Zod réels : 50 chemins, 60 opérations. Un test vérifie que la spécification et les routes Express correspondent exactement.
- **Modération sécurisée.**
  - API : contributions, signalements et obstacles. Auto-modération interdite (403), une seule décision possible (409), identité des contributeurs masquée.
  - Écran mobile à onglets, visible seulement pour les rôles MODERATOR et ADMIN. Le serveur refuse les autres comptes.
- **Écrans Sessions et appareils** (révoquer un appareil ou tous les autres) et **Consentements** (date d'acceptation, IA externe, voix).
- **Fuseau horaire** réglable dans l'app. **Besoins indispensables** cochables dans l'éditeur de besoins.

## Agent 2 — Freedom Copilot
- **Outils métiers typés** (Zod) :
  - `search_places`, `search_events` ;
  - `explain_score` et `plan_journey`, tous deux locaux uniquement ;
  - `create_plan_draft`, `modify_plan_draft` (brouillons uniquement, verrou optimiste) ;
  - `propose_scenarios` (jusqu'à 3, rien n'est enregistré).
- **Mode local autonome**, actif par défaut.
  - Dialogue à contexte chiffré (`Conversation.contextEnc`) : références « le deuxième », « celui-là », « plutôt dimanche », « un autre lieu ».
  - Questions de clarification avec réponses rapides quand l'activité ou la date manque.
- **Fournisseur externe facultatif.** Il n'est utilisé qu'avec le consentement de la personne et si le serveur est configuré. Dans ce cas, le modèle ne reçoit que des sorties d'outils minimisées.
- **Confidentialité au-delà des mots-clés.**
  - Le classifieur `sensitivity.ts` couvre les catégories RGPD art. 9 et des motifs de contexte : posologie, rendez-vous médical, auxiliaire de vie, pathologies, religion, opinions, syndicat, orientation, origine, biométrie, justice, identifiants.
  - Une conversation qui a contenu une donnée sensible reste locale jusqu'au bout. L'app l'indique par un bandeau.
- **Garde-fous.** Le Copilot refuse toute réservation et toute modification d'un soin prescrit, y compris « décaler », « repousser » ou « sauter ».
- **Historique** : liste, réouverture, suppression d'une conversation ou de tout l'historique.
- **Saisie vocale facultative** (`speech_to_text`, mode `onDevice`).
  - La voix n'est jamais envoyée à un service tiers par l'app.
  - Si la reconnaissance sur l'appareil n'est pas disponible, l'app le dit au lieu de basculer en ligne.
  - Le texte dicté est placé dans le champ : rien ne part sans appui sur « Envoyer ».

## Agent 3 — Freedom Night
- **Événements réels de Nancy et alentours.**
  - Source : DATAtourisme (Licence Ouverte 2.0), instantané `backend/data/pilot/nancy-events.json`.
  - 71 fiches, soit 128 occurrences, dont 22 avec tarif publié, 102 avec téléphone et 113 avec site officiel.
  - Import idempotent : `npm run import:events`.
- **Recherche** par texte (artiste, titre), ville, genre et dates. Pagination et facettes.
- **Fiche événement.**
  - Source officielle, licence, date de mise à jour et contacts publiés.
  - Prix tels que publiés, ou « non communiqués ».
  - Places PMR et accompagnateurs : « non communiqué par la source, contactez l'organisateur ».
  - Billets : « disponibilité non connue, aucune billetterie connectée ».
- **Liens de réservation** affichés seulement si la source en publie un. Aucune fiche DATAtourisme de Nancy n'en contient aujourd'hui, donc aucun n'est affiché.
- **Favoris** d'événements.
- **Alertes de disponibilité non implémentées** : aucune source ne permet de les vérifier. Ce n'est pas un oubli.
- **« Organiser ma sortie »** crée un plan à partir de l'événement : horaire réel, lieu relié s'il existe, contacts, étape billets honnête. Un événement sans heure publiée suppose 20:00, signalé « à confirmer ».

## Agent 4 — Freedom Move
- **Fournisseurs étudiés** : voir [DATA_SOURCES.md](DATA_SOURCES.md#freedom-move--itinéraires-phase-2). Retenu : le GTFS STAN, calculé hors ligne par l'algorithme Connection Scan, sans clé ni service externe.
- **Durées réelles quand c'est possible.** Si l'arrêt de départ est connu et la date dans la validité des horaires, aller et retour sont calculés sur les horaires publiés. Sinon, l'estimation forfaitaire reste, avec sa raison.
- **Trajet calculé ou accessibilité confirmée.** Les deux sont distingués partout (API, plan, Copilot) :
  - `confirmed` : arrêts et véhicules déclarés accessibles ;
  - `partially_declared` : accessibilité déclarée pour une partie du trajet seulement ;
  - `not_confirmed` : aucune déclaration.
  Aujourd'hui, aucun trajet STAN ne peut être « confirmé » (voir limites).
- **Préférences de mobilité**, chiffrées :
  - arrêt de départ, marche maximale et marge de correspondance ;
  - vitesse selon le mode : fauteuil manuel 3 km/h, électrique 4,5, scooter 5, aide à la marche 2,5 ;
  - **heure limite de retour** : le plan prévient si le dernier retour la dépasse.
- **Signalement d'obstacles.**
  - Types : ascenseur, trottoir, travaux, rampe, marche, arrêt inaccessible.
  - Durée de 1 à 90 jours, 20 signalements en attente au maximum par compte.
  - Publication après modération. L'auteur peut déclarer l'obstacle levé.
  - Les obstacles proches d'un trajet ou du lieu demandent confirmation dans le plan.
- **Imprévus** : Handistan (03 83 51 05 43, transport adapté de la Métropole) et l'information voyageurs STAN (03 83 30 08 08), proposés dans le plan et le Copilot.

## Agent 5 — UX/UI Horizon 2.0
- **Accueil en tableau de bord** :
  - profil à compléter ;
  - sorties à venir selon les centres d'intérêt ;
  - mes déplacements ;
  - suggestions qui **passent à la ligne** au lieu d'être tronquées.
  L'ordre personnalisé est conservé quand de nouvelles sections arrivent.
- **Explorer.**
  - Onglets Lieux et Sorties.
  - **Pagination serveur** : « Afficher plus », avec le compteur « n sur total ».
  - **« Rechercher dans cette zone »** : limite à la zone visible de la carte.
- **Carte.**
  - **Marqueurs regroupés** : groupes chiffrés ; toucher un groupe zoome dessus. Un groupe mixte n'est jamais présenté comme « vérifié ».
  - **Carte sombre** : style OpenFreeMap `dark` en thème sombre.
- **Fiches de lieux** : actions rapides Appeler, Itinéraire (application de cartes), Demander au Copilot, Obstacle aux abords.
- **Plan.**
  - Carte Trajet : étapes, lignes, accessibilité du trajet, imprévus.
  - Encart de la sortie liée.
  - Bascule **Toutes / À traiter** pour simplifier les 8 étapes.
- **Copilot premium** : réponses rapides, résultats numérotés et cliquables, cartes de scénarios, Freedom Score détaillé, résumé de trajet, historique, dictée. L'onglet s'appelle désormais « Copilot ».
- **Identité visuelle.**
  - Icône originale : un U ouvert qui s'élance en flèche, sur un horizon, avec un soleil levant, en iris → lagon.
  - Déclinée en icône adaptative et monochrome (icônes à thème d'Android 13).
  - Générée par `tools/brand/make_icon.py`, logo repris à la connexion.
- Grandes zones tactiles (≥ 48 dp) et libellés textuels conservés.

## Agent 6 — QA et sécurité
- Les **cinq jobs CI** sont conservés.
- **Nouveaux tests backend** :
  - `p2.move` (8), `p2.night` (7), `p2.copilot` (9) ;
  - `p2.openapi` (2), `p2.home-map` (2) ;
  - `p2.demo-exclusion` (2) ;
  - `p2.concurrency` (4) : validation concurrente, isolation des comptes.
- **Nouveaux tests Flutter** (`test/phase2_test.dart`, 21) :
  - regroupement des marqueurs ;
  - pagination ;
  - onglet Sorties, fiche événement, « Organiser ma sortie » ;
  - Déplacements, sessions, consentements, fuseau, modération masquée ;
  - accueil, trajet du plan ;
  - Copilot : réponses rapides, scénarios, conversation sensible, historique, micro.
  Les 6 nouveaux écrans passent aussi les tests de texte à 200 %, d'écran de 320 dp et de mode sombre.
- **E2E Android** étendu : sorties réelles, fiche, plan de sortie, Copilot (sorties réelles puis question), Déplacements et **carte sombre**.

## Limites (non masquées)
- **Accessibilité des transports.** Le GTFS STAN ne publie presque aucune donnée d'accessibilité : 1 arrêt et 0 course. OpenStreetMap n'en complète que 50 arrêts sur 962. Aucun trajet ne peut donc être « confirmé accessible ». Horaires théoriques uniquement : ni retards, ni travaux, ni pannes d'ascenseur en temps réel.
- **Validité des horaires** : le GTFS actuel est valable jusqu'au **24/02/2027**. Au-delà, l'API répond « hors période » et le plan revient à l'estimation forfaitaire, tant que l'instantané n'est pas renouvelé (workflow `pilot-data.yml`).
- **Trajets à pied ou en fauteuil** : estimés à vol d'oiseau × 1,3. Pas de profil fauteuil routier, car le serveur OSRM public n'en a pas et limite son usage.
- **DATAtourisme Nancy** : aucune information PMR, aucun lien de billetterie. L'agenda dépend de ce que les offices publient.
- **OpenAgenda** n'est pas branché : il faut une clé de compte, à décider par Luca.
- **Sélection d'un marqueur sur la carte** : non testée automatiquement. La carte est une vue native MapLibre, non pilotable depuis un test Flutter. Le regroupement est couvert par des tests unitaires, la carte par les captures E2E.
- **Saisie vocale** : non testée sur un appareil réel. L'émulateur de la CI n'a ni micro ni reconnaissance locale.
- **Fournisseur IA externe** : code présent, jamais appelé ici. Aucune clé n'est configurée ; toute activation demande l'accord de Luca.
- **ODbL** : la décision de Luca sur l'exposition publique des données dérivées d'OSM est toujours en attente. Les tags d'accessibilité OSM des arrêts sont désormais utilisés aussi.
- **Galaxy A56 réel et TalkBack** : toujours non testés ([docs/TALKBACK_PROTOCOL.md](docs/TALKBACK_PROTOCOL.md)).
