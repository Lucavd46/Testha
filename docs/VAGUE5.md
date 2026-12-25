# Vague 5 : mode essai, accord explicite, brouillons du Copilot, veille

Rien n'est en ligne, aucune dépense, aucun nouveau service externe pour l'application.

## Mode essai sans serveur
- Bouton « Essayer sans compte » sur l'écran de connexion. Absent des versions de production.
- Les réponses viennent de `mobile/assets/demo/snapshot.json`, enregistré depuis la vraie API locale par `tools/demo/capture.mjs`. Lieux `isDemo`, personnes inventées. Les dates sont décalées pour rester actuelles.
- Les actions courantes (favori, planning, messages, vote, démarche, accord) restent en mémoire et disparaissent à la fermeture. Le reste est refusé avec un message clair.
- À régénérer après un changement d'API : `TZ=Europe/Paris node tools/demo/capture.mjs`.

## Accord pour les besoins, les soins et les démarches
- Texte unique côté serveur (`profile/consentText.ts`), daté et versionné : changer la version redemande l'accord.
- Couvre : besoins, moyens de déplacement, accompagnement, routines du profil, Freedom Pass, soins et aides humaines du planning, démarches Freedom Admin. Sans accord, l'API répond 403 `needs_consent_required`.
- Retrait dans Profil puis Consentements : efface ces informations, le Freedom Pass, les soins, les aides, les démarches, les liens de partage (sauf l'abonnement au calendrier, qui ne montre plus que le reste), la copie hors ligne et les rappels programmés sur le téléphone.
- L'extension aux soins et aux démarches est un choix de prudence, réversible, **à confirmer par luca** et à faire relire par un juriste.
- **Ne couvre pas** ce qu'une personne écrit librement : titre d'un rendez-vous ordinaire, conversation avec le Copilot, messages Together.
- Les comptes créés avant doivent donner leur accord avant de modifier leurs besoins.

## Brouillons du Copilot
- « Ma journée » peut préparer : le déplacement d'un élément libre en conflit, l'ajout d'une sortie acceptée, une demi-heure pour une démarche.
- Le formulaire s'ouvre pré-rempli. Rien n'est écrit sans « Enregistrer ».
- Un soin, une aide humaine ou un élément fixe n'est jamais proposé au déplacement. L'application relit l'élément avant d'ouvrir le formulaire.
- Le titre « Temps pour une démarche » reste neutre, car un planning peut être partagé.

## Widget et appui long
- Les trois premiers éléments de « Mes raccourcis » alimentent le widget, les quatre premiers l'appui long sur l'icône.

## Veille des pages officielles
- `cd backend && npm run check:sources` compare la date publiée par l'éditeur à celle que nous avons relue. Une page illisible est « non vérifiée », jamais « inchangée ».
- Workflow `admin-sources.yml` : chaque lundi une fois fusionné dans la branche par défaut. En cas d'écart, l'exécution échoue et GitHub prévient. La correction reste humaine.

## Exploitation, en local
- Essai de charge : `node tools/load/load.mjs [personnes] [secondes]`.
- Restauration : `bash tools/restore/exercise.sh`. Compare chaque table, puis vérifie que les données se lisent avec la bonne clé et pas avec une autre.
- Chiffres dans [TEST_REPORT.md](../TEST_REPORT.md).
