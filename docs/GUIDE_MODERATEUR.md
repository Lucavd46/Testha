# Guide de formation : modérer UNLIMITED

Pour toute personne qui reçoit le rôle de modération. Comptez une première lecture, puis les exemples et le quiz à deux.

> Ce guide décrit l'application et une façon de travailler proposée. **Aucun point juridique n'y est validé.** Les questions de droit (signalement aux autorités, conservation, mineurs) sont à faire relire par une personne compétente avant l'ouverture. Tous les exemples sont fictifs.

## 1. Votre rôle

Vous lisez ce qui a été signalé, vous décidez, vous expliquez. **Une personne décide toujours : l'application ne sanctionne jamais seule.**

Vous n'êtes ni la police, ni un service d'urgence, ni un soignant, ni un médiateur entre deux personnes.

Trois repères :
1. **Protéger d'abord.** Une personne en danger passe avant le reste de la file.
2. **Juger des faits, pas une personne.** Ce qui est écrit compte ; ce qu'on suppose ne compte pas.
3. **La mesure la plus légère qui suffit.** On peut toujours aller plus loin ensuite. L'inverse est difficile.

Vous voyez le motif du signalement, le message transmis volontairement et les mesures déjà prises. Vous ne voyez pas les conversations, les besoins, le planning ni le nom de l'auteur du signalement. Ne les demandez pas.

## 2. Avant de commencer

- Votre compte doit porter le rôle de modération. Il est attribué par l'administration du serveur (`npm run set-role`), jamais dans l'application.
- Utilisez un mot de passe unique. Verrouillez votre téléphone. Personne d'autre ne regarde votre écran.
- **Il faut au moins deux personnes.** En production, les échanges entre membres restent fermés tant qu'il n'y a pas deux comptes de modération **et** que l'ouverture n'est pas activée sur le serveur (`TOGETHER_ENABLED=true`). Si une personne perd son rôle et qu'il n'en reste qu'une, tout se referme aussitôt.

## 3. Prise en main, écran par écran

### Accueil « Modération » (Profil, puis Modération)
- « **Il faut une deuxième personne** » : vous êtes seul·e à modérer. Prévenez l'administration.
- « **Together est fermé aux membres** » : les échanges sont fermés. Les dossiers déjà reçus restent à traiter.
- « **À traiter d'abord** » : au moins un signalement concerne un mineur. Commencez ici.
- Chaque ligne montre le nombre de dossiers et l'attente la plus longue.

### « Signalements de membres »
1. Appuyez sur « Ouvrir le dossier ».
2. Lisez le motif, le message transmis, les autres signalements ouverts et les mesures déjà prises.
3. Appuyez sur « **Prendre en charge** ». Personne d'autre ne peut décider pendant 30 minutes. L'auteur du signalement voit « En cours », sans savoir qui vous êtes.
4. Appuyez sur « **Décider** », choisissez, expliquez, puis « Enregistrer la décision ».
5. Vous arrêtez avant la fin ? Appuyez sur « **Libérer** ».

La prise en charge ne se prolonge pas. Après 30 minutes, le dossier redevient libre.

### « Réexamens »
Une personne conteste une mesure. Vous lisez sa demande, puis vous choisissez « Maintenir la mesure » ou « Annuler la mesure ». La réponse écrite est obligatoire. Vous ne pouvez pas réexaminer votre propre décision s'il existe une autre personne pour le faire.

### « Mesures en cours » et « Historique des décisions »
Vous pouvez arrêter une mesure avant la fin avec « Lever la mesure ». Le motif est obligatoire et la personne le lit. Si un réexamen attend, répondez d'abord au réexamen.

### « Textes à relire »
Les commentaires d'avis et les précisions des signalements de lieux ne sont visibles des autres **qu'après votre relecture**. La note et le type de problème, eux, sont visibles tout de suite : ils servent aux trajets et aux plans.

