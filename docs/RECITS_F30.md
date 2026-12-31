# F30 : trois récits complets

Joués avec des comptes neufs à chaque passage. Personnes, lieux, prix et messages fictifs. Horloge contrôlée côté serveur (`backend/tests/f30.stories.test.ts`) ; heure réelle de l'émulateur côté application (`mobile/integration_test/stories_test.dart`, lot `recits`).

## Récit 1 : deux heures libres, puis un empêchement

| | |
|---|---|
| **État initial** | Sacha, en fauteuil, 14 janvier 2027, 13 h 30. Noa est un contact accepté. Un musée fictif ouvert jusqu'à 20 h. |
| **Actions** | Chercher une idée de 16 h à 18 h, vérifier, garder, demander une aide à Noa, choisir l'entrée du jardin, valider, lire le widget. À 14 h 20 : annuler. |
| **Résultat** | Départ à 16 h 10, retour à 17 h 50. Après l'annulation : plus de sortie dans le planning, l'accueil, les prochaines étapes du widget ni les rappels. L'aide reste, signalée, jusqu'à ce que Sacha l'annule. Noa lit alors « annulée », sans motif. |
| **Objets écrits** | Un plan, trois éléments de planning (retirés à l'annulation), un besoin d'aide, une demande, une carte d'accès. |
| **Droits** | Un autre compte reçoit 404 en essayant d'annuler. Noa ne lit ni le musée, ni l'entrée, ni la note privée. |
| **Relance** | Annuler deux fois donne le même résultat. |
| **Limites** | L'application n'annule pas l'aide d'elle-même : quelqu'un s'est organisé. Elle ne prévient personne en dehors de l'application. |

## Récit 2 : un week-end à trois

| | |
|---|---|
| **État initial** | Alba, Bilal et Cléo dans un groupe. Alba a un voyage, une chambre et une demande d'assistance, privés. |
| **Actions** | Lire une réponse partielle, choisir un créneau sans la réponse de Cléo, noter que la porte ferme à 21 h, avancer la sortie, répartir 25,00 €, noter un plafond privé. |
| **Résultat** | Aller confirmé, retour en attente. Le retour de 22 h 30 n'est plus possible par cette porte, celui de 17 h l'est. Bilal doit redire oui. Parts : 8,34 €, 8,33 €, 8,33 €, soldes à zéro. |
| **Objets écrits** | Voyage, chambre, demande et carte d'accès d'Alba ; créneau, sortie et comptes du groupe ; plafond de Cléo. |
| **Droits** | Douze écrans relus par chacun des deux autres comptes : aucun mot privé d'Alba. Le taxi de Cléo n'est lu ni par Alba ni par Bilal. Les fiches privées répondent 404. |
| **Relance** | Même message collé deux fois, même dépense envoyée deux fois : une seule trace. |
| **Limites** | L'état de l'assistance vient d'un message collé par Alba ; l'application n'interroge aucun service. |

## Récit 3 : visiter un appartement, puis reprendre la main

| | |
|---|---|
| **État initial** | Mika a une fiche de logement, un dossier et une pièce. |
| **Actions** | Commencer la visite réseau coupé, application tuée par Android au milieu d'un nombre, reprendre, terminer, rétablir le réseau, préparer les questions, remplacer la pièce, retirer l'accès donné à une personne de confiance. |
| **Résultat** | La visite reprend à la question exacte, avec le chiffre commencé, puis part une seule fois. Les questions ne citent ni les mesures, ni le handicap. Le dépôt déjà noté garde l'ancienne pièce. Le lien retiré répond « 410 » sur la page et sur l'API. |
| **Objets écrits** | Une visite, une version de pièce, un partage. Aucun contenu de fichier n'est envoyé au serveur. |
| **Droits** | Un autre compte ne peut ni lire la fiche, ni retirer le partage. |
| **Relance** | La même visite envoyée deux fois compte une fois. |
| **Limites** | « Délégation » est ici un accès en lecture au planning, avec une date de fin : l'application ne permet pas d'agir à la place de quelqu'un. Ce qui a été lu, copié ou imprimé avant le retrait reste chez la personne, et l'écran le dit. |

## Défauts trouvés par les récits, et corrigés

1. **Aide oubliée** : après l'annulation d'une sortie, l'aide demandée restait prévue sans que rien ne le dise. La réponse à l'annulation, l'accueil et l'écran de l'aide le disent maintenant.
2. **Aide détachée** : une solution de repli validée laissait l'aide liée à l'ancienne sortie. Elle suit la nouvelle, si c'est le même jour.
3. **Aucun rappel de départ** : une sortie validée n'avait aucun rappel, contrairement aux autres rendez-vous. Elle en a un, avant le départ, au délai choisi par la personne.
4. **Annulation en un appui** : une sortie validée disparaissait sans confirmation. Un appui involontaire ne suffit plus.
5. **Copies déjà faites** : retirer un partage ne disait pas ce qui ne peut pas être repris.
6. **Un test qui ne vérifiait rien** : dans F25, le contrôle « pas de nom de pièce dans les rappels » lisait une réponse d'erreur. Il lit maintenant de vrais rappels.
7. **Un test fragile** : dans l'envoi de notifications, une acceptation immédiate pouvait passer avant l'envoi sur une machine chargée.
8. **Visite introuvable sans réseau** : trouvé sur l'émulateur, invisible en répétition locale. Après un arrêt de l'application en mode avion, la fiche et la visite étaient bien gardées, mais la liste « Mes logements » affichait « Pas de connexion » : aucun chemin n'y menait. La liste est maintenant gardée elle aussi, chiffrée, effacée à la déconnexion.
9. **Obstacle dit trop bas** : vu sur une capture de l'émulateur. Avec une porte de 72 cm pour 75 cm demandés, le haut du plan ne parlait que d'une information manquante. « Obstacle connu : porte assez large » vient maintenant en premier.
