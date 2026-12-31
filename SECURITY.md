# Sécurité et confidentialité

## Principes
Privacy by design, collecte minimale, aucune donnée de diagnostic, jamais de ciblage publicitaire à partir d'informations liées au handicap.

## Mesures en place

| Domaine | Mesure |
|---|---|
| Mots de passe | bcrypt (coût 12), 10 caractères min. avec lettre et chiffre ; temps de réponse constant si l'e-mail est inconnu |
| Sessions | JWT d'accès HS256 de 15 min lié à sa session (`sid`, vérifiée à chaque requête) ; refresh token aléatoire de 48 octets stocké **haché** (SHA-256), rotation **atomique** à chaque usage, révocation de la famille en cas de réutilisation ; liste et révocation des sessions par l'utilisateur |
| Données sensibles | Besoins d'accessibilité, accompagnement, routines, **événements du planning, conversations, plans** chiffrés en **AES-256-GCM** côté application (`FIELD_ENCRYPTION_KEY`) ; vérifié par test (le texte clair n'apparaît pas en base) |
| Stockage mobile | Jetons dans Keystore / Keychain (`flutter_secure_storage`) |
| Entrées | Validation Zod de chaque route, corps JSON limité à 100 Ko |
| En-têtes | `helmet`, `x-powered-by` désactivé, CORS configurable |
| Abus | Rate limiting : 30 requêtes / 15 min sur l'authentification, 20 messages / min à l'assistant, 10 signalements / 24 h par compte |
| Isolation | Toutes les requêtes filtrées par `userId` ; testé (un utilisateur ne peut ni lire ni modifier les événements d'un autre) |
| Journaux | pino avec masquage (authorization, mots de passe, jetons, contenus) ; ni corps ni paramètres de recherche journalisés |
| Configuration | Démarrage refusé si variables invalides ; secrets par défaut interdits en production ; aucune valeur de secret affichée |
| RGPD | Consentement explicite à l'inscription (horodaté) ; export JSON (`GET /me/export`) ; effacement des données sensibles ; suppression définitive du compte en cascade (mot de passe requis) |
| IA | Mode local par défaut. IA externe uniquement avec consentement explicite. **Phase 2** : un classifieur de sensibilité (catégories RGPD art. 9 et motifs de contexte) marque la conversation, qui reste ensuite **entièrement locale** ; le contexte de dialogue est chiffré (`contextEnc`) ; les modèles externes ne reçoivent que des sorties d'outils minimisées, jamais les outils `explain_score` ni `plan_journey` (données personnelles). Identifiants masqués, historique borné, budget quotidien, garde-fous médicaux avant et après le modèle. Aucune réservation, aucune modification de soin prescrit. |
| Transport | HTTPS requis en production (serveur : CORS HTTPS ; app : `APP_ENV=prod` impose HTTPS et une liste de serveurs approuvés) ; HTTP autorisé uniquement en debug ou APK de test explicite |
| Conservation | Conversations inactives supprimées après 90 jours (`CONVERSATION_RETENTION_DAYS`) |
| Modération (V2 P1) | Contributions en attente de relecture, jamais publiées directement (20 par 24 h). Rôle `MODERATOR` attribué uniquement en ligne de commande (`npm run set-role`). Un modérateur ne peut pas valider sa propre contribution. Décision atomique (une seule décision par contribution, les suivantes reçoivent 409). L'identité de l'auteur est masquée dans la file de modération. |
| Photos (V2 P1) | Les photos sont chargées directement depuis Wikimedia (`*.wikimedia.org`), donc l'adresse IP de l'appareil est visible par Wikimedia. Aucune donnée de compte n'est transmise. Un proxy d'images serait à envisager avant la production. |

## Inventaire des données personnelles

| Donnée | Où | Protection | Envoyée à un tiers ? |
|---|---|---|---|
| E-mail, nom affiché | `User` | Clair (nécessaire à la connexion) | Non |
| Mot de passe | `User.passwordHash` | bcrypt | Non |
| Besoins d'accessibilité, besoins indispensables, largeur de porte, accompagnement, routines, temps de préparation | `Profile.sensitiveEnc` | AES-256-GCM | Non |
| Ville, modes de déplacement, préférences de transport, centres d'intérêt | `Profile` | Clair | Ville et centres d'intérêt seulement, à l'IA externe, si consentement |
| Consentements (confidentialité, IA externe) | `User`, `Profile` | Clair, horodaté | Non |
| Événements du planning (titre, notes, lieu) | `CalendarEvent` | AES-256-GCM (dates et catégorie en clair pour la détection de conflits) | Non |
| Plans (envie, titre, contenu) | `Plan` | AES-256-GCM (date et statut en clair) | Non |
| Conversations et messages | `Conversation`, `ChatMessage` | AES-256-GCM ; supprimées après 90 j d'inactivité | Message courant masqué et historique filtré, à l'IA externe, si consentement et sans terme de santé |
| Avis, signalements, contributions | `Review`, `Report`, `Contribution`, `AccessibilityAttribute` | Clair (contenu public ou de modération) ; inclus dans l'export | Non |
| Checklist des plans (cases cochées) | `Plan.checklist` | Clair (identifiants de lignes et booléens, sans texte) | Non |
| Sessions (appareil, dernière utilisation) | `RefreshToken` | Jeton haché | Non |
| Routines, aides (nom, téléphone, notes), absences | `LifeRoutine`, `Helper`, `HelperAbsence` | AES-256-GCM (horaires et récurrence en clair pour les conflits) | Non |
| Freedom Pass | `FreedomPass.contentEnc` | AES-256-GCM | Seulement les rubriques choisies, à la personne qui scanne le QR, jusqu'à expiration ou révocation |
| Partages (planning, ICS, carte) | `ShareLink` | Empreinte SHA-256 du jeton ; libellé et contenu figé chiffrés ; contenu effacé à l'expiration ou à la révocation | Lecture par le détenteur du lien uniquement |
| Cache hors ligne et rappels (téléphone) | `flutter_secure_storage`, alarmes Android | Chiffré par le système ; titre générique sur l'écran verrouillé par défaut | Non ; effacés à la déconnexion |
| Accès à Together (majorité à venir pour un mineur, règles acceptées) | `TogetherEligibility` | Clair (nécessaire aux filtres) ; aucune date pour un adulte | Non |
| Mesures et demandes de réexamen | `TogetherSanction`, `TogetherAppeal` | Textes en AES-256-GCM (type, motif et dates en clair) | Non |
| Compteur d'appels IA | `AiUsage` | Nombre par jour, sans contenu | Non |

Export complet : `GET /me/export`. Suppression du compte : cascade sur toutes ces tables.

## Avant toute mise en production (non fait)
- **Analyse juridique** (DPO, AIPD) : les besoins d'accessibilité et routines de soins peuvent constituer des **données de santé** au sens du RGPD (art. 9) ; un hébergement certifié HDS peut être requis en France.
- Gestion des clés (KMS), rotation de `FIELD_ENCRYPTION_KEY`, sauvegardes chiffrées.
- Rate limiting distribué (Redis) derrière un équilibreur de charge.
- Audit de sécurité externe et tests d'intrusion.
- Politique de confidentialité et CGU rédigées par un juriste.
- Modération : outil web pour les modérateurs (l'API existe, pas d'interface) ; modération des avis texte.
- Clé de signature Android dédiée (l'APK de test utilise la clé de debug).

## Phase 2
- **Concurrence** : validation de plan sous verrou consultatif PostgreSQL par utilisateur, avec verrou optimiste (`updatedAt`) pour le recalcul et la modification. Testé : deux validations simultanées sur le même créneau donnent un seul succès.
- **Isolation des comptes** : un autre compte ne peut ni lire, ni valider, ni cocher, ni annuler un plan (test `p2.concurrency`). Favoris d'événements, obstacles et conversations sont filtrés par `userId`.
- **Obstacles** : 20 signalements en attente au maximum par compte. Publication seulement après modération, sans auto-modération. L'auteur n'est jamais exposé.
- **Préférences de déplacement** (arrêt de domicile, heure de retour) : dans le profil sensible chiffré.
- **Position** : permission demandée seulement par « Ajouter ma position » (Prévenir un proche), une lecture, au premier plan. Le service d'arrière-plan du greffon est retiré du manifeste. Aucune position n'est envoyée au serveur ni gardée.
- **Voix de lecture** : une voix qui demande le réseau n'est jamais choisie.
- **Saisie vocale** : permission `RECORD_AUDIO` demandée au premier usage. Reconnaissance forcée sur l'appareil (`onDevice`), sans repli en ligne.
- **OpenAPI** public (`/api/v1/openapi.json`) : il décrit les routes, jamais de données.

## Phase 3 (Freedom Life et Freedom Pass)
- **Partages publics** (`/p/:token`, `/s/:token`, `/api/v1/public/*`) : jeton aléatoire de 48 octets, seule son empreinte est stockée. Expiration obligatoire (carte : 5 min à 7 jours, 30 min par défaut). Révocation immédiate. Un lien expiré ou révoqué répond 410 et son contenu figé est effacé. Réponses `no-store`, `noindex`, `Referrer-Policy: no-referrer`, HTML échappé, 60 requêtes/min par adresse.
- **Pas de partage médical automatique** : rien n'est coché par défaut, aperçu exact obligatoire côté app. Un texte qui ressemble à une donnée de santé ou sensible bloque le partage (409) sans confirmation explicite.
- **Planning partagé** : catégories choisies, niveau de détail occupé/libre par défaut, jamais les notes, lieux seulement sur demande.
- **Soins prescrits** : les déplacer ou les supprimer exige une confirmation explicite (`?confirm=prescribed`). Ni la résolution de conflits ni le Copilot ne les déplacent.
- **Isolation des comptes** testée (`p3.isolation`) : un autre compte voit des listes vides, reçoit 404 pour modifier, supprimer ou révoquer, et 400 pour associer une aide qui ne lui appartient pas. Supprimer le compte invalide ses liens publics.
- **Rappels** : programmés localement sur l'appareil, sans service tiers. Le texte de l'écran verrouillé reste générique tant que la personne ne l'a pas changé.
- **Notifications push** (facultatives, inactives sans configuration) : accord séparé par appareil, texte fixe sans donnée personnelle, identifiant d'appareil chiffré et lié à la session, clé Google hors du dépôt. Détail : [docs/NOTIFICATIONS_PUSH.md](docs/NOTIFICATIONS_PUSH.md).
- **Coffre-fort documentaire** : non activé (aucun document médical réel stocké avant validation juridique et sécurité).
## Déploiement bêta (2026-12-20)
- Hébergement recommandé : Scaleway Paris (API serverless + PostgreSQL serverless), voir [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).
- Démarrage refusé en production si la base distante n'est pas en TLS (`sslmode=require`).
- Inscription sur **code d'invitation** (`BETA_INVITE_CODE`, comparaison en temps constant) ; `GET /auth/config` n'expose qu'un booléen.
- APK bêta : `APP_ENV=prod`, HTTPS et hôte unique imposés, signé avec une clé de bêta stable (hors git).
- Vérifications de confidentialité et actions restantes (consentement explicite aux données d'accessibilité, AIPD, DPA) : [docs/PRIVACY_BETA.md](docs/PRIVACY_BETA.md).

## Freedom Together V4 (2026-12-24)
Chaque point ci-dessous est couvert par `backend/tests/p8.together-v4.test.ts` ou par les tests des versions précédentes.

- **Autorisation** : chaque lecture et écriture d'un groupe revérifie, dans la même transaction, l'appartenance active et l'absence de blocage. Un non-membre, un invité ou une personne retirée reçoit 404.
- **Conversations** : messages, sondages, tâches, trajets et partages chiffrés au repos (AES-256-GCM). Les textes n'apparaissent pas en clair en base. Ce n'est pas un chiffrement de bout en bout.
- **Consentement** : contact, groupe, partage et trajet demandent un accord explicite. L'API refuse un partage sans `acceptSharing: true`.
- **Révocation** : un blocage, un retrait ou un départ supprime messages de groupe, votes, trajets, réponses et partages de la personne, et ferme aussitôt l'accès.
- **Aucun partage automatique** : besoins, routines, planning et e-mail ne sont jamais lus pour être montrés au groupe. Les besoins servent seulement à comparer un lieu, dans la réponse envoyée à leur propriétaire.
- **Notifications** : `/together/activity` ne renvoie aucun extrait de message. Aucun service tiers. Texte générique sur l'appareil, sauf choix contraire.
- **Sur l'appareil** : aucun message Together n'est écrit sur le disque ; brouillons en mémoire, effacés à la déconnexion.
- **Export et suppression** : l'export contient ce que la personne peut lire et ses réglages ; supprimer le profil ou le compte efface tout en cascade.
- **Débit** : 600 lectures et 120 écritures par compte et par 15 minutes.
- **Reste à traiter** : pseudo des personnes bloquées conservé en clair dans la liste de blocage. (Sanctions, recours et conservation : voir vague 4.)

## Vague 3 : Freedom Admin, Copilot 3.0, widget (2026-12-24)
Couvert par `backend/tests/w3.admin.test.ts`, `backend/tests/w3.copilot3.test.ts` et `mobile/test/launch_widget_test.dart`.

- **Aucun document stocké sur le serveur** par Freedom Admin. Depuis F25, le serveur garde la fiche d'une pièce (nom chiffré, dates, versions), jamais son contenu. La copie facultative est chiffrée sur le téléphone, effacée à la déconnexion et au retrait de l'accord. Un dépôt de justificatifs sur le serveur attend toujours une validation juridique et technique.
- **Chiffrement au repos** (AES-256-GCM) : titre, organisme, numéro et notes des démarches, libellés d'échéances, historique, mémoire du Copilot.
- **Isolation** : chaque démarche, échéance et souvenir est filtré par compte ; un autre compte reçoit 404. Limites : 50 démarches, 30 échéances par démarche, 100 souvenirs.
- **Courriers** : générés à la demande, jamais envoyés, rien de médical inséré ; le brouillon n'est pas conservé.
- **Copilot** : Together, Admin et Pass refusés par défaut ; un module non autorisé n'est jamais lu. Mémoire seulement sur demande ; la désactiver efface tout. Aucun soin prescrit n'est déplacé automatiquement, même dans les scénarios proposés.
- **Widget Android** : n'affiche aucune donnée. L'activité principale étant exportée, l'écran demandé de l'extérieur est vérifié par liste blanche (raccourcis seulement) et ouvert uniquement après connexion.
- **Export et suppression** : démarches, échéances, historique, réglages et mémoire du Copilot sont dans l'export RGPD et supprimés avec le compte.
- **Aucun service externe** ajouté. Les sources officielles sont de simples liens.

## Vague 5 : accord explicite et mode essai (2026-12-25)

- Les besoins d'accessibilité, le Freedom Pass, les soins et aides du planning et les démarches demandent un accord distinct, vérifié par le serveur et non seulement par l'écran. Le retrait efface tout ce qu'il couvre.
- Le mode essai n'ouvre aucune connexion à l'API et n'existe pas dans les versions de production.
- Un brouillon du Copilot est une proposition de lecture : le serveur n'écrit rien avant l'enregistrement par la personne.
- `checkDecrypt.ts` n'affiche que des nombres, jamais un contenu.
- Reste à faire : relecture juridique ([docs/AIPD_BROUILLON.md](docs/AIPD_BROUILLON.md)).

## Vague 4 : modération de Together (2026-12-25)
Couvert par `backend/tests/w4.moderation.test.ts`. Détail : [docs/VAGUE4_MODERATION.md](docs/VAGUE4_MODERATION.md).

- **Mesures liées au compte** : vérifiées côté serveur sur toutes les routes Together, y compris l'activité et le Copilot. Un profil exclu ne peut pas être recréé.
- **Confidentialité** : la personne visée ne reçoit ni l'identité du déclarant, ni celle du modérateur, ni la note interne. Explications, demandes et réponses chiffrées (AES-256-GCM).
- **Conflits d'intérêts** : personne ne traite un signalement ou un recours qui le concerne ; l'auteur d'une mesure ne la réexamine pas si un autre modérateur existe.
- **Mineurs** : séparation avec les adultes vérifiée à chaque invitation, acceptation et entrée dans un groupe. Âge déclaré, non vérifié. Les dates gardées pour un mineur permettent de déduire son mois de naissance.
- **Conservation** : extraits signalés effacés 183 jours après la décision, sauf réexamen en cours.
- **Export** : âge déclaré et mesures inclus dans l'export du compte. **Suppression du compte** : tout est effacé, mesures comprises, ce qui permet de contourner une mesure par une réinscription.

## Vague 8 et F8 à F15 (2026-12-27)

- `GET /auth/config` est public et donne l'âge minimal et la présence d'un code d'invitation. Rien de personnel.
- Invitations et codes de mot de passe : usage limité, expiration, révocation ; seule une empreinte est gardée.
- Nouvelles tables personnelles chiffrées, exportées, effacées au retrait de l'accord : `VenueAnswer`, `OutingSession`, `OutingRevision`, `PlanEdit`, `OutingReview`, `OutingTemplate`.
- Un signalement passe par un filtre (adresse, téléphone, heure, habitude) puis par la relecture de son auteur. Le filtre peut laisser passer une tournure.
- Une sortie en cours est gardée sur le téléphone dans le stockage chiffré du système, effacée à la déconnexion ou à la fermeture de la session.

## F27 et F28 (2026-12-27)

- **Frais d'une sortie** : `TogetherLedger` et `TogetherCostPrivate` sont chiffrés. Un membre hors des comptes ne reçoit aucun montant. Le plafond et les frais personnels ne figurent que dans la réponse faite à leur auteur (testé). Aucune transaction ni coordonnée bancaire.
- **Widget « Prochaine étape »** : l'app n'écrit dans le stockage privé du téléphone que ce qui doit s'afficher ; par défaut, des heures seulement. Ce fichier n'est pas chiffré : son contenu est déjà visible sur l'écran d'accueil. Il est effacé à la déconnexion.
- **Écran demandé de l'extérieur** : `/plans/<id>` n'est accepté qu'avec le compte connecté ; tout le reste passe par la liste blanche.
- **Copie d'un événement** : un seul élément, aperçu exact, jamais de note ni de nom d'aide.

## F29 (2026-12-27)

- **Message de groupe préparé** : stocké chiffré avec la modification du plan, effacé quand la personne l'écarte, exporté avec ses données. L'API du planificateur n'envoie aucun message.
- **Groupes visibles** : la sortie liée et la liste des groupes passent par les mêmes règles d'accès que Together (membre arrivé, aucun blocage). Un groupe quitté ou bloqué n'apparaît plus.
- **Modèle externe** : il reçoit l'état de l'aperçu, jamais le texte du message, un horaire, un nom ni une limite ; il ne peut ni appliquer, ni envoyer.
