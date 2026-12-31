# Analyse d'impact (AIPD) : brouillon de travail

> **Brouillon, pas un avis juridique.** Rédigé à partir du code pour gagner du temps avec un juriste ou l'outil PIA de la CNIL. Rien n'est validé. Les points marqués « À décider » reviennent à luca. Relu sur le code le 26/12/2026, adapté à SEUIL le 30/12/2026 (18 ans et plus, Nancy, sorties seulement ; Together, soins, aides et démarches fermés pendant la bêta). Écarts **E1 à E20** et preuves : [CONFORMITE_CODE.md](juridique/CONFORMITE_CODE.md). Dossier complet : [juridique/README.md](juridique/README.md).
>
> **Une AIPD paraît obligatoire, pas seulement recommandée** : données sensibles et personnes vulnérables, soit deux des neuf critères ([CNIL](https://www.cnil.fr/fr/ce-quil-faut-savoir-sur-lanalyse-dimpact-relative-la-protection-des-donnees-aipd)). À confirmer par le juriste. À finir avant le premier testeur.

## 1. Le traitement

| Sujet | État dans le code |
|---|---|
| Finalité | Aider une personne en fauteuil ou à mobilité réduite à préparer une sortie, à y aller et à rentrer |
| Personnes concernées | Utilisateurs, 18 ans et plus, âge déclaré et non vérifié (E5) ; aidants nommés par l'utilisateur dans son planning ; modérateurs |
| Responsable de traitement | **À décider** (nom, statut, contact) |
| Hébergeur | **À décider.** Aucun serveur en ligne aujourd'hui ; Scaleway Paris préparé |
| Destinataires | La personne ; les personnes à qui elle envoie un lien ; les membres Together pour ce qu'elle y publie ; les modérateurs pour les signalements |
| Transfert hors UE | Aucun par le serveur aujourd'hui. Mais le téléphone contacte directement Wikimedia (photos) et OpenFreeMap (carte), qui voient l'adresse IP : lieu et garanties à vérifier (E15). Notifications push, si luca les active : Google reçoit un identifiant d'appareil et un texte fixe, après un accord séparé ([détail](NOTIFICATIONS_PUSH.md)). L'IA externe est coupée par défaut et demande un accord séparé |

## 2. Données et base légale

| Données | Sensible | Base envisagée | État |
|---|---|---|---|
| Compte (e-mail, prénom ou pseudo) | Non | Contrat | En place |
| Besoins, déplacements, accompagnement, routines du profil, Pass | **Oui, handicap** | Consentement explicite | **En place depuis la vague 5** : séparé, daté, versionné, retirable, exigé par le serveur. Restent à corriger : preuve perdue au retrait (E6), plans non effacés (E7), responsable non nommé (E8) |
| Soins et passages d'aides dans le planning | **Oui** | Consentement explicite | **En place**, même accord. À confirmer par luca |
| Démarches Admin (AAH, PCH, RQTH…) | **Oui, révèlent un handicap** | Consentement explicite | **En place**, même accord. À confirmer par luca |
| Conversations avec le Copilot | Possible | Contrat, ou consentement | **À décider.** Traitement local par défaut. Une partie des réponses est stockée en clair (E2) |
| Together : profil, messages, signalements, sanctions | Possible | Contrat et intérêt légitime (sécurité) | Accord aux règles en place, base à confirmer |
| Identifiant d'appareil pour les notifications push | Possible : l'application s'adresse à des personnes en situation de handicap | Consentement, par appareil | En place, inactif. Contrat Google et transfert à examiner |
| Mois et année de naissance (Together) | Non | Protection des mineurs | En place, âge seulement déclaré |

## 3. Nécessité et proportion

- Aucun diagnostic demandé. Aucun justificatif stocké dans Admin.
- Tout est facultatif : sans accord, l'application fonctionne avec des suggestions moins adaptées.
- Conversations inactives supprimées après 90 jours (réglage par défaut).
- Export, effacement ciblé et suppression du compte disponibles dans l'application.
- Pas encore de durée pour les comptes inactifs, sessions, liens, signalements et sanctions (E11, E12). Propositions : [registre](juridique/REGISTRE_TRAITEMENTS.md#durées-de-conservation).

## 4. Risques

| Risque | Gravité pour la personne | Mesures présentes | Ce qui reste |
|---|---|---|---|
| Accès illégitime à la base | Forte | Chiffrement AES-256-GCM des textes et des besoins, clé hors de la base | **En clair** : moyens de déplacement, type de démarche, catégorie de soin (E3), détail de certaines réponses du Copilot (E2). Coffre à clés, rotation de la clé, journal d'accès |
| Accès au téléphone | Forte | Stockage chiffré du planning et de la carte, notifications neutres sur l'écran verrouillé | Titres des rappels gardés par le module de notifications, sauvegarde Android non désactivée (E9). Verrouillage de l'application (biométrie), non fait |
| Lien de partage transmis à un tiers | Moyenne | Contenu choisi et prévisualisé, durée limitée, révocation | **Le jeton du lien est écrit dans les journaux (E1).** Carte expirée effacée seulement si le lien est rouvert (E11). Rappeler qu'un lien peut être transféré |
| Harcèlement ou mise en danger dans Together | Forte, surtout pour les mineurs | Séparation 15-17 ans et adultes, blocage, signalement, sanctions, réexamen | Deux modérateurs, délai de réponse, vérification de l'âge éventuelle |
| Information d'accessibilité fausse | Forte (blocage sur place, retour impossible) | Source, date et niveau de preuve affichés ; une information non datée reste « Déclaré » ; un obstacle déclaré n'est jamais effacé ; « Inconnu » assumé ; règle d'arrêt immédiat | Relevé de 20 lieux sur place, trois sorties réelles |
| Lien de partage qui révèle un besoin | Forte | Aperçu exact avant envoi, case « ce qui reste à vérifier » décochée au départ | À faire lire par des personnes concernées |
| Hébergement non conforme (HDS) | Forte | Rien n'est en ligne | Question bloquante au juriste ([README, question 2](juridique/README.md)) |
| Perte de données | Moyenne | Exercice de restauration réussi en local | Sauvegardes de l'hébergeur à tester une fois choisi |
| Perte de la clé de chiffrement | Forte (données illisibles) | Contrôle automatique dans l'exercice de restauration | Copie hors ligne de la clé, à faire par luca |

## 5. Avis à recueillir

- [ ] Juriste ou délégué à la protection des données : bases légales, texte de l'accord, hébergement de données de santé.
- [ ] Un seul accord pour besoins, soins et démarches est-il assez précis, ou en faut-il plusieurs ?
- [ ] Quelques personnes concernées : le texte de l'accord est-il compris ?
- [ ] Décision de luca sur l'acceptabilité des risques restants.
