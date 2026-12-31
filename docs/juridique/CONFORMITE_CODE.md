# Conformité : ce que fait vraiment le code

> **Brouillon, pas un avis juridique.** Code relu le 26/12/2026 (commit `9d8fe87`). Le tableau décrit le code **avant** la vague 7 ; la section suivante dit ce qui a été corrigé depuis. Chemins relatifs à la racine du dépôt ; `src/` = `backend/src/`, `schema` = `backend/prisma/schema.prisma`, `app/` = `mobile/lib/`.

## Ce qui est en place

| Exigence | Ce que fait le code | Preuve |
|---|---|---|
| Consentement explicite (RGPD 9) | Texte séparé, case jamais cochée d'avance, daté, versionné, exigé par le serveur | `src/modules/profile/consentText.ts:11-24`, `service.ts:155`, `consent.ts:9-12`, `app/features/profile/needs_consent.dart:44-51` |
| Retrait aussi simple | Un bouton ; efface besoins, Freedom Pass, soins, aides, démarches, et coupe les liens de carte et de planning | `src/modules/profile/consent.ts:15-34` |
| Chiffrement des textes | AES-256-GCM, clé hors de la base | `src/lib/crypto.ts:7-13`, `src/lib/prisma.ts:17-44` |
| Mots de passe et sessions | bcrypt coût 12 ; jetons hachés, valables 30 jours | `src/modules/auth/routes.ts:69`, `sessions.ts:8,23` |
| Accès et portabilité | Export JSON | `src/modules/profile/routes.ts:49-98` |
| Effacement | Compte supprimé en cascade, avec mot de passe | `src/modules/profile/routes.ts:102-113` |
| Conservation | Conversations inactives 90 jours ; extraits signalés 183 jours après décision ; appareils push sans session, chaque jour | `src/config.ts:22`, `src/modules/assistant/retention.ts:6-18`, `src/modules/moderation/together.ts:144-160`, `src/modules/push/service.ts:82-92` |
| Liens de partage | Empreinte seule, carte 5 min à 7 jours, planning 1 h à 30 jours, calendrier 1 à 365 jours, révocation | `src/modules/share/service.ts:27-31,74-80`, `pass/routes.ts:72`, `life/routes.ts:398-405` |
| IA externe coupée par défaut | Mode local ; accord séparé ; messages sensibles exclus | `src/config.ts:13`, `schema:117`, `src/modules/assistant/privacy.ts:65-75` |
| Voix | Reconnaissance demandée sur l'appareil | `app/features/assistant/voice_input.dart:59` |
| Push Google | Accord par appareil, texte fixe, identifiant chiffré | `src/modules/push/routes.ts:12-32`, `fcm.ts:60-82` |
| Mineurs dans Together | 15 ans minimum, séparés des adultes, absents de l'annuaire. Âge déclaré, non vérifié | `src/modules/together/safety.ts:30-34,96-112`, `routes.ts:100,118` |
| Modération humaine et recours | Décision par une personne, motif, une demande de réexamen sous 183 jours | `src/modules/moderation/together.ts:66-90,121-141`, `safety.ts:114-125` |

## Corrigé pendant la vague 7 (26/12/2026)

| N° | Correction | Preuve |
|---|---|---|
| E1 | Jetons des liens de partage masqués dans les journaux de l'application. Reste à vérifier : les journaux de l'hébergeur | `src/lib/logger.ts` (`loggedUrl`), `backend/tests/w7.privacy.test.ts` |
| E2 | Données jointes aux réponses du Copilot chiffrées en base. Les anciennes lignes d'une base de développement restent en clair ; aucune base n'est en ligne | `src/lib/prisma.ts`, même test |
| E3 (texte seulement) | L'accord dit maintenant ce qui est chiffré et ce qui ne l'est pas ; version `2026-12-26`. Les moyens de déplacement et les catégories restent en clair | `src/modules/profile/consentText.ts` |
| E7 (en partie) | Au retrait, les plans ne gardent que le lieu et les horaires. **Restent** : marche maximale, préparation, arrêt habituel et heure de retour, ni couverts ni effacés | `src/modules/profile/consent.ts` (`withoutNeeds`), même test |
| E9 | Sauvegarde Android et transfert vers un autre téléphone désactivés. Non vérifié sur un téléphone | `AndroidManifest.xml`, `res/xml/data_extraction_rules.xml` |
| E11 | Contenu des partages expirés effacé chaque heure | `src/modules/share/service.ts` (`purgeExpiredShares`), même test |
| E17 | Le Copilot dit qu'il est un programme automatique et qu'il peut se tromper | `app/features/assistant/assistant_screen.dart` |

