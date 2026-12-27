# Vague 7 : espace de travail de la modération

Complète [VAGUE4_MODERATION.md](VAGUE4_MODERATION.md) : mesures, réexamen, protection des mineurs et conservation n'ont pas changé. Aucune mise en ligne. Ce document n'est pas un avis juridique.

## Écrans
| Écran | Contenu |
|---|---|
| Modération (accueil) | Alerte si une seule personne modère, priorités mineurs, files avec nombre et attente la plus longue, réexamens que je peux traiter, mesures en cours |
| Files | Together en premier, puis réexamens, contributions, lieux, obstacles |
| Dossier | Motif, message transmis, qui s'en occupe, autres signalements ouverts sur la même personne, mesures déjà prises |
| Décisions | Mesures, classements, réexamens et levées depuis un an ; six filtres ; pages de 20 |
| Levée | Motif obligatoire, lu par la personne |

L'entrée est masquée sans le rôle `MODERATOR`. Le serveur répond 403 à toute autre personne.

## Règles
- **Une personne décide toujours.** Aucune mesure ni levée n'est automatique.
- **Conflit d'intérêts.** Ni la personne signalée ni l'auteur du signalement ne peut ouvrir le dossier, décider, réexaminer ou lever la mesure.
- **Prise en charge.** Elle dure 30 minutes et ne se prolonge pas. Elle tombe aussi si son auteur la libère, perd son rôle ou supprime son compte. Pendant ce temps, une autre personne ne peut pas décider. « Décider » prend en charge automatiquement.
- **Levée anticipée.** Possible pour une écriture suspendue, un accès suspendu ou une exclusion en cours. Impossible si un réexamen attend : il faut y répondre. L'auteur de la mesure peut la lever lui-même.
- **Une exclusion levée** permet de recréer un profil. L'ancien contenu n'est pas récupérable.

## Données
- L'auteur d'une décision est « vous » ou « une autre personne de la modération » : ni nom, ni e-mail, ni identifiant.
- L'auteur d'un signalement n'est jamais montré.
- Le message transmis disparaît du dossier après la décision. Il reste en base 183 jours, comme avant.
- Le motif de levée est chiffré et figure dans l'export de la personne. Les notes internes des signalements Together sont maintenant chiffrées ; les anciennes, en clair, restent lisibles et ne sont pas converties.
- Toutes les réponses de modération portent `Cache-Control: no-store`.
- Migration additive `20261226090000_wave7_moderation` : quatre colonnes facultatives, vidées de l'identité si le compte modérateur est supprimé.

## Limites connues
- Les réexamens et les files de lieux n'ont pas de prise en charge. Deux personnes peuvent les ouvrir ensemble ; une seule décision est enregistrée.
- « Mineur concerné » ne dit pas si c'est l'auteur du signalement ou la personne signalée.
- La personne découvre la levée en ouvrant Together : ni e-mail ni notification.
- Si l'auteur du signalement supprime son compte, le signalement disparaît avec lui. La mesure reste, sans pseudo si le profil n'existe plus.
- Mesures et notes internes n'ont pas de durée de conservation propre : elles suivent le compte.
- Chaque file montre 100 éléments au plus ; les compteurs, eux, sont complets.

## Tests
- API : `backend/tests/w7.moderation.test.ts` (droits, conflits d'intérêts, concurrence, minimisation, pages, levée).
- Application : `mobile/test/wave7_moderation_test.dart` (parcours, noms uniques, focus, contraste, 48 dp, 320 dp à 200 %).
- Émulateur Android 14, vraie API : `moderation_workspace_test.dart` (suite `together`).
- **Non testé** : TalkBack, contacteur ou téléphone réel  ; volumes importants ; usage par une vraie équipe.