- « **Publier** » : tout le monde pourra lire ce texte sur la fiche du lieu.
- « **Refuser** » : l'auteur lit votre motif. Sa note ou son signalement reste.
- Un signalement de lieu refusé peut être contesté une fois. Il revient avec la mention « Refus contesté ». **Une autre personne** que celle qui l'a refusé le relit et choisit « Maintenir le refus » ou « Remettre en ligne ».
- Si l'auteur modifie son texte pendant votre lecture, votre décision est refusée. Relisez la nouvelle version.

On publie un avis négatif, s'il décrit un fait. On refuse un texte qui nomme ou décrit une personne, donne un numéro ou une adresse privée, parle de la santé de quelqu'un, insulte, ou fait de la publicité. **On ne réécrit jamais le texte à la place de l'auteur.**

**Textes déjà présents.** Choix fait pour les données existantes : tous les commentaires et toutes les précisions écrits avant cette version passent « en attente de relecture ». Ils sont cachés aux autres jusqu'à votre décision, y compris les textes de démonstration. Rien n'est effacé. Prévoyez du temps pour cette première file.

### « Contributions », « Signalements de lieux », « Obstacles »
Vous vérifiez une information sur un lieu ou un trajet, pas une personne. En cas de doute, refusez ou laissez en attente plutôt que d'annoncer un accès qui n'existe peut-être pas. Une rampe annoncée à tort peut bloquer quelqu'un sur place.

## 4. Conflits d'intérêts

L'application vous empêche de traiter :
- un dossier qui vous vise ou que vous avez envoyé ;
- votre propre contribution, votre avis ou votre signalement de lieu ;
- le réexamen de votre décision, s'il existe une autre personne.

Elle **ne sait pas** que vous connaissez quelqu'un. Laissez le dossier à l'autre personne si l'un des deux est un proche, un collègue, une personne que vous aidez, un membre d'un de vos groupes, ou quelqu'un avec qui vous êtes en conflit. Dites simplement : « Je ne peux pas traiter ce dossier. » Vous n'avez pas à expliquer pourquoi.

## 5. L'échelle des mesures

| Mesure | Effet | Quand y penser |
|---|---|---|
| Aucune mesure | Dossier classé, la personne signalée n'est pas prévenue | Rien de contraire aux règles, ou désaccord ordinaire |
| Avertissement | Rien n'est bloqué | Premier écart, sans danger |
| Suspendre l'écriture (1, 7, 30 ou 90 jours) | Peut lire et répondre aux sorties, pas écrire ni inviter | Messages ou invitations qui insistent, répétition |
| Suspendre l'accès (1, 7, 30 ou 90 jours) | Together est fermé, le profil est masqué | Menaces, haine, risque pour les autres, doute sérieux à éclaircir |
| Exclure | Profil, messages et groupes organisés supprimés, **sans retour possible** | Fait grave et clair |

- Le reste d'UNLIMITED (planning, plans, démarches) n'est jamais touché.
- En cas de doute entre suspendre et exclure, **suspendez**, puis demandez l'avis de l'autre personne.
- Plusieurs signalements ne prouvent rien à eux seuls : des personnes peuvent se concerter.

### Écrire l'explication
Elle est obligatoire pour toute mesure (10 caractères au moins). La personne la lira. Dites le fait, la règle, puis la suite.

- ✅ « Plusieurs messages envoyés après un refus clair. Les règles demandent d'accepter un refus. Vous pourrez écrire à nouveau dans 7 jours. »
- ❌ « Lina s'est plainte de vous. » On ne dit jamais qui a signalé, ni ce qui permet de le deviner.
- ❌ « Votre comportement est inquiétant vu votre état. » On ne parle jamais de santé ni de handicap.

La note interne est lue par la modération. La personne pourrait demander à accéder à ses données : n'écrivez que des faits.

## 6. Exemples corrigés

Tout est inventé. Cachez la réponse et décidez d'abord.

