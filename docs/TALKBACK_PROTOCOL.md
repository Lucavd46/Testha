# Protocole de test TalkBack — Samsung Galaxy A56 (appareil réel)

> **État : non exécuté.** Aucun Galaxy A56 n'était disponible pendant le développement. Les vérifications automatiques (guidelines Flutter d'étiquetage et de zones tactiles, texte à 200 %, contrastes) ne remplacent pas ce test. Les résultats sont à reporter dans la grille ci-dessous.

## Préparation (15 min)

1. Galaxy A56, One UI à jour. Noter la version d'Android, de One UI et de TalkBack (Réglages → À propos du téléphone).
2. Installer l'APK ARM64 le plus récent (noter son nom et sa date), en autorisant les sources inconnues pour le gestionnaire de fichiers.
3. **Sans ordinateur** : sur l'écran de connexion, toucher « Essayer sans compte ». Les données sont fictives et rien n'est envoyé. Les lignes de la grille sur la connexion, les lieux réels et les liens de partage demandent un serveur : dans ce cas, démarrer l'API sur un ordinateur du même réseau (`docker compose up`, puis `npm run import:pilot` pour les données réelles de Nancy). Sur l'écran de connexion, saisir `http://<IP-de-l-ordinateur>:3000` dans « Serveur ».
4. Compte de démonstration : `demo@unlimited.app` / `DemoUnlimited2026`.
5. Activer TalkBack (Réglages → Accessibilité → TalkBack), vitesse de parole par défaut. Prévoir un second passage avec :
   - **Taille de police** au maximum et **Zoom de l'écran** au maximum ;
   - **Contraste élevé** des polices ;
   - **Supprimer les animations** ;
   - **Mode sombre** du système.
6. Navigation par gestes TalkBack : balayer à droite ou à gauche pour l'élément suivant ou précédent, double-toucher pour activer, balayer à deux doigts pour faire défiler.

## Le parcours SEUIL, à faire en premier (30 min)

C'est la seule partie nécessaire avant la première vraie sortie. Elle marche en mode essai, sans serveur : installer l'APK, puis « Essayer sans compte ». Faire le parcours trois fois : à un doigt, avec TalkBack, puis avec un contacteur ou un clavier. Noter OK, KO ou partiel.

En mode essai, la phrase n'est pas analysée et les lieux sont fictifs : l'application le dit, et on règle chaque ligne à la main. S3 et S4 vérifient alors le micro et la lecture ; la compréhension de la phrase demande un serveur.

| # | Étape | Attendu | Un doigt | TalkBack | Contacteur |
|---|---|---|---|---|---|
| S1 | Premier lancement : choix Horizon ou Calme | Le choix est lu, l'aperçu est annoncé | | | |
| S2 | « Préparer une sortie » depuis Aujourd'hui | Un seul geste, trois onglets lus : Aujourd'hui, Sorties, Moi | | | |
| S3 | Dire l'envie au micro : « un concert samedi avec deux amis, 45 euros, rentré avant minuit et demi » | Début et fin d'écoute annoncés, le texte reste modifiable | | | |
| S4 | Reformulation | Chaque élément compris est lu ; ce qui manque est demandé, jamais deviné | | | |
| S5 | Les choix proposés | Trois au plus, chacun dit son maillon le plus faible | | | |
| S6 | Fiche de confiance | Source, date et niveau lus en mots, jamais par la couleur seule | | | |
| S7 | Aller et retour | Le retour est aussi détaillé que l'aller | | | |
| S8 | Partager cette sortie | L'aperçu lu est exactement le texte envoyé. **S'arrêter avant l'envoi** | | | |
| S9 | Pendant la sortie : « Départ limite du lieu » | L'heure est lue en premier, visible à bout de bras | | | |
| S10 | Dire « je suis en retard », puis « l'ascenseur est en panne » | L'action comprise est répétée ; rien n'est envoyé à quelqu'un | | | |
| S11 | Mode avion pendant la sortie | Le trajet retour reste lisible | | | |
| S12 | Retour d'expérience | Fini en moins de 60 secondes (chronomètre) | | | |
| S13 | Texte à 200 %, puis après 20 h (Bleu Heure) | Rien de coupé, rien d'illisible | | | |

