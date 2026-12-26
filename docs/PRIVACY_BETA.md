# Confidentialité : vérifications avant la bêta privée

Ce document n'est pas un avis juridique. Il liste ce qui a été vérifié et ce qui reste à faire avant d'inviter des testeurs.

## Constats

1. **Les besoins d'accessibilité sont des données de santé.** Selon la CNIL, une donnée de santé « comprend toute information concernant une maladie, un handicap, ou un risque de maladie » ([CNIL, parasport](https://www.cnil.fr/fr/parasport-collecte-de-donnees-situation-de-handicap)). UNLIMITED stocke des besoins d'accessibilité, un mode de déplacement (ex. fauteuil électrique), un accompagnement et des routines : catégorie particulière (RGPD art. 9).
2. **Base légale : consentement explicite.** Pour une application hors parcours de soins, « l'accord exprès de la personne doit être recueilli », et pas via une case d'acceptation des CGU ([CNIL, applications mobiles en santé](https://cnil.fr/fr/applications-mobiles-en-sante-et-protection-des-donnees-personnelles-les-questions-se-poser)). Depuis la vague 5, l'app recueille un consentement distinct et explicite pour les besoins d'accessibilité, au moment où ils sont saisis, retirable. Il couvre aussi les soins et aides du planning et les démarches Freedom Admin.
3. **Hébergement HDS : a priori non requis** pour la bêta. Il est obligatoire si les données sont recueillies « à l'occasion d'activités de prévention, de diagnostic, de soins ou de suivi social et médico-social » et confiées à un tiers (même page CNIL). UNLIMITED est une application d'autonomie grand public, sans professionnel de santé ni établissement médico-social. À faire confirmer par un juriste, surtout si un partenariat avec un établissement ou une MDPH est envisagé (Scaleway propose des offres certifiées HDS si besoin).
4. **AIPD recommandée** : données de santé de personnes potentiellement vulnérables. Une analyse d'impact courte (outil PIA de la CNIL) avant d'ouvrir la bêta est la pratique attendue.

## Mesures déjà en place (vérifiées par tests)

- Chiffrement applicatif AES-256-GCM des données sensibles (profil, planning, plans, conversations) : l'hébergeur ne voit pas le texte clair en base.
- Connexion base chiffrée obligatoire en production (`sslmode=require`), HTTPS uniquement (HTTP refusé par l'hébergeur et par l'app).
- IA en mode local uniquement sur la bêta (`AI_PROVIDER=local`) : aucune donnée envoyée à un fournisseur d'IA.
- Inscription sur code d'invitation : pas d'ouverture au public. Codes personnels possibles (voir plus bas).
- Information « Vos données » lue avant l'inscription, version enregistrée. Texte provisoire, non relu par un juriste.
- Âge minimal déclaré à l'inscription (`BETA_MIN_AGE`, 15 par défaut). L'âge lui-même n'est ni demandé ni gardé. Together garde sa propre règle de 15 ans.
- Historique des accords : donné ou retiré, version, date.
- Export RGPD, effacement des données sensibles, suppression du compte en cascade.
- Données hébergées en France (Scaleway Paris), société européenne : pas de transfert hors UE, sauf si les notifications push sont activées.

## Procédures de la bêta

À lancer dans `backend/`, avec la configuration du serveur visé. Un code n'est affiché qu'une fois : seule son empreinte est en base.

**Inviter**

- Créer : `npm run invite -- creer --usages 1 --jours 14 --etiquette "groupe A"`. L'étiquette ne doit contenir ni nom ni e-mail.
- Lister : `npm run invite -- lister`. Révoquer : `npm run invite -- revoquer <identifiant>`.
- Un code est exigé si `BETA_INVITE_CODE` est défini ou si `BETA_INVITE_ONLY=true`.

**Mot de passe oublié**

1. La personne demande un code à celle qui l'a invitée. L'application n'envoie aucun e-mail.
2. S'assurer que c'est bien elle, par un moyen déjà connu (rappeler son numéro habituel, par exemple). Un code donné à la mauvaise personne ouvre le compte.
3. `npm run reset-code -- <email>`, puis transmettre le code. Il vaut 30 minutes, une seule fois, et cinq erreurs l'annulent.
4. Toutes les sessions sont coupées après le changement.

Limite connue : quelqu'un qui connaît l'e-mail peut épuiser les essais et annuler un code. Il suffit d'en créer un autre.

**Retours de bêta**

Texte chiffré. Version de l'application et version d'Android : montrées, décochées par défaut. L'équipe (rôle `MODERATOR`) lit et change l'état sans voir l'auteur ; un texte peut quand même contenir un indice.

## Durées appliquées par le code (à confirmer par le juriste)

| Donnée | Durée |
|---|---|
| Sessions, liens de partage et invitations terminés | 30 jours |
| Code de réinitialisation | utilisable 30 minutes, effacé après un jour |
| Retour de bêta | 90 jours après traitement, un an au plus après l'envoi |
| Historique des accords | durée du compte |

## Sauvegardes

L'exercice `tools/restore/exercise.sh` sauvegarde, restaure dans une base neuve, compare et vérifie le déchiffrement. Il ne marche que sur une base locale.

**Restaurer une sauvegarde fait revenir ce qui a été effacé depuis** : comptes supprimés, accords retirés, sessions coupées. Après une restauration réelle : refaire ces suppressions, couper toutes les sessions et le noter ([DROITS_ET_VIOLATIONS.md](juridique/DROITS_ET_VIOLATIONS.md)). Le code ne garde pas de liste des suppressions à refaire : à organiser avant la bêta.

## À faire avant d'inviter des testeurs (décisions de luca)

- [x] Consentement explicite et distinct pour les besoins d'accessibilité (vague 5). Texte à faire relire.
- [ ] Confirmer que l'accord couvre aussi les soins du planning et les démarches Freedom Admin (fait par prudence, réversible).
- [ ] Politique de confidentialité de la bêta : compléter responsable de traitement, contact, hébergeur, transferts et durée après la bêta, puis faire relire. L'application les affiche « à compléter ».
- [ ] Choisir l'âge minimal (15 ou 18 ans) : `BETA_MIN_AGE`.
- [ ] Compléter les mentions légales (écran « Mentions et licences »).
- [ ] Accepter l'avenant de traitement des données (DPA) de Scaleway.
- [ ] AIPD courte (outil PIA CNIL), à partir du brouillon [AIPD_BROUILLON.md](AIPD_BROUILLON.md).
- [ ] Liste des testeurs invités et information préalable (bêta, données réelles, possibilité de supprimer le compte).
- [ ] Si les notifications push sont activées : accepter les conditions de traitement des données de Firebase et le dire dans la politique de confidentialité ([NOTIFICATIONS_PUSH.md](NOTIFICATIONS_PUSH.md)).
- [ ] Sauvegarde hors ligne de `FIELD_ENCRYPTION_KEY`.
- [ ] Together : relire les règles de la communauté et l'âge minimum de 15 ans, désigner au moins deux modérateurs, et couvrir les mineurs dans l'AIPD (âge déclaré, dates conservées).
