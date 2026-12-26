# Registre des traitements (article 30 du RGPD)

> **Brouillon, pas un avis juridique.** Même un petit projet doit inscrire les traitements de données sensibles ou non occasionnels ([CNIL](https://www.cnil.fr/fr/RGPD-le-registre-des-activites-de-traitement)). État au 26/12/2026 : **aucune donnée réelle, aucun serveur en ligne**.

| Responsable | À compléter |
|---|---|
| Nom et statut | À compléter par luca |
| Adresse et contact « données » | À compléter par luca |
| Délégué à la protection des données | À compléter par luca (question 1) |
| Hébergeur | À compléter par luca. Scaleway Paris est préparé, pas choisi |

**Sécurité commune** : chiffrement des textes sensibles, connexion chiffrée exigée en production (`backend/src/config.ts:47-59`), isolement par compte, sessions révocables. Écarts connus : [CONFORMITE_CODE.md](CONFORMITE_CODE.md).

## Fiches

« Hébergeur » est destinataire partout. Les bases légales sont des **propositions**.

| N° | Finalité | Personnes | Données | Base proposée | Destinataires |
|---|---|---|---|---|---|
| 1 | Gérer le compte et la connexion | Utilisateurs | E-mail, prénom ou pseudo, mot de passe haché, type d'appareil, dates de session | Contrat | Aucun autre |
| 2 | Adapter l'application | Utilisateurs | **Santé** : besoins, déplacement, accompagnement, routines, temps de préparation. Aussi : ville, arrêt habituel, centres d'intérêt | Consentement explicite (art. 9) ; contrat pour ville et intérêts | Aucun autre |
| 3 | Planning, soins et aides | Utilisateurs ; **aides nommées par eux** | Rendez-vous, lieux, notes ; **santé** : soins, soins prescrits ; aides : nom, téléphone, horaires, absences | Contrat ; consentement explicite pour soins et aides | Personnes ayant reçu un lien |
| 4 | Préparer des sorties | Utilisateurs | Envies, plans, trajets, comparaison des besoins avec un lieu | Contrat ; consentement explicite pour les besoins | Aucun autre |
| 5 | Freedom Pass et partages | Utilisateurs | Carte rédigée par la personne, copie figée, compteur et date de consultation | Consentement explicite | Toute personne ayant le lien |
| 6 | Suivre les démarches | Utilisateurs | **Santé** : type (MDPH, AAH, PCH, RQTH, CMI), organisme, numéro, dates, notes. Aucun document | Consentement explicite | Aucun autre |
| 7 | Copilot | Utilisateurs | Messages, contexte, mémoire demandée, réglages, nombre d'appels | Contrat ; statut du texte libre à trancher (question 4) | Aucun en mode local. IA externe : non prévue en bêta |
| 8 | Together | Membres, 15 ans et plus | Pseudo, intérêts, contacts, messages, groupes, sorties, votes, trajets, informations partagées. Mineur : dates permettant de déduire le mois de naissance | Contrat | Membres concernés |
| 9 | Modération | Auteurs et personnes signalées, modérateurs | Motif, extrait choisi, décision, sanction, réexamen, note interne | Intérêt légitime et obligations DSA | Modérateurs |
| 10 | Avis et informations sur les lieux | Contributeurs | Note, commentaire, signalement, obstacle et sa position, contribution | Contrat | Utilisateurs : l'avis porte le prénom ou pseudo |
| 11 | Notifications push (**inactif**) | Volontaires | Identifiant d'installation, heure, texte fixe | Consentement, par appareil | Google |
| 12 | Journaux techniques | Utilisateurs, visiteurs de liens | Heure, adresse de la page, résultat. Adresse IP en mémoire pour limiter les abus. Jeton de lien : écart E1 | Intérêt légitime (sécurité) | Aucun autre |
| 13 | Demandes et incidents | Demandeurs | Identité utile, échanges, décision | Obligation légale | CNIL si nécessaire |
| 14 | Lieux et événements importés | Contacts publiés | Téléphone, e-mail et site de lieux ou organisateurs, artistes cités, auteurs de photos | Intérêt légitime | Utilisateurs |

**Contacts directs depuis le téléphone**, sans passer par le serveur : OpenFreeMap (carte) et Wikimedia (photos) voient l'adresse IP.

**Transferts hors UE** : Wikimedia (photos) et OpenFreeMap (carte), lieux et statut à vérifier ; Google si les push sont activées ([SOUS_TRAITANCE.md](SOUS_TRAITANCE.md)).

## Durées de conservation

| Données | Dans le code aujourd'hui | Proposition à valider |
|---|---|---|
| Compte et contenus | Jusqu'à suppression par la personne | Fin de bêta + 30 jours ; rappel puis suppression après 12 mois d'inactivité |
| Conversations Copilot | 90 jours sans activité | Garder |
| Sessions | Valables 30 jours, lignes jamais purgées | Effacer 30 jours après expiration |
| Carte partagée expirée | Copie effacée seulement si le lien est rouvert | Effacer chaque jour |
| Liens de planning et de calendrier | Ligne gardée jusqu'à suppression du compte | Effacer 30 jours après la fin |
| Extrait signalé | 183 jours après décision | Garder |
| Signalement et sanction | Jusqu'à suppression du compte | À fixer avec le juriste |
| Obstacle expiré | Masqué, pas effacé | Effacer 30 jours après la fin |
| Accords et retraits | Preuve perdue au retrait (E6) | À fixer avec le juriste |
| Journaux | Dépend de l'hébergeur | Durée courte, à fixer |
| Sauvegardes | 7 jours prévus, selon `docs/DEPLOYMENT.md` | Le dire : une donnée supprimée peut y rester ce temps |
