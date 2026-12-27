# Reprise du travail : feuille de route F8 à F30

Source : [`UNLIMITED-Claude-Code-V8-V30.md`](../UNLIMITED-Claude-Code-V8-V30.md). Les vagues de ce fichier sont notées **F8 à F30**, pour ne pas les confondre avec la « vague 8 » du dépôt (bêta privée, `VAGUE8_BETA_PRIVEE.md`).

- Commit de départ : `40e4fb7`. Branche : `claude/project-thread-vxtn9h`, PR #16. Ni fusion, ni mise en ligne, ni dépense sans l'accord de luca.
- Statuts : **développé**, **testé automatiquement**, **testé sur émulateur** (GitHub, Android 14), **testé sur appareil physique**, **bloqué**.

## Prochaine action exacte

F9 « Lever les incertitudes avant de partir » : relire le prompt 9, auditer `planner/findings.ts`, `PlaceContribution`, `PlaceReport`, `places/texts.ts`.

## Avancement

| Vague | Objet | Développé | Automatique | Émulateur | Reste |
|---|---|---|---|---|---|
| F8 | Vérifier ma sortie, porte à porte | oui | `f8.outing-check.test.ts` (18), `f8_outing_check_test.dart` (9), audit d'écran | parcours `outing_check_test.dart` ajouté à la suite `vagues`, résultat à lire dans la CI | téléphone réel ; données TCL absentes |

## F8 : ce qui existait, ce qui a été ajouté

- **Existait** : trajet aller et retour entre l'arrêt habituel et le lieu (GTFS), heure limite du profil, constats, solutions de repli.
- **Manquait** : temps entre l'arrêt et chez soi, marge souhaitée, heure de sortie, heure limite d'arrivée, dernière heure pour quitter le lieu, retour trop tardif simplement supprimé sans dire de combien.
- **Ajouté** : `planner/doorToDoor.ts` (chronologie), `planner/outingCheck.ts` (propositions et refus), réglages gardés dans `adjustments.door` du plan. Aucune migration : le contenu d'un plan est déjà un JSON chiffré.
- **Un seul calcul** : chaque proposition est un plan complet du Planner. L'app n'additionne rien, elle affiche.
- **Règles** : `null` est inconnu, 0 est une réponse. Un trajet non calculé n'est jamais présenté comme un bus. Une proposition refusée ne peut pas être gardée. Un plan validé ne change qu'à la validation du nouveau brouillon.
- **Retour arrière** : un plan sans `door` s'affiche comme avant ; une version plus ancienne ignore ce champ.
- **Fixtures communes** serveur et app : `FIXTURES=1 npx vitest run tests/f8.outing-check.test.ts`.

## Outils pour reprendre

- Serveur : `cd backend && npm test`. App : `cd mobile && flutter test`.
- Répétition d'un parcours sans émulateur : `mobile/tool/e2e_local.sh outing_check_test.dart` (API locale sur le port 3000). Ce n'est pas un test Android.
- Émulateurs : CI, suites `app`, `together`, `duo`, `vagues`. Captures dans les journaux (`E2E_IMG nom base64`).
- Mode essai : `TZ=Europe/Paris node tools/demo/capture.mjs` après tout changement d'API.
