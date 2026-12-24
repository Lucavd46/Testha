# Vague 3 — Freedom Admin et Freedom Copilot 3.0

Branche `claude/vague3-admin-copilot`, empilée sur `claude/project-thread-fw6v3a` (PR #10, Together V4). Aucune fusion ni mise en production sans l'accord de luca.

Freedom Together et les sorties collectives (Freedom Events) ont été livrés dans les PR #6 à #10 et ne sont pas redéveloppés ici.

## Freedom Admin (`/api/v1/admin`, écran Profil → Mes démarches)
| Fonction | Détail | Garde-fous |
|---|---|---|
| Dossiers | MDPH, AAH, PCH, RQTH, CMI, autre ; statut (à préparer → terminé), organisme, numéro de dossier, dates | Privé ; organisme, numéro, notes, libellés chiffrés au repos ; 50 démarches max |
| Échéances calculées | Silence de la MDPH (4 mois après le dépôt = rejet), recours préalable (2 mois après la notification), renouvellement (RQTH 4 mois, CMI 6 mois selon les sources ; 6 mois de marge conseillée ailleurs, signalée comme telle) | Recalculées à chaque changement de date ; non supprimables, seulement marquées faites |
| Échéances personnelles | Libellé + date, rappels | — |
| Pièces justificatives | Liste officielle (cerfa 15692*01, certificat médical cerfa 15695 de moins d'un an, identité, domicile, photo pour la CMI) | **Aucun document stocké** : la case cochée dit seulement « je l'ai ». Le dépôt de documents attend une validation juridique et technique |
| Courriers | Demande d'avancement, recours préalable, lettre de renouvellement ; préremplis avec le dossier | Jamais envoyés ; rien de médical inséré ; génération inscrite à l'historique, brouillon non conservé |
| Informations officielles | Faits courts, sans montant, avec source, date de vérification de l'éditeur et date de relecture UNLIMITED | Sources : service-public.gouv.fr (R19993, F12242, F14202, F1650), monparcourshandicap.gouv.fr (CMI), CNSA (recours). À relire tous les 6 mois |
| Historique | Création, statuts, dates, échéances faites, notes, courriers | Exporté avec le compte, supprimé avec lui |

## Freedom Copilot 3.0 (`/api/v1/copilot`, Copilot → Résumé / Réglages)
- **Permissions par module** : Life, Planner, Night, Move autorisés par défaut (comportement antérieur) ; **Together, Admin et Pass désactivés par défaut**. Un module non autorisé n'est jamais lu, ni dans le résumé ni dans le dialogue.
- **Mémoire personnalisable** : seulement sur demande (« retiens que… », ou ajout manuel), modifiable, effaçable un par un ou en bloc ; désactiver la mémoire efface tout. Chiffrée au repos.
- **Résumé de la journée** : lignes par module (planning, sorties à plusieurs, échéances, partages du Pass actifs).
- **Anticipation des conflits** : chevauchements du planning, sortie Together qui chevauche un élément du planning (durée supposée 2 h), échéances proches ou dépassées.
- **Scénarios alternatifs** : quand l'élément en conflit est un soin prescrit, les scénarios ne proposent jamais de le déplacer.
- **Actions interactives** : boutons qui ouvrent l'écran concerné. Rien n'est modifié sans geste de la personne.
- **Dialogue** : « retiens que… », « oublie tout », « où en sont mes démarches ? » (refus poli sans permission), résumé de journée refusé si le planning n'est pas autorisé.
- Saisie vocale : la dictée sur l'appareil existante (Phase 2) reste disponible et facultative.

## Tests
- Backend : `tests/w3.admin.test.ts`, `tests/w3.copilot3.test.ts` (calculs de dates, sources, chiffrement, isolation des comptes, concurrence sur la liste de pièces, export RGPD, suppression du compte, permissions, mémoire, dialogue). Résultats réels : [TEST_REPORT.md](../TEST_REPORT.md).
- Flutter : `test/wave3_test.dart` (listes, actions en bas ≥ 56 dp, courrier, réglages, confirmation avant effacement, résumé, recommandations d'accessibilité Flutter, texte 200 % sur 320 × 640 dp). Fixtures capturées depuis l'API locale avec des données fictives.

## Limites connues
- Les montants (AAH, PCH…) ne sont pas affichés : renvoi vers la source officielle.
- Les délais calculés supposent que la date de décision saisie est la date de notification.
- Les rappels d'échéances ne sont pas encore programmés sur l'appareil (le planning Life programme les siens) : à brancher sur `/admin/upcoming`.
- Aucun essai avec TalkBack, Voice Access, un contacteur ou un téléphone physique.
