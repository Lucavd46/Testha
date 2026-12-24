# Captures avant / après (émulateur Android, CI)

Ces captures sont **réelles** : elles ont été prises par `adb screencap` pendant le job `android-e2e` (Pixel 7, API 34, x86_64), avec l'API locale.
- **Avant** : fin du lot P0, dossier `android/`.
- **Après** : lot P1 « Horizon », dossier `android-p1/`, commit c3fa76e. Données réelles de Nancy importées, données de démo pour le compte Alex.

| Écran | Comparaison |
|---|---|
| Accueil | ![](before-after/accueil.png) |
| Plan | ![](before-after/plan.png) |
| Étapes → timeline + checklist | ![](before-after/plan-etapes.png) |
| Explorer (liste) : démo → données réelles | ![](before-after/explorer-liste.png) |
| Carte → carte plein cadre + légende | ![](before-after/explorer-carte.png) |
| Profil | ![](before-after/profil.png) |

Nouveaux écrans sans équivalent « avant » (dans `android-p1/`) :
- `03d-validation-dialogue` ;
- `03e-plan-valide` ;
- `03f-plan-annule` ;
- `05c-fiche-reelle` : photo Commons créditée et Freedom Score ;
- `05d-fiche-provenance` : provenance et historique ;
- `08-reglages-sombre`, `09-accueil-sombre`, `10-explorer-sombre`.

Constats faits sur ces captures :
- Tous les points de la carte sont ambre (« déclaré »), ce qui est conforme : aucune donnée importée n'est vérifiée sur place.
- Le fond de carte reste clair en mode sombre (limite connue).
- Le nom « Theatre de la Manufacture Centre Dramatique Na » est tronqué dans la source Acceslibre elle-même.
- Le compteur affichait « 100 lieu(x) réels » alors que l'API plafonne à 100 résultats. Le libellé a été corrigé après ces captures (« 100 lieux réels les plus pertinents »).
