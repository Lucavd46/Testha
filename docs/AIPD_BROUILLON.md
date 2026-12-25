# Analyse d'impact (AIPD) : brouillon de travail

> **Brouillon, pas un avis juridique.** Rédigé à partir du code pour gagner du temps avec un juriste ou l'outil PIA de la CNIL. Rien n'est validé. Les points marqués « À décider » reviennent à luca.

## 1. Le traitement

| Sujet | État dans le code |
|---|---|
| Finalité | Aider une personne en situation de handicap à trouver des lieux, préparer ses sorties, organiser son planning et ses démarches |
| Personnes concernées | Utilisateurs de 15 ans ou plus pour Together ; aidants nommés par l'utilisateur dans son planning |
| Responsable de traitement | **À décider** (nom, statut, contact) |
| Hébergeur | **À décider.** Aucun serveur en ligne aujourd'hui ; Scaleway Paris préparé |
| Destinataires | La personne ; les personnes à qui elle envoie un lien ; les membres Together pour ce qu'elle y publie ; les modérateurs pour les signalements |
| Transfert hors UE | Aucun aujourd'hui. Notifications push, si luca les active : Google reçoit un identifiant d'appareil et un texte fixe, après un accord séparé ([détail](NOTIFICATIONS_PUSH.md)). L'IA externe est coupée par défaut et demande un accord séparé |

## 2. Données et base légale

| Données | Sensible | Base envisagée | État |
|---|---|---|---|
| Compte (e-mail, prénom ou pseudo) | Non | Contrat | En place |
| Besoins, déplacements, accompagnement, routines du profil, Freedom Pass | **Oui, handicap** | Consentement explicite | **En place depuis la vague 5** : séparé, daté, versionné, retirable, exigé par le serveur |
| Soins et passages d'aides dans le planning | **Oui** | Consentement explicite | **En place**, même accord. À confirmer par luca |
| Démarches Freedom Admin (AAH, PCH, RQTH…) | **Oui, révèlent un handicap** | Consentement explicite | **En place**, même accord. À confirmer par luca |
| Conversations avec le Copilot | Possible | Contrat, ou consentement | **À décider.** Traitement local par défaut |
| Together : profil, messages, signalements, sanctions | Possible | Contrat et intérêt légitime (sécurité) | Accord aux règles en place, base à confirmer |
| Identifiant d'appareil pour les notifications push | Possible : l'application s'adresse à des personnes en situation de handicap | Consentement, par appareil | En place, inactif. Contrat Google et transfert à examiner |
| Mois et année de naissance (Together) | Non | Protection des mineurs | En place, âge seulement déclaré |

## 3. Nécessité et proportion

- Aucun diagnostic demandé. Aucun justificatif stocké dans Freedom Admin.
- Tout est facultatif : sans accord, l'application fonctionne avec des suggestions moins adaptées.
- Conversations inactives supprimées après 90 jours (réglage par défaut).
- Export, effacement ciblé et suppression du compte disponibles dans l'application.

## 4. Risques

| Risque | Gravité pour la personne | Mesures présentes | Ce qui reste |
|---|---|---|---|
| Accès illégitime à la base | Forte | Chiffrement AES-256-GCM des champs sensibles, clé hors de la base | Coffre à clés, rotation de la clé, journal d'accès |
| Accès au téléphone | Forte | Stockage chiffré, notifications neutres sur l'écran verrouillé | Verrouillage de l'application (biométrie), non fait |
| Lien de partage transmis à un tiers | Moyenne | Contenu choisi et prévisualisé, durée limitée, révocation | Rappeler qu'un lien peut être transféré |
| Harcèlement ou mise en danger dans Together | Forte, surtout pour les mineurs | Séparation 15-17 ans et adultes, blocage, signalement, sanctions, réexamen | Deux modérateurs, délai de réponse, vérification de l'âge éventuelle |
| Information d'accessibilité fausse | Forte (blocage sur place) | Source et statut affichés, « Inconnu » assumé | Vérifications de terrain |
| Perte de données | Moyenne | Exercice de restauration réussi en local | Sauvegardes de l'hébergeur à tester une fois choisi |
| Perte de la clé de chiffrement | Forte (données illisibles) | Contrôle automatique dans l'exercice de restauration | Copie hors ligne de la clé, à faire par luca |

## 5. Avis à recueillir

- [ ] Juriste ou délégué à la protection des données : bases légales, texte de l'accord, hébergement de données de santé.
- [ ] Un seul accord pour besoins, soins et démarches est-il assez précis, ou en faut-il plusieurs ?
- [ ] Quelques personnes concernées : le texte de l'accord est-il compris ?
- [ ] Décision de luca sur l'acceptabilité des risques restants.
