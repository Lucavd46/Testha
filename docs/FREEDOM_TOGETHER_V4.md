# Freedom Together V4 — sortir à plusieurs, vraiment

Branche `claude/project-thread-fw6v3a` (PR #10), à partir de `codex/freedom-together-v3`. Aucune fusion ni mise en production. Résultats de tests : [TEST_REPORT.md](../TEST_REPORT.md).

## Correction de départ
Le test Android E2E de la PR #9 échouait après la création d'un groupe : `setState(() => _future = …)` renvoyait un `Future`, ce que Flutter interdit en mode debug. Le même motif existait à sept endroits (groupes, échanges, annuaire, modération, compte). Les sept sont corrigés et `mobile/test/reload_regression_test.dart` empêche son retour. Aucun test n'a été désactivé.

## Fonctions
| Fonction | Ce que la personne peut faire | Garde-fous |
|---|---|---|
| Discussion de groupe | Écrire, dicter, choisir une réponse rapide, supprimer, signaler | Membres actifs seulement ; un nouveau membre ne voit rien d'antérieur à son arrivée |
| Non lus | Compteurs par ami, par groupe et sur l'accueil | Personnels : personne ne sait si vous avez lu |
| Notifications | Choix par type, sourdine par groupe, heures calmes, niveau de détail | Désactivées par défaut sur l'appareil ; texte générique par défaut ; jamais d'extrait de message |
| Sondages | Activité, lieu ou date ; le résultat ouvre une sortie préremplie | Totaux seulement, jamais qui a voté quoi |
| Organisation | Liste de tâches prises volontairement | Personne ne peut être désigné par un autre membre |
| Accessibilité du lieu | Fiche liée : niveau connu, source, signalements en cours | « Inconnu » reste inconnu ; la comparaison avec ses besoins n'est calculée que pour soi |
| Trajets | Proposer des places, chercher un trajet, voyager ensemble | Accord des deux personnes ; précisions visibles après accord seulement ; refus définitif |
| Partage choisi | Cinq rubriques facultatives, par groupe | Rien n'est prérempli ; aperçu exact et accord à chaque modification ; retrait en un appui |

## Interface
- Entrée directe depuis l'accueil (« Sortir à plusieurs ») au lieu de Profil → Freedom Together.
- Écran Together : prochaine sortie en tête, puis « À voir » (ce qui attend une réponse), groupes, amis.
- Action principale toujours en bas de l'écran, 56 dp ou plus. Aucun geste obligatoire (ni glisser, ni appui long). Les actions rares sont dans un menu à grandes lignes.
- Hors ligne : le dernier contenu reste affiché avec un bandeau et son heure. Un message non envoyé garde son texte ; le renvoyer ne crée pas de doublon.
- Accès retiré : le contenu affiché disparaît au premier rechargement (15 s au plus dans une discussion ouverte).

## Limites connues
- **Pas de notification push.** L'application interroge l'API chaque minute quand elle est active. Android peut la suspendre en arrière-plan : les nouveautés attendent alors dans Together. Un service de push (FCM ou équivalent) est un service externe, soumis à l'accord de luca.
- La discussion se met à jour toutes les 15 secondes, pas en temps réel.
- Dans un très petit groupe, les totaux d'un sondage ou d'une sortie peuvent laisser deviner un choix.
- Chiffrement au repos côté serveur, pas de bout en bout.
- UNLIMITED ne vérifie ni conducteur, ni véhicule, ni assurance, ni accessibilité d'un trajet.
- Un profil retiré par la modération peut être recréé : il manque des sanctions de compte et un recours.
- Avant toute ouverture publique : règles de communauté, protection des mineurs, durée de conservation des signalements, essais avec des personnes concernées.
- Aucun essai avec TalkBack, contacteur ou téléphone physique.