E4, E5, E6 et E8, à corriger avant le premier testeur, attendaient une décision de luca ou du juriste. La vague 8 en traite une partie, ci-dessous.

## Corrigé pendant la vague 8 (26/12/2026)

Corrections techniques. Aucun texte n'a été relu par un juriste, et ce tableau ne dit pas que l'application est conforme.

| N° | Correction | Ce qui reste | Preuve |
|---|---|---|---|
| E4 | Écran « Vos données » avant la case et dans Profil, avec un bandeau « Texte provisoire, pas encore relu par un juriste ». Case « J'ai lu ». Version enregistrée ; un texte changé entre-temps est refusé | Responsable, contact, hébergeur, transferts et durée après la bêta : affichés « à compléter » | `src/modules/auth/privacyText.ts`, `app/features/auth/your_data_screen.dart`, `backend/tests/w8.accounts.test.ts`, `mobile/test/wave8_account_test.dart` |
| E5 | Déclaration « J'ai au moins N ans » exigée par le serveur (`BETA_MIN_AGE`, 15 par défaut, 15 à 18). Seuls la version, la date et le seuil sont gardés | Le seuil est à choisir. L'âge n'est pas vérifié. Les comptes créés avant n'ont pas de déclaration | `src/modules/auth/routes.ts`, `src/config.ts`, mêmes tests |
| E6 | Table `ConsentRecord` : type, version, donné ou retiré, date. Couvre besoins, IA externe et lecture de « Vos données ». Conservée au retrait, visible dans Consentements, exportée, effacée avec le compte | Durée à fixer avec le juriste. Règles de Together : dernière acceptation seulement. Accords donnés avant la vague 8 : la migration reprend le dernier état connu, pas les retraits antérieurs | `src/modules/profile/consent.ts` (`consentHistory`), migration `20261227010000_wave8_comptes` |
| E7 | Marche maximale, préparation, arrêt habituel et heure de retour sont sous l'accord et effacés au retrait. Nouvelle version du texte : `2026-12-27` | Un accord donné sur l'ancien texte est redemandé | `src/modules/profile/consentText.ts`, `backend/tests/w5.needs-consent.test.ts` |
| E8 (en partie) | L'accord « santé » et l'accord « IA externe » sont deux choix séparés dès le premier lancement | Responsable et contact manquants ; plusieurs finalités dans le même accord | `app/features/onboarding/onboarding_screen.dart` |
| E12 (en partie) | Purge quotidienne : sessions et liens terminés depuis plus de 30 jours, invitations de même, codes de réinitialisation après un jour, retours de bêta (90 jours après traitement, un an au plus) | Comptes inactifs, sanctions, signalements et obstacles expirés. Durées à confirmer | `src/modules/auth/retention.ts`, `w8.accounts`, `w8.feedback` |
| E13 (en partie) | Changement de mot de passe, et mot de passe oublié avec un code à usage unique donné par l'équipe | Pas de changement d'e-mail. L'équipe doit s'assurer de l'identité avant de donner un code | `src/modules/auth/reset.ts`, `src/scripts/resetCode.ts` |
| E14 (en partie) | Export dans un fichier temporaire partagé puis effacé, au lieu du presse-papiers. Identifiant du modérateur et identifiants internes d'autres personnes retirés | Signalements reçus et contexte du Copilot toujours absents de l'export. Android garde une copie de partage, effacée à la prochaine ouverture de l'écran ou à la déconnexion : non vérifié sur un téléphone | `src/modules/profile/export.ts`, `app/core/export/export_file.dart` |
| E20 (en partie) | Écran « Mentions et licences » : sources, licences des données et des logiciels | Mentions légales affichées « à compléter ». L'offre de base ODbL reste à décider | `app/features/profile/legal_screen.dart` |

Aussi dans cette vague :

- **Journaux.** Relecture des appels au journal : ni e-mail, ni code, ni jeton. Une erreur de la base pouvait recopier les valeurs envoyées : corrigé (`src/lib/prisma.ts`, `src/lib/errors.ts`) et testé.
- **Secrets.** Recherche de clés connues (AWS, GitHub, Google, clés privées) dans les fichiers et dans l'historique local : rien trouvé. Une recherche par motifs ne prouve pas l'absence de secret.
- **Restauration.** Exercice relancé en local sur la base de test : voir [PRIVACY_BETA.md](../PRIVACY_BETA.md).

## Écarts

Gravité : 🔴 à corriger avant le premier testeur ; 🟠 avant une ouverture publique ; 🟡 à améliorer.

