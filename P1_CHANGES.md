# V2 — Lot P1 (branche `claude/unlimited-v2`, PR #1)

Ce lot fait suite aux corrections P0 ([AUDIT_FIXES.md](AUDIT_FIXES.md)). Chaque point a ses tests. Les résultats réels figurent dans [TEST_REPORT.md](TEST_REPORT.md).

## 1. Corrections P1

| Sujet | Ce qui change | Tests |
|---|---|---|
| **Routines nocturnes et fuseaux horaires** | `lib/tz.ts` fait tous les calculs de jour et d'heure dans le fuseau de l'utilisateur (`Profile.timeZone`, Europe/Paris par défaut), y compris pour les routines qui passent minuit et les changements d'heure. Une heure qui n'existe pas est reportée après le saut ; une heure ambiguë prend sa première occurrence. « Samedi soir » demandé un samedi après l'heure vise le samedi suivant. | `p1.timezone.test.ts` (13), `unit.intent.test.ts` |
| **Disponibilité des créneaux** | Un créneau proposé n'est jamais dans le passé. Les conflits sont calculés sur des journées locales complètes. Les soins et l'aide humaine sont toujours fixes. | `p1.timezone.test.ts` |
| **Confidentialité** | L'export RGPD inclut contributions, sessions (sans jetons) et compteur IA. La checklist ne stocke que des identifiants et des booléens. | `p1.export-plan.test.ts` |
| **Modération** | Une contribution passe par une file (`pending` ou `pending_contested`) ; une contradiction marque l'information « à revérifier ». Rôle modérateur, décision atomique (409 si déjà traitée), auto-modération interdite (403). Une contribution approuvée est publiée comme « déclarée », jamais « vérifiée ». | `p1.moderation.test.ts` (6) |
| **Infos anciennes ou contradictoires** | Le Freedom Score sépare la compatibilité (0–100) de la confiance dans les données (élevée, moyenne, faible). Une info contestée, périmée ou signalée devient inconnue, et un besoin indispensable non satisfait rend le lieu incompatible. À l'import, une info communautaire ou vérifiée n'est jamais écrasée. | `p1.score.test.ts` (6), `p1.import.test.ts` |
| **Contraintes à la validation** | Un plan dont l'heure est passée est refusé (409 `plan_expired`). Les contrôles P0 restent : recalcul et `acknowledgeWarnings`. | `p1.export-plan.test.ts`, E2E Android |

## 2. Données réelles

Le détail des sources, des licences et des limites est dans [DATA_SOURCES.md](DATA_SOURCES.md).

- **661 lieux réels** à Nancy et Vandœuvre-lès-Nancy : 352 Acceslibre et 309 OpenStreetMap, plus 8 photos Commons créditées.
- Les données réelles et fictives sont strictement séparées : filtre `dataset=real|demo` et bascule Réels / Démo dans Explorer. Les données fictives ne sont jamais servies en production.
- La provenance est affichée sur chaque fiche : source, licence, attribution, date à la source (avec ce qu'elle désigne), date d'import, dernière vérification sur place (« Jamais vérifié sur place » pour les données importées), et historique des modifications.

## 3. Refonte UX/UI « Horizon »

| Demande | Réalisation |
|---|---|
| Identité originale et premium, couleurs harmonisées | La palette iris `#4B36D6` et lagon `#09665B` remplace le duo violet / magenta. Le dégradé signature iris → lagon est réservé aux en-têtes. |
| Moins de contours et d'encadrés | Cartes, pastilles et puces sans bordure, sur des surfaces tonales avec une ombre douce. Les contours nets sont gardés en contraste élevé. |
| Photos authentiques | En-tête photo sur la fiche et vignettes dans la liste, avec crédit affiché sur l'image. Sans photo, un en-tête graphique à l'icône de la catégorie, jamais une photo d'illustration. |
| Cartes et navigation modernisées | Barre de navigation opaque avec indicateur en pilule. Les cartes de lieu affichent photo, provenance et Freedom Score. |
| Explorer immersif | Carte plein cadre, cadrage automatique sur les lieux, compteur flottant, légende repliable, et aperçu du lieu sélectionné (photo, accessibilité, source, Freedom Score, « Voir la fiche »). |
| Freedom Planner en timeline | Déroulé horaire, puis les 8 étapes en timeline (rail et pastilles numérotées), chaque étape dépliable. La checklist est persistante, avec cochage optimiste et retour arrière en cas d'erreur, et une jauge « Préparatifs n / N ». |
| Mode sombre soigné | Fond encre bleutée (pas de noir pur), trois niveaux de surface, couleurs d'état désaturées. Testé à 200 % sur 12 écrans. |
| Accessibilité préservée | Contrastes ≥ 4,5:1, y compris les pastilles teintées et le crédit photo. Écrans de 320 dp à 100 et 200 %, zones tactiles et étiquetage vérifiés par test. Voir [ACCESSIBILITY.md](ACCESSIBILITY.md). |

## 4. QA

- E2E Android (émulateur Pixel 7, API 34), qui enchaîne :
  - connexion, puis plan ;
  - **cochage de la checklist** ;
  - **dialogue de validation**, plan **validé**, puis **annulé** ;
  - Explorer sur les données réelles, carte et légende, **fiche réelle avec photo et provenance** ;
  - planning et profil ;
  - **mode sombre**.
- Captures avant / après : [docs/screenshots/BEFORE_AFTER.md](docs/screenshots/BEFORE_AFTER.md).
- Protocole TalkBack pour un Galaxy A56 réel : [docs/TALKBACK_PROTOCOL.md](docs/TALKBACK_PROTOCOL.md), **non exécuté** faute d'appareil.

## Limitations restantes

- Aucun test sur appareil réel. Le Galaxy A56 n'a pas été testé ; le protocole est prêt.
- Les points de la carte ne sont pas accessibles au lecteur d'écran (la liste est l'alternative), et le toucher d'un point n'est pas automatisé dans l'E2E (vue native MapLibre).
- Le style de carte reste clair en mode sombre : aucun style sombre OpenFreeMap n'a été validé.
- Peu de photos : seulement 8 lieux sur 661 en ont.
- L'interface de modération n'existe pas (API seulement). Le fuseau horaire n'est pas réglable dans l'app.
- Le dédoublonnage Acceslibre / OSM reste approximatif (voir DATA_SOURCES).
- Conformité ODbL d'une API publique : décision à prendre avant toute mise en ligne.
