# Accessibilité

Objectif : **WCAG 2.2 niveau AA** et recommandations natives Android / iOS. Ce document distingue ce qui est **implémenté**, ce qui est **vérifié automatiquement** et ce qui **reste à vérifier avec des personnes et des appareils réels**.

## Implémenté

| Exigence | Mise en œuvre |
|---|---|
| TalkBack / VoiceOver | Libellés sémantiques sur les cartes (`GlassCard.semanticLabel`), en-têtes (`Semantics(header)`), info-bulles sur tous les boutons icônes, annonces des réponses de l'assistant, régions live pour chargements et erreurs |
| Commandes vocales (Voice Access, Contrôle vocal) | Tous les contrôles ont un nom visible ou un libellé ; saisie par dictée dans les champs texte. Pas de reconnaissance vocale propre à l'app au MVP |
| Contacteurs et clavier | Uniquement des widgets focusables standards ; anneau de focus visible de 3 px (`Palette.focus`) sur boutons et champs |
| Grandes zones tactiles | Minimum 48 dp, 56 dp pour les actions principales ; `MaterialTapTargetSize.padded` |
| Contrastes | Palettes contrôlées par test (tableau ci-dessous) ; mode contraste élevé |
| Taille du texte | Respect du réglage système + option « Texte plus grand » (× 1,3) ; aucune limite imposée |
| Réduction des animations | Réglage système ou option : transitions de page et défilements animés désactivés |
| Utilisation à une main | Navigation et actions principales en bas d'écran |
| Alternatives aux gestes | Aucun geste obligatoire : pas de glisser-déposer, pas de balayage pour supprimer ; tirer pour actualiser doublé d'un bouton « Actualiser » ; carte doublée d'une liste |
| Disposition personnalisable | Ordre et visibilité des sections de l'accueil via boutons Monter / Descendre / Afficher |
| Effets visuels | Flou « verre » léger sur fond quasi opaque (86 %), désactivé en contraste élevé |
| Couleur jamais seule | Statuts d'accessibilité : icône + texte + couleur |

## Vérifié automatiquement (résultats réels, voir TEST_REPORT.md)

- Guidelines Flutter `androidTapTargetGuideline`, `iOSTapTargetGuideline`, `labeledTapTargetGuideline`, `textContrastGuideline` sur : connexion (clair et sombre), accueil, Explorer, fiche lieu, plan Freedom Planner, planning, profil, réglages d'affichage en contraste élevé.
- Texte à **200 %** sur un écran de 360 × 740 dp, sans débordement, pour 12 écrans.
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

## Reste à vérifier (non fait, aucun résultat inventé)

- Parcours complets avec **TalkBack et VoiceOver sur appareils réels** (aucun appareil ni émulateur disponible dans l'environnement de développement).
- Navigation au **contacteur** (Switch Access / Contrôle de sélection) et au clavier physique.
- **Voice Access** et **Contrôle vocal** iOS.
- Tests utilisateurs avec des personnes ayant différents handicaps (moteur, visuel, auditif, cognitif).
- Accessibilité de la carte MapLibre elle-même (considérée non accessible : la liste en est l'alternative).
- Ordre de lecture : le badge « DÉMO » est actuellement lu dans le même nœud que le titre du lieu (en-tête) ; à séparer.
