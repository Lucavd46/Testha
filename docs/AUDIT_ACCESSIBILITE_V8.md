# Audit d'accessibilité, vague 8

Personne de référence : fauteuil électrique, peu de force dans les mains et les bras, une seule main ou un contacteur.

**Non testé : TalkBack, un vrai contacteur, un vrai téléphone.** Tout ce qui suit vient de tests automatiques et de captures dans un navigateur. Les essais humains restent à faire avec `docs/TALKBACK_PROTOCOL.md` (étapes 36 à 43 ajoutées).

## Méthode

| Moyen | Ce qui est vérifié |
|---|---|
| `mobile/test/wave8_audit_test.dart` | 49 écrans × 4 tailles (320×568, 360×640, 412×915, 800×1280) × 100 % et 200 % × clair, sombre, contraste élevé : débordements. |
| Même fichier, à 320×568 en 200 % et 412×915 en 100 %, page défilée en entier, thème clair | Cibles de 48 dp, contrôles sans nom, textes abrégés. Débordements dans les trois thèmes. |
| Même fichier, 412×915 | Tour complet avec Tab : chaque contrôle visible à l'ouverture est atteint, le focus reste à l'écran, le tour se referme. |
| `mobile/test/wave8_contrast_test.dart` | Contraste des textes, 49 écrans, trois thèmes, page défilée, à 412×915 en 100 % seulement. |
| `mobile/test/wave8_design_test.dart`, `wave8_screens_test.dart` | Réglages, filtre des appuis, attentes et échecs, feuilles, affichage simplifié. |
| Captures dans Chromium (version web, mode essai) | Avant et après des écrans repris : clair, sombre, contraste élevé, texte agrandi de 30 %, main gauche, tablette. |

L'audit utilise la vraie police de l'application. La police de test, deux fois plus large, inventait des textes coupés. Le contraste est mesuré à part avec la police de test, car le lissage des lettres fausse la mesure.

Données : jeux d'essai fictifs. Un écran rempli autrement (noms très longs) peut réagir autrement.

## Constats

### Bloquants

| Constat | État |
|---|---|
| Un appui de plus d'une demi-seconde sur un bouton à icône ouvrait l'info-bulle : l'action ne partait pas | Corrigé |
| Agrandir la carte demandait un pincement ou un double appui | Corrigé : « Zoomer » et « Dézoomer » |
| Curseurs à faire glisser dans Profil (`account_screens.dart`, trois curseurs) | **Ouvert**, hors de ce lot. `StepperField` (boutons − et +) est prêt à les accompagner |

### Importants

| Constat | État |
|---|---|
| Au clavier, « Ajouter » s'intercalait entre les lignes du Planning | Corrigé pour toute l'application (`PageOrderPolicy`) |
| Glisser une feuille pouvait perdre une saisie | Corrigé dans Planning, aides, routines, démarches et signalement. À vérifier dans les autres domaines |
| Titres, badges de source et crédit photo abrégés en texte agrandi | Corrigé dans ce lot, voir la liste ouverte plus bas |
| Écran vide plus haut que la page à 200 % (Mes favoris, police large) | Corrigé : il défile |
| Pas de réglage pour la main utilisée ni pour les tremblements | Ajouté dans Mode autonomie |
| Accueil : le champ « Votre envie » perd son nom quand il reçoit le focus, seul l'exemple est annoncé | **Ouvert**, hors de ce lot |

### Mineurs, ouverts, hors de ce lot

Textes abrégés à 200 % sur 320 dp :
- Accueil : « Votre envie ».
- Titres « Affichage et accessibilité », « Confidentialité et données », « Notifications Together » : remplacer par `BarTitle`.
- Besoins : « Largeur de porte minimale (cm, facultatif) », « Temps de préparation avant une sortie (min) », « Précisions (facultatif) ».
- Modifier ma carte : « Prénom affiché (facultatif) », les champs « Précision… », « Langues (séparées par des virgules) ».
- Together : « Rechercher un pseudo », « Me joindre autrement », deux exemples de saisie.

Ces cas sont listés dans `_known` du test : un nouveau défaut fait échouer le test ; une ligne corrigée est à retirer.

« (s) » encore écrit dans `plan_screens.dart`, `travel_card.dart` et plusieurs textes du serveur. La fonction `accord()` les corrige à l'affichage dans Copilot, Ma journée et la fiche d'un lieu.

## Critères WCAG 2.2 AA

« Test » : conforme en test automatique, dans les conditions ci-dessus. « Vu » : regardé dans un navigateur, sur une sélection d'écrans.

| Critère | État |
|---|---|
| 1.3.1 Information et relations | Non vérifié dans son ensemble (titres et groupes testés par endroits) |
| 1.3.4 Orientation | Non vérifié en paysage |
| 1.4.1 Usage de la couleur | Vu : statuts avec icône et texte |
| 1.4.3 Contraste du texte | Test, 100 % |
| 1.4.4 Agrandissement à 200 % | Test : aucun débordement. Partiel : textes abrégés listés plus haut |
| 1.4.10 Redistribution | Test à 320 dp de large |
| 1.4.11 Contraste des éléments non textuels | Non vérifié |
| 2.1.1 Clavier | Test à l'ouverture de chaque écran. Contenus révélés plus bas ou en feuille : non vérifiés un à un |
| 2.1.2 Pas de piège | Test sur les écrans, pas sur toutes les feuilles |
| 2.4.3 Ordre du focus | Test sur le Planning, non vérifié ailleurs |
| 2.4.7 Focus visible | Non vérifié dans ce passage sur chaque écran |
| 2.4.11 Focus non masqué | Test : focus dans l'écran. Recouvrement par une barre : non vérifié |
| 2.5.1 Gestes, 2.5.7 Glissement | Partiel : curseurs de Profil |
| 2.5.2 Annulation du pointeur | Non vérifié |
| 2.5.3 Nom visible dans le nom | Non vérifié dans son ensemble |
| 2.5.8 Taille des cibles | Test : 48 dp, au-delà des 24 px demandés |
| 3.3.1, 3.3.2 Erreurs et étiquettes | Partiel : champ de l'accueil |
| 4.1.2 Nom, rôle, valeur | Test : aucun contrôle sans nom. Rôles et valeurs non vérifiés un à un |
| 4.1.3 Messages d'état | Non vérifié avec un lecteur d'écran |

## Démarrage

Mesure : version web, Chromium sans écran, rendu logiciel, 412×915, serveur local, 12 ouvertures à froid par version, en alternance.

| Version | Médiane jusqu'à la première image | Mini à maxi |
|---|---|---|
| Avant | 1 365 ms | 1 310 à 1 561 ms |
| Après | 1 378 ms | 1 311 à 1 547 ms |

**Aucun gain mesuré** : l'écart est dans le bruit. Charger les dates et les réglages en parallèle a été essayé dans cette mesure, puis retiré faute d'effet. La mémoire, le défilement et le démarrage sur téléphone n'ont pas été mesurés.
