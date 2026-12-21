# Freedom Together — V2, échanges et sorties à deux

Base : PR #7 après correction du lint Dart. Lot en branche dédiée, pas de déploiement.

## Fonctionnalités
- Profil → Freedom Together → Mes amis → Messages et sorties.
- Messages entre deux membres ayant accepté leur relation. Lecture par pages de 30, actualisation manuelle, suppression par l'auteur pour les deux membres. Pas de pièces jointes, pas de lien enrichi, pas de notification push, pas de statut de lecture.
- Clé de soumission UUID par brouillon : la répétition de la même demande n'ajoute pas un doublon. Le texte peut être réessayé après une coupure. Limite bêta : 500 messages et 100 propositions par relation ; les auteurs peuvent retirer leurs messages et propositions terminées/annulées.
- Proposition de sortie : activité, lieu public, date et heure locale saisies par l'auteur. L'autre membre accepte ou refuse explicitement. Annulation disponible ; aucun ajout au planning ni réservation ou validation de l'accessibilité du lieu.
- Signalement d'un message reçu : confirmation du partage de **ce message uniquement** avec la modération. Un modérateur impliqué dans le signalement ne peut le consulter ni le traiter. Aucune consultation générale des conversations.

## Confidentialité
- Autorisation de chaque lecture/écriture en transaction : relation acceptée, appartenance et absence de blocage. Identifiants de compte jamais renvoyés dans les DTO sociaux.
- Chiffrement AES-256-GCM au repos des messages, titres, lieux et extraits signalés. Ce n'est **pas** un chiffrement de bout en bout ; HTTPS et gestion des clés serveur restent nécessaires.
- Retrait d'amitié, blocage ou suppression du profil : cascade des messages et sorties pour les deux membres. Les extraits explicitement signalés sont conservés dans le signalement jusqu'aux règles de conservation à définir. Aucun journal de contenu privé ajouté. Il reste impossible de retirer des captures ou copies déjà faites par un destinataire.
- Export de l'historique encore accessible et des extraits transmis par l'utilisateur. Suppression du compte en cascade.

## Tests
Tests API : autorisation avant acceptation, isolation, clés de soumission, chiffrement en base brute, curseurs, décisions de sortie, planning inchangé, signalements et blocage concurrent. Tests Flutter : répétition après panne, accord de signalement, réponse à une sortie, formulaires et conversations à 320 dp / 200 %. 
Validation complète par GitHub Actions (Flutter et PostgreSQL non disponibles dans l'environnement de reprise). Ni téléphone réel ni TalkBack dans ce lot.

## Limites et prochaine étape
Les sorties partagées sont à deux ; les groupes persistants/multi-membres, la livraison en temps réel, les notifications, l'ajout au planning sur confirmation individuelle et les règles de modération/recours restent à développer. Bêta privée seulement ; ne pas ouvrir les interactions au public avant d'avoir défini la politique de protection des mineurs et les procédures de traitement des abus.
