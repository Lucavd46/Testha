# SEUIL · Référence avant refonte · 30 décembre 2026

La branche `codex/seuil-beta` part de `29ca7299f2d1004366b221f630924caf9db64d85`. Ce commit permet de retrouver la version Envol. Pour la consulter séparément, depuis un clone contenant le commit, exécuter `git worktree add --detach ../seuil-reference 29ca7299f2d1004366b221f630924caf9db64d85`.

## Historique vérifié sur GitHub

| Branche | Commit | Écart avec la précédente | Fichiers modifiés |
| --- | --- | --- | --- |
| claude/project-thread-80xkfd | 40e4fb7f6b1543e62dd7162abd836027dfcd18bd | origine de la comparaison | — |
| claude/project-thread-vxtn9h | f6a470ea0c7b5fcf4124221560ae13e2e2d03e9b | +46, aucun retard | 526 dans la PR 16 |
| codex/viree-depart-confidentialite | 29ca7299f2d1004366b221f630924caf9db64d85 | +6, aucun retard | 57 dans la PR 17 |

La seconde branche contient la première et la troisième contient les deux autres. Les 25 fichiers touchés dans les deux PR ont déjà une histoire linéaire. Rejouer les commits en double serait inutile. Les PR 16 et 17 restent ouvertes. Refaire la comparaison si leurs têtes changent.

## Tests avant refonte

[Exécution GitHub Actions du 29 décembre](https://github.com/Lucavd46/Testha/actions/runs/52584237907) associée au commit de départ. Les 12 tâches ont réussi. Cette référence ne valide aucune modification ultérieure.

| Contrôle | Résultat |
| --- | --- |
| Flutter 3.38.5 | Analyse sans anomalie, 1 698 tests réussis |
| API Node 22 et PostgreSQL 16 | 76 fichiers, 827 tests réussis, 14 ignorés |
| Construction | Docker et APK réussis |
| Émulateur Android API 34 | app, duo, together, vagues, vagues2, vagues3, recits et recette réussis |

Les 14 cas ignorés produisent des données de test pour Flutter et dépendent de `FIXTURES`. Laisser cette variable absente pour reproduire la CI. Leur activation réécrit des fichiers sous `mobile/test/fixtures`.

- `backend/tests/f8.outing-check.test.ts` → `outing_checks.json`
- `backend/tests/f9.venue-answers.test.ts` → `plan_questions.json`
- `backend/tests/f10.outing-session.test.ts` → `outing_session.json`
- `backend/tests/f11.group-meets.test.ts` → `group_meets.json`
- `backend/tests/f12.ideas.test.ts` → `ideas.json`
- `backend/tests/f14.field-reports.test.ts` → `field_reports.json`
- `backend/tests/f16.help.test.ts` → `human_help.json`
- `backend/tests/f17.common-slot.test.ts` → `common_slot.json`
- `backend/tests/f18.spontaneous.test.ts` → `spontaneous.json`
- `backend/tests/f19.trips.test.ts` → `trips.json`
- `backend/tests/f20.lodgings.test.ts` → `lodgings.json`
- `backend/tests/f21.requests.test.ts` → `requests.json`
- `backend/tests/f22.accesses.test.ts` → `accesses.json`
- `backend/tests/f23.equipment.test.ts` → `equipment.json`

## Reproduire les contrôles

Depuis la racine, sur Linux avec les dépendances de [.github/workflows/ci.yml](../.github/workflows/ci.yml).

```bash
(cd mobile && flutter pub get && flutter analyze && PDFIUM_PATH=$(bash tool/pdfium_host.sh) flutter test)
```

Pour le backend, utiliser uniquement une base PostgreSQL de test isolée. Définir TEST_DATABASE_URL dans le shell.

```bash
(
  cd backend || exit 1
  export DATABASE_URL="${TEST_DATABASE_URL:?Base de test requise}"
  export TEST_DATABASE_URL
  unset FIXTURES
  npm ci && npx prisma generate && npm run typecheck && npm test && npm run build
)
```

## Points à préserver pour J2

- Conserver les identifiants techniques, les données locales et les contrôles de confidentialité lors du changement de nom. Vérifier les libellés système, le widget, les écrans de connexion et les sélecteurs des tests Android.
- Vérifier les raccourcis, liens directs et retours arrière en plus de la navigation principale lors du gel de Together, Life et Administration. Conserver les réglages de confidentialité et le Pass.
- Tester le départ avant minuit pour un retour après minuit et l'effacement du résultat quand la durée manque, déjà couverts dans [viree_test.dart](../mobile/test/viree_test.dart).
- Distinguer les scénarios de démonstration des informations réelles. Toute donnée inconnue reste explicitement inconnue.

À vérifier séparément sur Galaxy A56 avec TalkBack, texte à 200 %, hors ligne et lors de sorties réelles à Nancy. Aucun de ces essais terrain ne peut être déduit du résultat CI.
