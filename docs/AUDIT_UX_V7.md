# Audit de l'expérience, vague 7

Version auditée : `9d8fe87` (après la PR #14). Les lignes citées renvoient à cette version, avant correction.

## Méthode

- Application compilée pour le web, en mode essai (données fictives), ouverte avec Playwright et Chromium.
- 112 captures avant, puis les mêmes après correction :
  - 412 × 915 en clair : 42 écrans ;
  - 14 écrans repris en 360 × 640, en sombre, à 200 % de texte, en mode autonomie et en contraste élevé.
- Parcours au clavier (touche Tab) sur l'accueil, le profil et les besoins.
- Lecture du code de chaque écran, à la recherche de ce qui ne se voit pas sur une image : saisie perdue, échec muet, suppression sans question.
- C'est un examen fait par une IA, pas un test avec des personnes.

Gravité :

- **Bloquant** : la personne ne peut pas utiliser une fonction, ou se croit protégée à tort.
- **Majeur** : perte de saisie ou de données, information fausse, ou lecture très difficile.
- **Mineur** : gêne, incohérence, détail visuel.

## Bloquants

| # | Constat | Preuve | Statut |
|---|---|---|---|
| B1 | Clavier et contacteur : l'élément actif est presque invisible (voile à 24 %) sur les cartes, les lignes et les puces. | `design/theme.dart:82` | Corrigé : anneau de 3 px dans toute l'app, jamais après un appui du doigt |
| B2 | Révoquer un QR code ou un lien sans réseau : l'échec n'est pas dit. On peut croire que le partage est coupé. | `pass_screens.dart:80` et `:397`, `share_schedule_screen.dart:169` | Corrigé : « Le QR code fonctionne encore. » / « Le lien fonctionne encore. » |

## Majeurs

| # | Constat | Preuve | Statut |
|---|---|---|---|
| M1 | Quitter un formulaire jette la saisie sans prévenir (besoins, routine, aide, élément du planning, réglages, carte, déplacements). | Ces 7 écrans | Corrigé : « Quitter sans enregistrer ? », seulement si quelque chose a changé |
| M2 | Suppression immédiate, en un appui : routine, aide, échéance, conversation. | `routines_screen.dart:132`, `helpers_screen.dart:196`, `admin_screens.dart:365`, `assistant_screen.dart:261` | Corrigé : confirmation |
| M3 | « Se déconnecter » agit en un appui. | `profile_screens.dart:85` | Corrigé : confirmation (pas en mode essai) |
| M4 | Routine : ouvrir puis annuler le choix de la date de fin efface cette date. | `routines_screen.dart:237` | Corrigé, avec un bouton « Retirer la date de fin » |
| M5 | Copilot : après un échec d'envoi, il faut retaper le message. | `assistant_screen.dart` | Corrigé : « Renvoyer », sans doublon |
| M6 | Titres d'écran en 14 px, plus petits que le texte courant. | `design/theme.dart:91`, toutes les captures | Corrigé : titres 20, boutons 16 |
| M7 | Mode autonomie : boutons icônes, puces et segments restent petits, ou sont rognés dans les filtres. | Captures `autonomie-*` | Corrigé. Les boutons icônes s'arrêtent à 64 dp, pour tenir côte à côte |
| M8 | Le badge « DÉMO » et la provenance sont lus dans le même nœud que le titre du lieu. | `common.dart:110`, arbre sémantique | Corrigé dans l'arbre sémantique |
| M9 | Bienvenue : le retour du téléphone fait quitter le parcours, et les réglages de confort arrivent tard. | `onboarding_screen.dart:39` | Corrigé : le retour va à l'étape précédente, le confort passe en premier, l'étape est annoncée |
| M10 | Boutons muets : envie trop courte, routine sans nom, sortie incomplète, signalement sans arrêt. | `home_screen.dart:293`, `outing_form.dart:213` | Corrigé : le motif est écrit |
| M11 | Lien inconnu : page technique en anglais. | `router.dart`, capture `clair-perdu` | Corrigé : « Page introuvable », retour à l'accueil |
| M12 | Planning : la semaine s'ouvre sur les jours passés, aujourd'hui est plus bas. | `life_screen.dart:40` | Corrigé : elle commence aujourd'hui, « Plus tôt cette semaine » est en dessous |
| M13 | Segments coupés au milieu d'un mot à 360 dp ou à 200 % (« Semaine »). | Captures `petit-planning`, `t200-planning` | Corrigé : puces entières si le texte est grand |
| M14 | Recherche d'arrêt sans résultat : rien ne s'affiche. | `account_screens.dart` | Corrigé : « Aucun arrêt trouvé » |
| M15 | L'inscription fait accepter une politique de confidentialité que l'app ne permet pas de lire. | `auth_screens.dart:371` | **Reporté** : il faut un texte validé juridiquement |
| M16 | L'export copie toutes les données, besoins compris, dans le presse-papiers. D'autres apps peuvent le lire. | `profile_screens.dart:368` | **Reporté** : fichier ou partage, choix à faire par luca |

## Mineurs corrigés

- Accueil : bloc Planner aux couleurs Horizon, carte du mode essai plus courte, « Nancy » n'est plus écrit en dur.
- Pluriels : « 1 conflit détecté » et non « 1 conflit(s) détecté(s) ».
- Profil : une carte par rubrique, moins de lignes flottantes.
- Barre de progression : la partie restante était aussi foncée que la partie faite.
- Effets d'appui qui débordaient des coins arrondis.
- Connexion : le nom de l'app était coupé en deux à 200 %.
- Dossier : « Courrier » était coupé sur les petits écrans.
- Explorer et Nuit : filtres plus légers.
- Freedom Together, mode essai : son propre profil et des doublons apparaissaient dans l'annuaire.

## Mineurs reportés

- Explorer : filtres encore sur deux rangées à 360 dp.
- Longs libellés de champs et longs titres d'écran abrégés à 200 %.
- « (s) » encore présent dans `plan_screens.dart`, `travel_card.dart` et les textes du serveur.
- Titre du plan répété. « Aujourd'hui » et « Résumé de la journée » se recoupent sur l'accueil.
- Planning : les puces d'organisation sortent de l'écran, il faut les faire défiler.
- Ajouter une absence ferme la fiche de l'aide.
- Carte : une information pratique incomplète est ignorée sans le dire.
- Fermer une feuille en la tirant vers le bas peut contourner la question « Quitter sans enregistrer ? ». Non testé.
- Freedom Together : le formulaire de sortie n'a pas encore cette question.
- Noms de modules peu parlants : Freedom Life, Freedom Move, Freedom Admin.

## Tests

`mobile/test/wave7_ux_test.dart` : 29 tests, tous réussis. Ils couvrent les corrections de comportement ci-dessus, sauf la suppression d'une échéance, l'échec de révocation du lien de planning, l'annulation de la date de fin et le signalement sans arrêt : relus dans le code, sans test dédié.

## Non vérifié

- TalkBack et VoiceOver.
- Contacteur réel et clavier physique sur téléphone. L'anneau de focus a été vu dans Chromium et testé en simulation.
- Téléphone réel et émulateur Android : captures faites dans un navigateur.
- Les parcours `integration_test` n'ont pas été relancés. Leurs libellés ont été comparés aux nouveaux textes, sans exécution.
- Aucune personne handicapée n'a essayé cette version.
