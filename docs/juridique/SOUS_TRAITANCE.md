# Sous-traitants et transferts (article 28 du RGPD)

> **Brouillon, pas un avis juridique.** Aucun contrat n'est signé et aucun hébergeur n'est choisi.

## Qui reçoit quoi ?

| Service | Rôle probable | Reçoit | État |
|---|---|---|---|
| Hébergeur (À compléter par luca) | Sous-traitant | Toute la base, les secrets et les journaux | Aucun |
| Google Firebase Cloud Messaging | Sous-traitant, selon Google | Identifiant d'installation, heure, texte fixe | **Désactivé** |
| Fournisseur d'IA | Sous-traitant | Message masqué, ville, centres d'intérêt | **Désactivé**. Ne pas activer sans mettre à jour l'AIPD |
| OpenFreeMap, Wikimedia | À qualifier par le juriste | Adresse IP ; zone de carte | Contactés par le téléphone |
| GitHub | Hors données d'utilisateurs | Code et secrets de déploiement | Ne jamais y mettre de données de testeurs |
| Google Play, si utilisé | À qualifier | Compte Google du testeur, installation | Aucun |

## Liste de contrôle de l'hébergeur

**Contrat** ([CNIL, art. 28](https://www.cnil.fr/fr/reglement-europeen-protection-donnees/chapitre4))
- [ ] Objet, durée, nature, finalité, types de données (**santé** écrite noir sur blanc) et personnes concernées.
- [ ] Agit seulement sur instruction écrite ; personnel tenu au secret.
- [ ] Mesures de sécurité décrites.
- [ ] Sous-traitants ultérieurs listés, changements annoncés, opposition possible ([CNIL](https://www.cnil.fr/fr/responsable-de-traitement-et-sous-traitant-6-bonnes-pratiques-pour-respecter-les-donnees)).
- [ ] Aide pour les droits, les violations et l'AIPD.
- [ ] Alerte rapide en cas d'incident, avec un délai écrit.
- [ ] Suppression ou restitution à la fin ; preuves et audits possibles.
- [ ] Version du contrat et date d'acceptation archivées par luca, hors du dépôt.

**Technique**
- [ ] Région, lieux d'accès du support et société mère connus.
- [ ] Sauvegardes : durée, chiffrement, restauration essayée.
- [ ] Journaux : contenu, durée, accès. **Vérifier qu'ils ne gardent pas les jetons des liens** (E1).
- [ ] Clé de chiffrement séparée de la base, avec copie hors ligne. Aujourd'hui la clé est une variable du même hébergeur : le chiffrement protège d'une fuite de la base, **pas d'un accès complet de l'hébergeur au serveur**.
- [ ] Double authentification, droits minimum, comptes nominatifs.

### HDS

La certification est exigée quand des données recueillies lors d'activités de prévention, de diagnostic, de soins ou de suivi social et médico-social sont confiées à un tiers ([art. L1111-8](https://www.legifrance.gouv.fr/codes/article_lc/LEGIARTI000049571347), [CNIL](https://www.cnil.fr/fr/applications-mobiles-en-sante-et-protection-des-donnees-personnelles-les-questions-se-poser)). La personne saisit elle-même, pour elle-même, sans professionnel, ce qui plaidait pour « non requise ». Mais le Conseil d'État a jugé le 15/12/2026 que l'article ne prévoit pas d'exception à la certification ([n° 498542](https://www.conseil-etat.fr/fr/arianeweb/CE/decision/2026-12-15/498542)). **Ne rien mettre en ligne avant la réponse du juriste** (question 2).

**Si elle l'était**, le plan de `docs/DEPLOYMENT.md` ne suffirait pas. La [page HDS de Scaleway](https://www.scaleway.com/en/security-and-compliance/hds/) cite notamment instances, stockage bloc et objet, Dedibox, Elastic Metal, VPC, répartiteur de charge et Kapsule. **Serverless Containers et Serverless SQL Database n'y figurent pas.** La couverture demande aussi un contrat propre. À faire confirmer par l'hébergeur.

## Google, si les notifications sont activées un jour

D'après [Firebase](https://firebase.google.com/support/privacy) : Google agit en général comme sous-traitant ; le service peut traiter les données dans tous ses centres, donc hors UE ; l'identifiant est gardé jusqu'à une demande de suppression, puis retiré sous 180 jours ; Google LLC déclare adhérer au cadre UE–États-Unis.

- [ ] Accepter les [conditions de traitement des données](https://firebase.google.com/terms/data-processing-terms) et en garder une copie.
- [ ] Écrire la base du transfert : cadre UE–États-Unis, ou clauses types. Le Tribunal de l'UE a rejeté un recours contre ce cadre [le 03/09/2025](https://fr.euronews.com/2025/09/03/transferts-de-donnees-ue-etats-unis-la-cour-de-justice-europeenne-rejette-la-plainte-dun-e) (vu dans les résultats de recherche). Suites devant la Cour de justice : **à vérifier**.
- [ ] Mettre à jour politique, registre et AIPD : utiliser cette application peut déjà révéler un handicap.
- [ ] Vérifier que la suppression du compte efface aussi l'identifiant chez Google.

## Google Play : réponses à préparer

| Rubrique | Réponse d'après le code | À confirmer |
|---|---|---|
| Collecte | E-mail, nom, **informations de santé**, messages, planning, contenus, zone d'obstacle signalée | Liste exacte dans la console |
| Partage | Aucun envoi à un tiers par le serveur ; liens envoyés par la personne | Statut de la carte et des photos |
| Chiffré pendant l'envoi | Oui en version de production | Tester la version livrée |
| Suppression possible | Oui dans l'application ; **page web manquante** (E18) | Adresse de la page |
| Applications de santé | Déclaration à remplir dès le test fermé | Catégorie exacte |
