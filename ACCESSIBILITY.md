# Accessibilité

Objectif : **WCAG 2.2 niveau AA** et recommandations natives Android / iOS. Ce document distingue ce qui est **implémenté**, ce qui est **vérifié automatiquement** et ce qui **reste à vérifier avec des personnes et des appareils réels**.

## Implémenté

| Exigence | Mise en œuvre |
|---|---|
| TalkBack / VoiceOver | Libellés sémantiques sur les cartes (`GlassCard.semanticLabel`), en-têtes (`Semantics(header)`), info-bulles sur tous les boutons icônes, annonces des réponses de l'assistant, régions live pour chargements et erreurs |
| Commandes vocales (Voice Access, Contrôle vocal) | Tous les contrôles ont un nom visible ou un libellé ; saisie par dictée dans les champs texte. Vague 3 : bouton « Commande vocale » (reconnaissance sur l'appareil, mots simples analysés localement) |
| Contacteurs et clavier | Uniquement des widgets focusables standards ; anneau de focus de 3 px (`Palette.focus`) sur tout élément actif (`FocusRing`, vague 7), les champs gardant leur propre contour |
| Grandes zones tactiles | Minimum 48 dp, 56 dp pour les actions principales ; `MaterialTapTargetSize.padded` |
| Contrastes | Palettes contrôlées par test (tableau ci-dessous) ; mode contraste élevé |
| Taille du texte | Respect du réglage système + option « Texte plus grand » (× 1,3) ; aucune limite imposée |
| Réduction des animations | Réglage système ou option : transitions de page et défilements animés désactivés |
| Utilisation à une main | Navigation et actions principales en bas d'écran |
| Alternatives aux gestes | Aucun geste obligatoire : pas de glisser-déposer, pas de balayage pour supprimer ; tirer pour actualiser doublé d'un bouton « Actualiser » ; carte doublée d'une liste |
| Disposition personnalisable | Ordre et visibilité des sections de l'accueil via boutons Monter / Descendre / Afficher |
| Effets visuels | Identité « Horizon » (V2 P1) : surfaces opaques tonales sans contour, ombre douce en clair. En contraste élevé, fonds unis et contours nets de 2 px. Le flou de la V1 a été retiré : invisible sur un fond uni et coûteux sur mobile. |
| Mode autonomie maximale (vague 3) | Cibles réglables 48 / 64 / 80 dp (64 minimum dans ce mode ; les boutons icônes s'arrêtent à 64), barre de navigation agrandie, actions en bas, raccourcis favoris ordonnés par boutons, commande vocale, widget Android à 3 grands boutons (contraste 7,9:1, libellés TalkBack, aucune donnée personnelle). Testé séparément du mode normal |
| Couleur jamais seule | Statuts d'accessibilité : icône + texte + couleur. Légende de la carte : pastille + libellé. Provenance : icône + nom de la source. |
| Carte immersive (V2 P1) | Le toucher d'un point ouvre un aperçu (région annoncée « Lieu sélectionné ») au lieu de quitter la carte. Légende repliable. La liste reste l'alternative complète pour les lecteurs d'écran. |
| Planner en timeline (V2 P1) | Numéros d'étape décoratifs exclus de la synthèse vocale. Cases de checklist standard (`CheckboxListTile`, lues avec leur état). Progression annoncée « Préparatifs : n sur N cochés ». |
| Photos (V2 P1) | Photo lue avec son crédit ; crédit en blanc sur voile noir à 70 % (≥ 4,5:1 même sur photo blanche, testé). Sans photo : en-tête graphique décoratif, rien n'est lu. |

## Vérifié automatiquement (résultats réels, voir TEST_REPORT.md)

- Guidelines Flutter `androidTapTargetGuideline`, `iOSTapTargetGuideline`, `labeledTapTargetGuideline`, `textContrastGuideline` sur : connexion (clair et sombre), accueil, Explorer, fiche lieu, plan Freedom Planner, planning, profil, réglages d'affichage en contraste élevé.
- Texte à **200 %** sur un écran de 360 × 740 dp, sans débordement, pour 13 écrans (dont la fiche d'un lieu réel avec photo et provenance).
- **Écran étroit 320 × 640 dp** à 100 % et à 200 % pour les 12 écrans connectés (V2 P1).
- **Mode sombre** à 200 % pour les 12 mêmes écrans (V2 P1).
- Pastilles teintées sans contour : texte coloré sur sa teinte à 10, 12 et 16 %, sur surface et sur fond, ≥ 4,5:1 pour les 6 couleurs d'état et les 2 palettes (V2 P1 ; le lagon clair a été assombri de `#0B7468` à `#09665B` après un échec du test à 4,12:1).
- Contrastes calculés (formule WCAG) pour les 4 palettes ; extrait :

| Palette | Texte / fond | Texte secondaire / surface | Bouton principal | « Déclaré » / surface |
|---|---|---|---|---|
| Clair | 17,02:1 | 7,86:1 | 7,12:1 | 6,80:1 |
| Sombre | 17,62:1 | 8,82:1 | 7,26:1 | 11,09:1 |
| Contraste élevé clair | 21,00:1 | 14,16:1 | 9,34:1 | 10,99:1 |
| Contraste élevé sombre | 21,00:1 | 15,91:1 | 12,47:1 | 15,78:1 |

Les 44 paires testées (11 par palette) sont ≥ 4,5:1 ; le plus faible est 6,24:1 (« vérifié » sur surface, palette claire). Le test échoue sous 4,5:1. Détail complet : `flutter test test/design_test.dart`.

### Défauts trouvés et corrigés pendant le développement
1. Accueil : débordement horizontal du titre « Freedom Planner » à 200 % de texte → corrigé.
2. Explorer : la bascule Liste/Carte débordait de la barre d'en-tête à 200 % → déplacée sous la recherche.
3. Cartes d'alerte teintées : la teinte devenait quasi opaque, texte ambre sur fond ambre illisible (repéré sur capture du test de bout en bout, **non détecté** par `textContrastGuideline` à cause du flou) → teinte mélangée à la surface, test de contraste ajouté.

## Phase 2
- Les nouveaux écrans (fiche événement, Déplacements, sessions, consentements, fuseau, modération) passent les tests automatiques : zones tactiles Android et iOS, libellés, contraste, texte à 200 % sur 360 dp, écran de 320 dp, mode sombre.
- Suggestions et réponses rapides : composant `SuggestionChip`, dont le texte passe à la ligne (fini les libellés tronqués des `ActionChip`). Hauteur minimale de 48 dp.
- Carte : groupes chiffrés, et un groupe mixte n'est jamais présenté comme « vérifié ». La liste reste l'accès principal ; la légende décrit aussi les groupes.
- Copilot : chaque réponse est annoncée au lecteur d'écran. Le micro est un bouton libellé (« Dicter un message ») et la dictée ne remplace jamais le clavier.
- Plan : la vue « À traiter » réduit les 8 étapes à celles qui demandent une action.
- Trajets : « Accessibilité du trajet non confirmée » est écrit en toutes lettres, jamais porté par la seule couleur.

## Phase 3
- Les 7 nouveaux écrans (routines, aides, horaires et rappels, partage du planning, carte, éditeur, partage de la carte) sont ajoutés aux tests texte 200 % (360 dp), écran de 320 dp (100 % et 200 %) et mode sombre. Les écrans Planning, carte et partage passent aussi les tests de zones tactiles, libellés et contraste.
- Planning : en-tête et contenu défilent ensemble, pour rester utilisable à 200 % sur un petit écran (défaut trouvé par le test).
- Puces sélectionnées : le texte passe en couleur claire sur le fond iris. Le contraste était de 2,42:1 auparavant (défaut trouvé par le test, corrigé dans toute l'app).
- Choix sans glisser-déposer : jours de la semaine, rappels et rubriques se règlent par des puces et des cases à cocher. Les dates et heures passent par des boutons libellés.
- Carte plein écran à gros caractères, lisible sans réseau, pour la tendre à quelqu'un. QR code annoncé au lecteur d'écran, compte à rebours en région active.

## Freedom Together V4
- Onze écrans testés en clair et en sombre pour le contraste, les zones tactiles et les libellés, en faisant défiler tout le contenu ; puis en contraste élevé, et à 320 dp avec texte 200 %. Discussions testées aussi clavier ouvert.
- Mobilité réduite de la main : action principale en bas, 56 dp minimum, aucun geste obligatoire, réponses rapides, dictée sur l'appareil, vote en un appui, heures et dates par boutons.
- Lecteur d'écran : chaque message est annoncé en une phrase (auteur, date, texte), un nouveau message reçu est en région active, les compteurs sont dits « 2 non lus ». Vérifié par l'arbre sémantique, **pas avec TalkBack**.
- Défaut trouvé par ces tests et corrigé : la pastille de non lus prenait toute la largeur de sa ligne.

## Vague 4 : audit des noms et du focus
`test/a11y_audit.dart` parcourt l'arbre sémantique, écran par écran, sans regarder les pixels. Défauts trouvés et corrigés :
- Cartes de lieu, options de sondage et jours du calendrier mensuel : l'action existait pour TalkBack, mais l'élément n'annonçait pas de focus, donc le clavier et le contacteur risquaient de ne pas s'y arrêter.
- Boutons identiques sur une même page (« Accepter », « Refuser », « Révoquer », « Précision ») : le nom lu précise maintenant la personne, l'appareil ou la rubrique. Le texte affiché ne change pas et reste au début du nom, pour la commande vocale.
- Écrans de règles, de mesure et de réexamen : une phrase par idée, le motif et la suite possible toujours affichés, 320 dp avec texte 200 %, contraste élevé.

C'est une vérification de l'arbre sémantique de Flutter, **pas un essai avec TalkBack ou un contacteur**.

## Vague 5

- Discussion : chaque bouton « Options du message » porte un extrait du message ; plusieurs boutons avaient le même nom.
- Besoins et routines : « Enregistrer » restait désactivé si seul un champ de texte était modifié. Corrigé.
- Accord : case non cochée, texte en phrases courtes, refus aussi visible que l'acceptation.
- Le mode essai permet de dérouler le protocole TalkBack sans serveur.

## Vague 7

Audit complet : [docs/AUDIT_UX_V7.md](docs/AUDIT_UX_V7.md).

- Focus : un seul anneau visible dans toute l'app, au clavier et au contacteur. Il n'apparaît pas après un appui du doigt.
- Lecture : titres d'écran plus grands que le texte, provenance et badge « DÉMO » lus à part, boutons « Supprimer » et « Révoquer » distincts.
- Saisie : une question avant de perdre un changement ou d'effacer une fiche.
- Échecs : une révocation qui échoue le dit clairement, un message non envoyé se renvoie en un appui.
- Boutons inactifs : ce qui manque est écrit.
- Mode autonomie : puces, segments et filtres suivent la taille choisie.
- Bienvenue : réglages de confort en premier, étape annoncée, retour du téléphone vers l'étape précédente.

Vérifié par tests automatiques et captures dans un navigateur, **pas avec TalkBack, un contacteur ou un téléphone**.

## Bêta privée et F8 à F30

Audit complet : [docs/AUDIT_ACCESSIBILITE_V8.md](docs/AUDIT_ACCESSIBILITE_V8.md).

- Chaque écran est rendu en six thèmes et plusieurs tailles, texte à 100 et 200 %, puis parcouru au clavier (`mobile/test/wave8_audit_test.dart`). Plus aucune exception : tout titre et tout nom de champ se lit en entier à 200 % sur 320 dp.
- Main utilisée, délai entre deux appuis et durée d'appui se règlent dans Mode autonomie.
- Affichage simplifié : l'essentiel, un grand bouton, le reste derrière « Voir plus ».
- « Demander de l'aide » : une phrase en grand, en un ou deux appuis, sans réseau.

Vérifié par tests automatiques et sur émulateur Android 14, **pas avec TalkBack, un contacteur ou un téléphone**.

## Reste à vérifier (non fait, aucun résultat inventé)

- Parcours complets avec **TalkBack et VoiceOver sur appareils réels** (aucun appareil disponible ; l'émulateur sert aux parcours, pas à écouter TalkBack).
- Navigation au **contacteur** (Switch Access / Contrôle de sélection) et au clavier physique.
- **Voice Access** et **Contrôle vocal** iOS.
- Tests utilisateurs avec des personnes ayant différents handicaps (moteur, visuel, auditif, cognitif).
- Accessibilité de la carte MapLibre elle-même (considérée non accessible : la liste en est l'alternative). Les points de la carte ne sont pas atteignables avec TalkBack.
- Protocole TalkBack prêt pour le Galaxy A56 : [docs/TALKBACK_PROTOCOL.md](docs/TALKBACK_PROTOCOL.md), **non exécuté** faute d'appareil.
- Ordre de lecture : le badge « DÉMO » est séparé du titre du lieu depuis la vague 7, vérifié dans l'arbre sémantique seulement ; à écouter avec TalkBack.