**A. Le refus ignoré.** Motif : harcèlement. Message : « Pourquoi tu ne réponds pas ? Réponds. » Un avertissement il y a deux mois pour la même chose.
→ *Suspendre l'écriture, 7 jours.* L'avertissement n'a pas suffi. L'exclusion serait trop forte.

**B. Le désaccord.** Motif : autre. Message : « Je trouve ton idée de sortie nulle. » Aucun passé.
→ *Aucune mesure.* C'est sec, mais ce n'est pas interdit. L'auteur du signalement peut bloquer la personne.

**C. L'insulte liée au handicap.** Motif : harcèlement. Le message se moque du handicap d'un membre et le menace. Aucun passé.
→ *Suspendre l'accès, 30 jours au moins,* et avis de l'autre personne sur une exclusion. L'absence de passé n'excuse pas une menace. Voir aussi « danger », partie 8.

**D. Le pseudo.** Motif : pseudo inapproprié. Le pseudo contient un numéro de téléphone.
→ *Avertissement,* en expliquant quoi changer : « Votre pseudo montre un numéro. Choisissez-en un autre, pour votre sécurité. »

**E. Le signalement sans message.** Motif : spam. Aucun message transmis, aucun passé.
→ *Aucune mesure.* On ne sanctionne pas sans fait. Regardez si d'autres signalements décrivent la même chose.

**F. Vous connaissez la personne.** Le pseudo signalé est celui de votre voisin.
→ *Ne décidez pas.* Libérez le dossier et laissez-le à l'autre personne.

**G. L'avis sur un musée.** « Ascenseur en panne, et l'agent Marc D. a été désagréable. »
→ *Refuser,* motif : « Votre texte nomme une personne. Vous pouvez l'écrire sans son nom. » Le signalement d'ascenseur reste visible.

**H. L'avis sévère.** « Pente trop raide, je n'ai pas pu entrer. »
→ *Publier.* C'est un fait utile, même négatif.

**I. Le réexamen.** « Ce n'était pas du harcèlement, je répondais à une question. » Le message signalé, relu, est bien une réponse polie.
→ *Annuler la mesure* et le dire simplement. Reconnaître une erreur fait partie du travail.

## 7. Mineurs

- Together est ouvert à partir de 15 ans. L'âge est **déclaré, pas vérifié**.
- Les 15-17 ans et les adultes ne peuvent ni entrer en contact, ni partager un groupe. Les 15-17 ans n'apparaissent pas dans l'annuaire.
- Un dossier « Priorité : concerne un mineur » passe avant tous les autres. L'écran ne dit pas si le mineur est l'auteur du signalement ou la personne signalée.
- Un adulte semble se faire passer pour un mineur, ou cherche à en contacter un : suspendez l'accès, prévenez l'autre personne de la modération et l'administration tout de suite.
- N'écrivez jamais vous-même à un mineur. Ne lui demandez ni photo, ni document, ni rendez-vous.
- Si un contenu sexuel concerne un mineur : **ne le copiez pas, ne le transférez pas, ne faites pas de capture.** Prévenez l'administration, qui suit la procédure à faire valider avant l'ouverture.

## 8. Urgence et danger

L'application n'est pas surveillée en permanence et la modération ne remplace pas les secours.

**Une personne semble en danger maintenant** (suicide, violence en cours, menace précise) :
1. Appelez les secours : **112**, ou **114** par SMS pour les personnes sourdes, malentendantes ou qui ne peuvent pas parler.
2. Prévenez l'administration et l'autre personne de la modération.
3. Ensuite seulement, traitez le dossier.
4. Notez l'heure et ce que vous avez fait, sans copier le message ailleurs.

Numéros français utiles, **à revérifier avant l'ouverture puis régulièrement** : 3114 (prévention du suicide), 119 (enfance en danger), 3018 (violences numériques), 3919 (violences faites aux femmes), 3977 (maltraitance des personnes âgées ou handicapées).

Qui prévenir chez nous, à compléter avant l'ouverture :

| Rôle | Nom | Comment le joindre | Horaires |
|---|---|---|---|
| Administration du serveur | | | |
| Deuxième personne de la modération | | | |
| Remplacement | | | |