| N° | Exigence | Ce que fait le code | Preuve | Correction proposée |
|---|---|---|---|---|
| **E1** 🔴 | Sécurité (RGPD 32) | Le journal enregistre l'adresse complète des liens de partage, **jeton compris**. Qui lit les journaux peut ouvrir une carte ou un planning actif. **Confirmé par essai** avec un jeton fictif. Contredit `DEPLOYMENT.md` (« ni jetons ») | `src/app.ts:42` | Dans `serializers.req`, remplacer le jeton de `/p/…`, `/s/…` et `/api/v1/public/(pass\|schedule\|ics)/…` par `[masqué]`. Ajouter un test. Vérifier aussi les journaux propres à l'hébergeur |
| **E2** 🔴 | Sécurité (RGPD 32), données de santé | `ChatMessage.payload` est **en clair** : titres de soins et noms d'aides (résumé du jour), nom d'accompagnant, et marque « crise » après un message de détresse. Contredit `SECURITY.md` (conversations chiffrées) | `schema:398`, `src/lib/prisma.ts:20,44`, `src/modules/assistant/tools.ts:358,375`, `src/modules/life/summary.ts:33-35`, `orchestrator.ts:46`, `routes.ts:81` | Ajouter `chatMessage: ['payload']` à `JSON_FIELDS`, étendre la lecture (`prisma.ts:71` ne traite que `content`), chiffrer l'existant, tester le texte brut en base |
| **E3** 🔴 | Information exacte (RGPD 5, 13) | L'accord dit « Ils sont chiffrés ». Restent en clair : moyens de déplacement, transports, catégorie « soin » ou « aide », soin prescrit, type de démarche (AAH, PCH…), dates, statut et pièces cochées | `consentText.ts:19`, `schema:108-110,321,333,582,1213-1226` | Déplacer `mobilityModes` et `transportPrefs` dans `sensitiveEnc`. Écrire « les textes et vos besoins sont chiffrés ; les dates et catégories servent au fonctionnement et ne le sont pas ». Changer la version |
| **E4** 🔴 | Information (RGPD 12, 13) | L'inscription demande d'« accepter la politique de confidentialité », mais **aucun texte ni lien n'existe** dans l'application. La version acceptée n'est pas gardée | `app/features/auth/auth_screens.dart:371`, `app/features/profile/account_screens.dart:576-580`, `schema:19` | Afficher la politique avant la case et dans Profil. Remplacer « J'accepte » par « J'ai lu ». Enregistrer la version |
| **E5** 🔴 | Mineurs (RGPD 8, loi 78-17 art. 45) | Aucun âge demandé à l'inscription : un moins de 15 ans peut créer un compte **et** donner l'accord « santé ». L'âge n'est contrôlé que dans Together | `src/modules/auth/routes.ts:36-46`, `src/modules/together/rules.ts:7` | Déclaration d'âge à l'inscription (18 ou 15 ans selon la décision de luca), vérifiée par le serveur |
| **E6** 🔴 | Preuve du consentement (RGPD 7.1) | Le retrait efface la version et la date de l'accord ; un nouvel accord efface la date de retrait. L'accord « IA externe » n'est pas daté | `consent.ts:21-24`, `service.ts:179-181` | Table d'historique : type, version, donné ou retiré, date. Durée à fixer avec le juriste |
| **E7** 🔴 | Retrait effectif (RGPD 7.3, 17) | Après retrait, les plans gardent la comparaison lieu/besoins, et le profil garde marche maximale, préparation, arrêt habituel et heure de retour, ni couverts ni effacés | `consent.ts:15-33`, `consentText.ts:27`, `src/modules/planner/engine.ts:39-49`, `service.ts:69-76` | Au retrait, effacer ou recalculer les plans sans besoins. Ajouter `maxWalkMinutes`, `prepTimeMinutes`, `homeStopId`, `returnBy` à la liste couverte |
| **E8** 🔴 | Consentement éclairé et spécifique (RGPD 4, 7) | L'accord ne dit pas qui est responsable, ne donne pas de contact, et réunit plusieurs finalités | `consentText.ts:13-24` | Ajouter responsable, contact, lien vers la politique. Séparer si le juriste le demande |
| **E9** 🔴 | Sécurité sur le téléphone | Les titres des rappels, soins compris, sont donnés au module de notifications, qui les garde dans un fichier de préférences **non chiffré par ce module**. La sauvegarde Android n'est pas désactivée : ils peuvent partir chez Google | `app/core/notifications/reminders.dart:70-77`, `mobile/android/app/src/main/AndroidManifest.xml:9-13` (pas d'`allowBackup`) | `android:allowBackup="false"` et règles `dataExtractionRules`. À vérifier sur un téléphone |
| **E10** 🟠 | DSA 11, 12, 16, 17 | Together : signalement de personne ou de message en place. Manquent : canal pour un non-membre, point de contact, signalement d'un avis ou d'un texte de lieu, **réponse à l'auteur du signalement**, voies de recours hors application. L'explication est exigée à l'écran mais facultative dans l'API | `src/modules/together/routes.ts:225`, `src/modules/moderation/together.ts:24,66-90`, `app/features/moderation/together_decision_screen.dart:101-109` | Rendre `explanation` obligatoire dans l'API hors rejet ; montrer « traité » à l'auteur ; ajouter règle visée et recours ; formulaire ou e-mail public |
| **E11** 🟠 | Conservation (RGPD 5.1.e) | Une carte expirée n'est effacée que **si quelqu'un rouvre le lien**. Contredit `SECURITY.md` (« contenu effacé à l'expiration ») | `src/modules/share/service.ts:57-61` | Tâche quotidienne : vider `snapshotEnc` des liens expirés |
| **E12** 🟠 | Conservation | Aucune purge des comptes inactifs, sessions expirées, liens terminés, sanctions, signalements et obstacles expirés | `src/server.ts:11-13` (trois tâches seulement) | Tâches selon les durées du [registre](REGISTRE_TRAITEMENTS.md#durées-de-conservation) |
| **E13** 🟠 | Rectification (RGPD 16), accès | Pas de changement d'e-mail ni de mot de passe oublié. Une personne bloquée dehors ne peut ni exporter ni supprimer | `src/modules/profile/service.ts:107-123`, `src/modules/auth/routes.ts:56-114` | Procédure manuelle d'abord ([DROITS](DROITS_ET_VIOLATIONS.md)), parcours ensuite |
| **E14** 🟠 | Accès (RGPD 15) | L'export n'indique pas l'existence des signalements reçus ni le contexte du Copilot (`contextEnc`). Il contient l'identifiant interne du modérateur. Il est copié dans le **presse-papiers**, lisible hors de l'application | `src/modules/profile/routes.ts:57,61,67,78`, `app/features/profile/profile_screens.dart:350` | Ajouter ces informations sans identifier l'auteur, retirer `moderatorId`, proposer un fichier |
| **E15** 🟠 | Information, transferts (RGPD 13, 44) | La carte contacte OpenFreeMap et les photos viennent de Wikimedia : l'adresse IP (et la zone regardée) leur est visible. L'application ne le dit pas | `app/features/explore/explore_map.dart:12-13`, `app/design/widgets/place_visuals.dart:34` | Le dire dans la politique (fait en brouillon). Plus tard, relais ou hébergement propre |
| **E16** 🟠 | LCEN art. 6, décret 2021-1362 | La suppression efface aussi l'identité, les contenus et les sanctions, et les signalements faits par la personne. Aucune adresse IP n'est gardée par l'application | `src/modules/profile/routes.ts:110`, `schema:811-812` | Question 7. **Ne rien conserver de plus avant la réponse** |
| **E17** 🟠 | Règlement IA art. 50 | L'écran du Copilot ne dit pas que c'est un système automatisé | `app/features/assistant/assistant_screen.dart:170-173` | « Le Copilot est un programme automatique, pas une personne. Il peut se tromper. » |
| **E18** 🟠 | Google Play | Suppression dans l'application : oui. Page web de demande : non | `app/features/profile/profile_screens.dart:380` | Page publique avec nom de l'application, marche à suivre et contact |
| **E19** 🟠 | Protection des tiers | Les avis (avec prénom ou pseudo du compte) et la description d'un signalement de lieu sont visibles **avant toute relecture**. `SECURITY.md` ne le dit que pour les contributions | `src/modules/places/service.ts:147-148,177,180`, `routes.ts:62-76,91-104` | Relire avant de publier, ou n'afficher que le type du signalement. Prévenir que le nom sera visible |
| **E20** 🟠 | Mentions légales, licences | Pas de mentions légales. L'offre de base ODbL n'existe pas | Aucun écran correspondant dans `app/` ; `DATA_SOURCES.md` | Écran « Mentions et licences » |

## Limites de cette relecture

- Lecture du code, sauf E1 (essai isolé, avec le même réglage que `app.ts`). La suite de tests n'a pas été relancée.
- E9 vient de la lecture du manifeste et du module `flutter_local_notifications` 22.3.3, pas d'un essai sur téléphone.
- Les réglages et journaux de l'hébergeur ne sont pas connus.