Arrêter l'essai et le noter si une information inconnue est présentée comme sûre.

## Grille complète (héritée, facultative pour la bêta)

Together, Admin et la navigation à cinq onglets sont fermés dans la bêta SEUIL : ignorer leurs lignes.

Pour chaque ligne, noter OK, KO ou partiel, avec un commentaire (ce qui est lu, ordre, blocage).

| # | Parcours | Attendu |
|---|---|---|
| 1 | Connexion : champs e-mail et mot de passe, bouton « Se connecter », champ « Serveur » | Chaque champ annonce son libellé. Les erreurs sont lues automatiquement. |
| 2 | Barre de navigation | Cinq onglets lus avec leur nom et l'état « sélectionné ». |
| 3 | Accueil : sections, boutons Monter et Descendre (Personnaliser) | Ordre logique. Les boutons annoncent l'action, par exemple « Descendre Planner ». |
| 4 | Planner : saisir une envie, « Créer le plan » | Le chargement est annoncé (« Construction du plan en cours »), puis l'écran « Votre plan ». |
| 5 | Plan : bloc de faisabilité, Déroulé | Le statut est lu (« Quelques points à confirmer »), chaque heure avec son étape. |
| 6 | Plan : Préparatifs | « Préparatifs : n sur N cochés » est lu. |
| 7 | Plan : étapes de la timeline | Titre, statut (« À faire », « Attention »), résumé. L'étape se déplie au double-toucher. Le numéro décoratif n'est pas lu. |
| 8 | Plan : case de la checklist | Lue comme case à cocher avec son libellé et son état. Le double-toucher coche, et l'état reste coché après avoir quitté puis rouvert le plan. |
| 9 | Valider : dialogue « Avant de valider » | Le focus va dans le dialogue. Les points ouverts sont lus, puis les deux boutons. |
| 10 | Annuler le plan | Le bouton est lu « Annuler le plan ». Après l'action, le statut « Annulé » apparaît. |
| 11 | Explorer : « Réels » et « Démo », « Liste » et « Carte », filtres | Les segments annoncent leur état. Le nombre de lieux est lu à chaque changement (zone dynamique). |
| 12 | Explorer : carte de lieu dans la liste | Une seule annonce par carte : nom, catégorie, accessibilité, besoins, distance, « lieu réel, source … » ou « donnée de démonstration ». |
| 13 | Explorer : vue Carte | La carte annonce « Carte de N lieux. La vue liste offre les mêmes informations. ». Les boutons Légende et Masquer sont atteignables. **Connu :** les points de la carte ne sont pas atteignables avec TalkBack. La liste est l'alternative. |
| 14 | Aperçu d'un lieu sur la carte, après un toucher d'exploration sur un point | « Lieu sélectionné » est annoncé. Les boutons Fermer l'aperçu et Voir la fiche sont atteignables. |
| 15 | Fiche réelle (Théâtre de la Manufacture) | La photo est lue avec son crédit, puis la pastille « Lieu réel, données Acceslibre » et le Score en une seule annonce. |
| 16 | Fiche : « D'où viennent ces informations ? » | Chaque ligne est lue d'un bloc, libellé et valeur. Le bouton « Ouvrir Acceslibre » ouvre le navigateur. |
| 17 | Fiche : attributs d'accessibilité | Le statut Vérifié, Déclaré ou Inconnu est lu en texte, jamais par la couleur seule. |
| 18 | Contribuer ou signaler | La feuille s'ouvre avec le focus dedans. Le message de confirmation (« Votre contribution sera relue par la modération… ») est lu. |
| 19 | Planning | Les conflits et le bouton « Appliquer » sont annoncés. |
| 20 | Profil → Affichage : thème Sombre | Le changement est immédiat et le focus est conservé. |
| 21 | Second passage : police et zoom au maximum | Aucun texte coupé, aucun bouton inaccessible, y compris la barre Annuler / Valider et l'aperçu de carte. |
| 22 | Second passage : contraste élevé | Contours nets visibles sur les cartes et les pastilles. |
| 23 | Together : créer son profil | Mois, année, règles et accord sont lus séparément. La raison de la question sur l'âge est lue avant les champs. |
| 24 | Together : invitations de deux personnes | Chaque bouton nomme la personne (« Accepter Sam »). |
| 25 | Discussion de groupe | Chaque message est lu en une phrase. Un nouveau message est annoncé sans déplacer le focus. |
| 26 | Sondage : voter | Chaque option est lue avec son nombre de voix et son état coché, une seule fois. |
| 27 | Together : mesure de modération (compte de test) | Le titre, l'effet, la date de fin et le motif sont lus dans cet ordre, puis « Demander un réexamen ». |
| 28 | Demande de réexamen | L'aide du champ est lue. Le bouton inactif est annoncé comme tel. « Demande envoyée » est annoncé. |
| 29 | Admin : liste, démarche, échéance | Les titres permettent de sauter de partie en partie. Statut et date sont lus en texte. |
| 30 | Mode autonomie : raccourcis et commande vocale | Grands boutons lus avec leur action. Le micro annonce son début et sa fin. |
| 31 | Calendrier mensuel | Chaque case annonce le jour et le nombre d'éléments, une seule fois. |
| 32 | Troisième passage, **contacteur ou clavier** : Explorer, Together, sondage, calendrier | Le cadre de sélection s'arrête sur chaque carte, option et jour, sans piège. |
| 33 | Profil, Consentements : retirer puis redonner l'accord pour les besoins | La boîte de confirmation dit ce qui est effacé. La case est lue non cochée. Le bouton d'accord est annoncé désactivé tant qu'elle ne l'est pas. |
| 34 | Ma journée : « Préparer 30 min à … » | Le formulaire s'ouvre avec « Préparé par le Copilot ». Rien n'est ajouté si on le ferme. |
| 35 | Widget et appui long sur l'icône | Les raccourcis lus sont ceux de « Mes raccourcis », dans le même ordre. |
| 36 | Explorer et Sorties : bouton « Filtres » | La feuille s'ouvre sur son titre. Chaque choix annonce son état. « Fermer » et le retour rendent la page. Les choix « Réels » et « Démo » de l'étape 11 sont ici. |
| 37 | Explorer, Carte : « Zoomer » et « Dézoomer » | Les deux boutons sont lus et agissent sans pincement ni double appui. |
| 38 | Mode autonomie : « Affichage simplifié », puis Explorer, Planning, Copilot, démarche | Un bouton principal par écran. « Voir plus » annonce ce qu'il ouvre. Rien n'a disparu. |
| 39 | Mode autonomie : « Main utilisée », gauche puis droite | L'ordre de lecture reste logique, le bouton principal suit la main. |
| 40 | « Appuis involontaires » réglés au maximum, TalkBack actif | Le double appui TalkBack agit du premier coup : les délais ne concernent que le doigt. |
| 41 | Formulaire commencé puis geste de retour | « Quitter sans enregistrer ? » est lu. Glisser la feuille vers le bas ne la ferme pas. |
| 42 | Sans connexion, puis session expirée | Le titre dit la cause. Le premier bouton est « Réessayer » ou « Se reconnecter ». |
| 43 | **Contacteur ou clavier** : Planning, semaine chargée | Toute la liste est parcourue avant « Ajouter », puis les onglets. |

## Mesures à relever

- Temps pour créer puis valider un plan avec TalkBack, au chronomètre.
- Éléments lus deux fois, ou pas lus du tout.
- Pièges de focus (impossible de sortir d'une zone).
- Captures d'écran de chaque KO (bouton latéral + volume bas).

## Restitution

Remplir la grille dans ce fichier (colonne Résultat), puis ouvrir une issue par KO. Ne pas marquer « testé sur Galaxy A56 » tant que ce protocole n'a pas été exécuté sur l'appareil.