## 9. Ce qu'il ne faut jamais faire

- Décider seul·e d'un dossier où vous connaissez quelqu'un.
- Révéler ou laisser deviner qui a signalé, y compris à un proche.
- Contacter en privé une personne signalée ou l'auteur d'un signalement.
- Copier, photographier ou transmettre un message par messagerie, e-mail ou outil d'intelligence artificielle.
- Demander à quelqu'un de prouver son handicap, sa santé ou ses besoins.
- Donner un avis médical ou juridique.
- Sanctionner pour une opinion, un style, une faute d'orthographe ou un nombre de signalements.
- Menacer d'une mesure pour obtenir quelque chose.
- Prêter votre compte ou laisser une session ouverte.
- Traiter des dossiers quand vous êtes trop fatigué·e ou trop touché·e. Libérez, faites une pause.

## 10. Travailler à deux

- **Chaque jour d'ouverture** : une personne ouvre l'accueil et vérifie « À traiter d'abord ». Convenez d'un horaire et d'un remplacement.
- **Avant une exclusion** : l'autre personne donne son avis. L'application ne l'exige pas, c'est une règle d'équipe.
- **Réexamen** : la personne qui a décidé n'essaie pas d'influencer l'autre. L'écran montre déjà les faits.
- **Chaque semaine** : relisez ensemble cinq décisions de l'historique. Auriez-vous pris la même mesure ?
- **Absence** : si une personne part pour de bon, l'administration retire son rôle tout de suite. S'il ne reste qu'une personne, Together se referme en production.
- **Ce que voit l'auteur d'un signalement** : « Reçu », « En cours », « Traité ». Rien sur la mesure ni sur l'autre personne. N'en dites pas plus.
- Lire des messages violents fatigue. Parlez-en à deux, sans citer les personnes.

## 11. Quiz final

Répondez sans regarder, puis comparez à deux.

1. L'application peut-elle suspendre quelqu'un toute seule ?
2. Combien de temps dure une prise en charge ? Peut-on la prolonger ?
3. Votre cousine est signalée. Que faites-vous ?
4. Trois personnes signalent le même membre, sans message transmis. Sanction ?
5. Vous hésitez entre suspendre l'accès et exclure. Que choisissez-vous, et pourquoi ?
6. Peut-on écrire « Sam nous a prévenus » dans l'explication ?
7. L'auteur d'un signalement vous demande quelle mesure a été prise. Que répondez-vous ?
8. Un message laisse penser qu'une personne veut mourir ce soir. Quelle est la première action ?
9. Un avis négatif décrit une porte trop étroite. Publier ou refuser ?
10. Vous refusez le commentaire d'un avis. La note disparaît-elle ?
11. Pouvez-vous envoyer le message signalé à un ami avocat pour avis ?
12. Vous étiez l'auteur de la mesure et une autre personne modère. Pouvez-vous répondre au réexamen ?

<details><summary>Réponses</summary>

1. Non, jamais. Une personne décide.
2. 30 minutes, sans prolongation. On peut la reprendre ensuite si le dossier est libre.
3. Vous laissez le dossier à l'autre personne.
4. Non. Le nombre ne remplace pas un fait.
5. Suspendre l'accès : une exclusion efface le contenu sans retour possible.
6. Non. On ne dit jamais qui a signalé.
7. Que le signalement est traité et que la suite reste confidentielle, pour protéger tout le monde.
8. Appeler le 112 (ou le 114 par SMS).
9. Publier.
10. Non, elle reste visible.
11. Non. Rien ne sort de l'application. Passez par l'administration.
12. Non, l'autre personne doit le faire.

</details>

Une erreur aux questions 3, 6, 8, 11 ou 12 : relisez la partie concernée avant de traiter un vrai dossier.

| Personne formée | Date | Quiz relu avec | Prête à commencer |
|---|---|---|---|
| | | | |
| | | | |
