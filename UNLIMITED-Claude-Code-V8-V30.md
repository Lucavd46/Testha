# UNLIMITED • Claude Code • Vagues 8 à 30

**Fil conducteur** — « Samedi, je veux aller au concert avec deux amis. J’ai 45 € et je veux être rentré avant 00 h 30. Si l’ascenseur tombe en panne, je fais quoi ? »

Place ce fichier à la racine de Lucavd46/Testha. Copie le prompt maître dans Claude Code. Les 23 sections numérotées sont aussi utilisables séparément avec ce fichier dans le contexte. Les numéros sont proposés pour cette feuille de route. Si le dépôt a avancé, conserve ses numéros et fais la correspondance.

## Prompt maître • Exécution autonome

Tu pilotes le développement d’UNLIMITED. Lis ce fichier en entier. Implémente les vagues 8 à 30 dans l’ordre en poursuivant tant que tu peux travailler. Commence dès maintenant par un parcours fonctionnel de bout en bout. Ne t’arrête pas à une analyse ou à un prototype. Tu peux prendre les décisions techniques locales et réversibles. Ne publie rien, ne contacte personne, n’engage aucune dépense et ne touche à aucune donnée de production.

La vague 15 sert de point de contrôle intermédiaire. Poursuis ensuite les vagues 16 à 30. Si une dépendance est indisponible, note le blocage, termine les parties indépendantes et reviens au premier test encore ouvert. Chaque vague peut aussi être lancée seule avec ce cadre commun. Pour une sélection ciblée, suis les numéros explicitement demandés et leurs seuls prérequis manquants.

Pour la première livraison, ouvre un plan existant, calcule la compatibilité du retour, explique le premier obstacle et propose une correction vérifiable. Au fil des vagues, relie les nouveaux parcours à cet écran et garde les autres modules optionnels. Ne crée pas un onglet par fonction.

1. Identifie la branche active, le commit, les modifications locales et les consignes applicables. Préserve les travaux en cours. Lis AGENTS.md, README.md, docs/VAGUE7.md, docs/SCENARIOS_FAUTEUIL.md, docs/AUDIT_UX_V7.md, TEST_REPORT.md et les documents plus récents. Vérifie le code, les routes et les tests avant de conclure qu'une fonction manque. Si la branche est ancienne, repère où sont les travaux récents sans écraser ni fusionner aveuglément. Pour chaque objectif déjà atteint, ajoute uniquement les tests ou améliorations utiles.
2. Respecte Flutter, Riverpod, go_router, MapLibre, Node, TypeScript, Express, Prisma et PostgreSQL selon les versions réellement installées. Réutilise les modèles, services, composants, permissions et conventions existants. Un seul calcul métier de référence. Si une version locale existe, vérifie sa parité avec des scénarios communs. Ne crée pas une application parallèle.
3. Tiens docs/CONTINUITE.md avec le commit de départ, les écarts constatés, chaque scénario, ses tests et la prochaine action exacte. Si tu disposes de sous-agents, confie-leur des périmètres indépendants après avoir défini les contrats. Garde un responsable unique des migrations, du routeur et des fichiers partagés. Sinon travaille en série.
4. Livrer chaque parcours depuis un vrai point d’entrée jusqu’à la persistance, la relecture et la modification. Couvrir API, validation, droits, schéma et migration additive si nécessaire, OpenAPI, client typé, interface, erreurs, cache, tests et documentation. Utiliser uniquement des bases de développement et de test isolées. Tester la mise à niveau depuis la version précédente. Prévoir le retour arrière sans suppression de données.
5. Conserver l’identité de l’application et ses onglets. Français naturel, boutons précis, prochaine action visible, détails à la demande. Aucune action essentielle uniquement par carte, glissement, appui long ou minuterie. Cibles de 48 dp minimum, focus visible, ordre logique, annonces sémantiques, option mouvements réduits et texte à 200 %. Prévoir chargement, vide, contenu ancien, refus de permission, erreur, nouvelle tentative et brouillon conservé.
6. Séparer strictement réel, déclaration personnelle et démo. Pour chaque fait déterminant, afficher source, date et limites. Ne jamais présenter comme confirmé un critère indispensable inconnu. Une donnée contradictoire exige une vérification. Pas de réservation, publication, partage, message ou changement de routine automatique. Les contraintes personnelles restent privées. Respecter retrait du consentement, effacement des caches, révocation, expiration et déconnexion. Aucune donnée sensible dans les journaux, notifications par défaut, captures ou services IA externes.
7. À chaque vague, exécute les tests ciblés puis les contrôles du dépôt. Corrige les régressions avant de poursuivre. Si un service externe manque, conserve un mode local utile et indique la limite. Si un blocage ne concerne qu’un scénario, avance sur les autres. Ne déclare jamais un test réussi sans exécution. Termine par la recette de la vague 15.

## Prompt 8 • Est-ce que je peux vraiment y aller ?

Étends Freedom Planner et Move pour calculer l’aller et le retour porte à porte. Sur la fiche d’un événement ou d’un lieu, ajoute « Vérifier ma sortie ». Conserve l’identifiant exact sélectionné. Permets de préciser le temps domicile–arrêt dans chaque sens sans donner d’adresse, le temps d’installation, les correspondances, la marge, l’heure limite d’arrivée à destination et celle du retour chez soi. Distingue inconnu et zéro. Demande uniquement les données manquantes nécessaires.

Construis une chronologie datée avec segments et temps d’attente. Utilise les calendriers de service, le fuseau local, les horaires au-delà de minuit et les changements d’heure. Vérifie chaque contrainte impérative avant de classer les solutions par préférences. Compare jusqu’à trois propositions réellement distinctes. Montre le départ conseillé, la dernière heure pour quitter la salle, l’arrivée chez soi, la marge, le coût connu et les éléments manquants. Explique chaque refus et propose une modification à prévisualiser. Ne déplace aucune routine prescrite.

**Recette déterministe** — Crée une fixture fictive Europe/Paris. Samedi, sortie de salle à 23 h 45, 10 min jusqu’à l’arrêt, bus à 23 h 58, arrivée dimanche à 00 h 12, 12 min jusqu’à chez soi. Afficher 00 h 24 et 6 min de marge avant 00 h 30. Avec un seuil de confort de 10 min, signaler 4 min manquantes. Avec 20 min de dernier trajet, afficher 00 h 32 et un dépassement de 2 min. Avec une rampe inconnue, maintenir « À confirmer » même si les horaires passent. À Lyon sans données TCL, ne jamais inventer un bus.

## Prompt 9 • Lever les incertitudes avant de partir

Depuis le résumé du plan, rends chaque « À confirmer » actionnable. Décompose entrée, largeur utile, marche ou seuil, ascenseur, emplacement fauteuil, accompagnant, sanitaires et embarquement selon les besoins choisis. Permets des dimensions facultatives avec unités explicites et des critères impératifs ou souhaitables. Ne déduis pas la compatibilité d’une simple mention PMR.

Ajoute « Que demander au lieu ? ». Génère trois questions prioritaires liées aux incertitudes, un texte modifiable et copiable, et un accès au contact officiel si disponible. Permets de noter une réponse privée, sa date, sa portée et sa durée de validité. Une confirmation pour le concert de samedi ne vaut pas pour toute l’année. Sépare billets, demande de place PMR et place confirmée. Propose un rappel local facultatif en cas de réponse attendue. Aucune transmission sans action explicite.

**Recette** — Porte déclarée de 72 cm pour un minimum demandé de 75 cm, afficher le blocage même avec de bons avis. Une entrée secondaire confirmée doit apparaître avec ses propres conditions. Tester l’expiration, deux sources opposées, une salle sans contact et la suppression d’une note. Vérifier depuis un second compte que la note reste privée.

## Prompt 10 • Pendant la sortie, gérer l’imprévu

Crée un mode « En sortie » depuis le plan validé et l’accueil le jour J. Présente une action principale, l’étape actuelle, la suivante, la marge retour et un accès permanent à « Rentrer maintenant ». Permets progression manuelle, retour à l’étape précédente et reprise après fermeture. Pas de GPS obligatoire.

Ajoute « J’ai un imprévu » avec retard de 5, 15 ou 30 minutes ou durée libre, bus manqué, ascenseur indisponible, accompagnant absent et fin anticipée. Recalcule uniquement la suite. Exclus la ressource indisponible de toutes les alternatives. Présente l’ancien et le nouveau plan avec écarts de temps, coût, accessibilité et actions à refaire. Ne remplace le plan qu’après validation. Garde une version précédente restaurable après nouvelle vérification. Si aucune solution n’est documentée, affiche les inconnues, les coordonnées déjà enregistrées et les actions manuelles possibles.

Programme des rappels locaux facultatifs pour les échéances calculées. Distingue rappels horaires et incidents effectivement reçus. N’annonce aucune surveillance en temps réel sans source active. Annule les anciens rappels à chaque replanification, annulation et fin de session.

**Recette** — Reprendre la fixture 8 avec 15 min de retard. Le bus de 23 h 58 disparaît. Tester une alternative plus chère, une alternative qui réutilise l’ascenseur en panne, puis aucune solution. En mode avion, conserver les étapes autorisées, dater les données et empêcher toute fausse confirmation. Vérifier qu’un double appui ne crée qu’une révision.

## Prompt 11 • Organiser une sortie à plusieurs

Étends Together avec un groupe privé lié au plan. L’organisateur propose deux horaires ou lieux. Chaque invité peut voter, décliner, indiquer un point de rendez-vous acceptable et se proposer pour une tâche. Gère les rôles organisateur, participant et lecteur. Réutilise les règles d’âge, blocage et modération existantes. Liens limités dans le temps, révocables, avec aperçu avant partage et adhésion explicite.

Calcule la faisabilité individuelle en privé. Partage uniquement les disponibilités que chacun choisit de rendre visibles. Interdis les déductions via les réponses API, exports et notifications contenant le motif d’un refus. En cas de conflit, suggère un autre créneau. Une majorité ne lève pas une incompatibilité. Une absence de réponse ne vaut jamais accord. Ajoute la répartition des tâches, l’acceptation, le désistement et les tâches à réattribuer. Après changement important, redemande confirmation aux personnes concernées.

**Recette** — Trois comptes fictifs, un seul horaire commun, un désistement et deux votes simultanés. Un participant ne peut ni modifier le plan maître ni lire les seuils privés. Vérifier départ du groupe, lien expiré, membre bloqué et révocation depuis un autre appareil. Signaler les limites des copies déjà téléchargées hors ligne.

## Prompt 12 • Trouver une sortie qui rentre dans ma journée

Dans Explorer et l’accueil, ajoute « J’ai du temps maintenant » et « Ce week-end ». À partir du prochain engagement, du budget restant, du temps de trajet accepté et de la disponibilité des aides déclarées, propose jusqu’à trois idées faisables ou à vérifier. Réutilise les calculs des vagues 8 à 10. Prévois départ manuel, favoris, comparaison en liste, carte facultative et possibilité d’écarter un résultat avec raison modifiable.

Détaille prix du billet, accompagnant, aller, retour, frais et réserve facultative. Manipule les montants en centimes. Une dépense inconnue ne vaut jamais zéro. Si les montants connus dépassent déjà le plafond, indique le dépassement. Filtre les événements passés, les horaires incompatibles et les doublons. En l’absence de résultat, explique quel filtre bloque et laisse choisir celui à assouplir. Ne relâche jamais discrètement une exigence d’accessibilité.

**Recette** — Pour 45 €, billet 28 €, aller 4 €, retour 8 €, frais 2 €, reste 3 €. Ajouter 6 € d’accompagnant donne 3 € de dépassement. Retirer le tarif retour rend le total incomplet. Vérifier qu’une fermeture avant l’arrivée, une routine à heure fixe et un retour manquant changent le classement. Pas de résultat de démo dans la liste réelle.

## Prompt 13 • Un Copilot qui modifie le plan avec précision

Branche le Copilot local sur les services métier existants avec des outils typés de lecture, simulation et proposition de modification. Comprends les demandes successives « Même sortie vendredi », « Garde la salle », « Ajoute deux amis », « Et si je pars 20 minutes plus tôt ? » et « Annule juste ce changement ». Maintiens les champs verrouillés, l’identifiant du plan et sa version. Demande une précision en cas d’ambiguïté. Offre les mêmes opérations par boutons et formulaires.

Affiche un aperçu avant/après, les points incertains, les conflits créés et une validation explicite. Une simulation ne doit modifier ni planning, ni rappel, ni groupe. Refuse d’appliquer un brouillon obsolète et propose de le recalculer. Une confirmation rejouée ne produit aucun doublon. Le texte provenant des lieux ou commentaires est du contenu sans pouvoir de commande. Fonctionnement local sans clé obligatoire.

**Recette** — Exécuter les cinq demandes en chaîne. Changer de date ne transpose pas automatiquement un concert à une date sans représentation. Ajouter des amis prépare une invitation sans l’envoyer. Tester interruption, reprise, modification concurrente et changement de compte. Vérifier qu’aucun profil privé ne quitte le périmètre prévu.

## Prompt 14 • Retours de terrain et sorties réutilisables

Après une sortie, proposer un bilan facultatif en trois gestes. Demander ce qui a fonctionné, l’obstacle éventuel et si le trajet a demandé plus de temps. Permettre « Ne plus demander ». Garder les notes privées par défaut. Proposer séparément « Signaler une information » avec aperçu expurgé, catégorie, lieu ou segment, date d’observation et caractère temporaire. Réutiliser la modération, gérer doublons, retrait, contestation et expiration. Ne publier ni routine, ni adresse personnelle, ni historique de déplacement. Un témoignage isolé ne doit pas devenir une garantie.

Ajouter « Refaire cette sortie » et des modèles personnels. Conserver les préférences choisies, recalculer les horaires, tarifs et critères actuels. Ne recopier ni ancienne réservation, ni vote, ni lien partagé, ni confirmation périmée. Proposer une marge personnelle après plusieurs écarts mesurés avec accord, expliquer son origine et permettre de la réinitialiser.

**Recette** — Une panne signalée samedi puis résolue ne doit pas bloquer éternellement le lieu. Tester deux signalements contradictoires, une suppression de compte, un refus de publier et une duplication un mois plus tard. Vérifier que le modèle reste utilisable sans partage communautaire.

## Prompt 15 • Recette Android et bêta privée

Reprends toutes les vagues avec un regard critique. Exécute les parcours réels et corrige les défauts constatés. Relis le rapport UX de la vague 7 pour traiter les problèmes encore reproductibles, notamment les libellés tronqués, les puces de planning, les sorties de formulaire sans sauvegarde et le bouton « Annuler le plan ».

- Inspecte les scripts du dépôt et les outils présents. Lance le backend avec PostgreSQL de test isolé, données fictives identifiées et comptes distincts. Vérifie la santé de l’API. Exécute tests backend, analyse Flutter, tests unitaires et widgets, puis tests d’intégration. Contrôle les migrations et le lancement après mise à niveau.
- Utilise réellement un émulateur Android. Vérifie adb devices et flutter devices, démarre un AVD disponible ou crée un AVD de test si le SDK et l’environnement le permettent. Utilise la configuration API locale du dépôt, généralement 10.0.2.2:3000. Exécute mobile/integration_test/wheelchair_journey_test.dart s’il existe, puis ajoute les parcours manquants. Si l’émulateur local est indisponible, prépare ou réutilise un job CI Android exécutable sans secret. Distingue job écrit, lancé et réussi. Ne présente pas des captures web comme Android.
- Teste au minimum un écran de 360 dp et un profil 1080 × 2400, texte 100 % et 200 %, thème sombre si disponible, navigation retour, clavier ouvert, refus de notifications, mode avion, processus tué puis relancé, double appui et session expirée. Vérifie les libellés avec les tests Semantics. Consigne séparément les vérifications manuelles TalkBack, contacteur physique et utilisateur réel qui restent à faire.
- Exécute le récit complet du concert avec retour le lendemain, réponse du lieu, vote, incident, changement approuvé, rappel unique, reprise hors ligne et bilan. Puis refais-le avec un compte sans consentement, un trajet inconnu et une invitation révoquée. Vérifie l’absence de fuite entre comptes après reconnexion.
- Livre les captures Android authentiques et anonymisées par étape, les logs utiles expurgés, les commandes, les résultats chiffrés, la version de l’émulateur et le commit testé. Produis une galerie HTML légère consultable sur mobile et un APK de test si la compilation réussit. Indique les dépendances serveur de cet APK. Ne publie rien.
- Classe les défauts par gravité. Considère comme bloquants toute fuite de données, toute confirmation injustifiée d’accessibilité, toute action externe non consentie et tout retour impossible affiché comme faisable. Donne un verdict motivé pour la bêta privée, avec les limites restantes. Corrige, relance et actualise docs/CONTINUITE.md.

## Prompt 16 • Organiser l’aide humaine sans perdre la main

Depuis Planning, permettre de demander une aide ponctuelle ou récurrente à une personne de confiance. Indiquer une plage horaire, une durée, une tâche facultative et le délai de réponse. Donner le choix entre noter une aide déjà convenue et solliciter un membre inscrit. Une demande en attente laisse le créneau à couvrir. Le destinataire peut accepter, décliner ou proposer un autre horaire. L’utilisateur décide si la proposition décale son départ.

Gérer une exception à une série sans toucher aux semaines suivantes. Afficher les trous de couverture et les chevauchements. En cas de désistement, proposer un remplaçant choisi par l’utilisateur, après aperçu des seules informations utiles. Éviter la diffusion en groupe. Séparer la personne qui aide de celle qui administre le compte.

Recette à deux comptes. Créer une aide chaque vendredi, déplacer uniquement le deuxième vendredi, retirer l’accès de l’intervenant et vérifier son ancien lien. Deux acceptations concurrentes pour la même place doivent aboutir à une seule affectation, avec une réponse claire au second destinataire.

## Prompt 17 • Trouver un créneau commun en préservant les agendas

Dans Together, ajouter « Quand est-ce qu’on peut tous sortir ? ». Chaque membre choisit ses créneaux, ses limites de trajet et les dates auxquelles sa réponse s’applique. Permettre une saisie manuelle sans permission calendrier. Si un calendrier local est utilisé, calculer les disponibilités sur l’appareil et montrer les plages proposées avant partage. Ne transmettre ni noms des événements, ni domiciles, ni motifs de refus.

Comparer jusqu’à trois propositions en expliquant les compromis. Distinguer « tout le monde a répondu », « réponse attendue » et « aucun créneau commun ». Prévoir les invités indispensables et facultatifs. Avant confirmation, revérifier les réponses et proposer une nouvelle consultation si le créneau a changé.

Recette. Trois membres, une réponse absente, une plage après minuit et un changement d’heure. Vérifier qu’un événement privé n’apparaît ni dans la réponse API du groupe ni dans les notifications. Retirer un membre puis recalculer.

## Prompt 18 • Sortir spontanément avec un temps limité

Depuis Accueil, ajouter une action configurable « J’ai deux heures ». Demander uniquement ce qui manque pour calculer la fenêtre disponible. Autoriser un point de départ manuel et un point de retour différent. Déduire préparation, aller, attente, durée minimale sur place, retour et marge. Afficher l’heure limite pour repartir, l’heure prévue de retour et le temps réellement disponible sur place.

Proposer des options distinctes selon les données disponibles, avec liste accessible, budget restant et explication des exclusions. Permettre de changer une seule hypothèse et voir immédiatement ce que cela débloque. Aucune obligation de position GPS. Transformer le choix en plan modifiable sans ressaisie.

Recette. De 16 h à 18 h, avec 10 minutes de préparation, 20 aller, 15 d’attente, 25 retour et 10 de marge, il reste 40 minutes. Une activité de 45 minutes est exclue. Avec un retour inconnu, isoler la proposition parmi celles à vérifier.

## Prompt 19 • Préparer un week-end dans une autre ville

Étendre le plan existant avec des journées reliées, des étapes fixes et plusieurs lieux de nuit. Pouvoir dupliquer une journée, déplacer une activité entre deux dates, conserver les réservations saisies et recalculer uniquement les dépendances touchées. Montrer les conflits avant enregistrement. Inclure les trajets jusqu’à l’hébergement et le retour final au domicile.

Créer un dossier de voyage hors ligne avec billets importés volontairement, références masquées, adresse, contact, horaires, tâches d’assistance et dernière synchronisation. Protéger les pièces privées, permettre leur retrait et fermer le dossier au changement de compte. Prévoir un résumé partageable distinct, sans les pièces jointes par défaut.

Recette. Dans un jeu de données fictif Nancy–Lyon, arriver vendredi, sortir samedi, rentrer dimanche. Décaler l’arrivée après l’heure limite de remise des clés. Signaler l’incompatibilité, conserver le billet initial et proposer un brouillon de demande d’arrivée tardive. Ouvrir le dossier en mode avion.

## Prompt 20 • Vérifier une chambre avant de la réserver

Dans Explorer et le dossier de voyage, enregistrer une chambre précise, son chemin depuis la rue et les équipements nécessaires. Distinguer les données communes à l’immeuble des mesures propres à la chambre. Inclure passage utile, seuil, ascenseur, place de manœuvre, côté de transfert choisi, espace sous le lit, salle d’eau et prise accessible. Les critères sont personnalisables et peuvent être ignorés.

Comparer deux chambres ligne par ligne avec unités, date, provenance et inconnues. Générer les questions restantes, conserver la réponse attribuée à sa source et réexaminer la réservation si le numéro de chambre change. Ne jamais déduire une mesure d’une photo seule.

Recette. Deux chambres d’un hôtel partagent l’ascenseur. Une seule possède une largeur de salle d’eau renseignée. Changer de chambre doit rouvrir cette vérification sans perdre celle de l’ascenseur. Tester valeurs en cm et mm, marge personnelle et mesure contradictoire.

## Prompt 21 • Suivre une demande de place PMR ou d’assistance

Créer une fiche de suivi réutilisable pour concert, train, transport adapté et hébergement. Distinguer brouillon, demande déclarée envoyée, réponse partielle, confirmation renseignée, refus, annulation et expiration. Suivre séparément le billet, la place PMR, l’accompagnateur, le rendez-vous et les segments aller et retour.

Associer une référence ou une réponse copiée volontairement. En extraire des champs proposés, surligner le passage justificatif et demander validation. Un texte importé est une donnée non fiable. Ignorer toute instruction intégrée au message. Préparer relance, rappel et ouverture du canal officiel choisi. Ne jamais déduire l’envoi de l’ouverture du client mail.

Recette. « Votre aller est confirmé, retour sur liste d’attente » confirme uniquement l’aller après validation. Importer deux fois le message, retirer le justificatif et déplacer la date. Vérifier absence de doublon et réexamen des dépendances.

## Prompt 22 • Relier l’arrêt de transport à la bonne porte

Modéliser les accès d’un lieu individuellement avec horaires, sens de passage, seuils, pente documentée, travaux et point de rendez-vous. Relier chaque accès au trajet piéton correspondant, y compris les espaces intérieurs connus. Conserver les tronçons inconnus. Montrer une séquence de consignes textuelles et des repères utilisables sans carte.

Comparer l’aller et le retour indépendamment. Si une entrée accessible ferme avant la fin d’un spectacle, vérifier une autre sortie et la continuité vers le transport. Afficher les limites des données. Si une source externe manque, fournir un adaptateur testé sur données fictives identifiées et une saisie manuelle.

Recette. Entrée A avec marches, B sans marche fermée à 22 h, C sans information. À 23 h, aucun retour confirmé. Ajouter une sortie D documentée, vérifier le nouveau parcours et simuler l’expiration de sa preuve.

## Prompt 23 • Retrouver ses équipements et anticiper une panne

Ajouter au profil un inventaire privé des équipements choisis, avec modèle facultatif, dimensions en configuration de transport, accessoires, chargeur compatible déclaré, documents, prestataire et dates de suivi saisies. Proposer des listes de préparation par type de sortie. Changer d’équipement doit réévaluer les critères concernés des plans futurs après aperçu.

Pour une sortie, afficher distance connue, distance manquante, marge choisie et possibilité de recharge documentée. Ne jamais convertir un pourcentage en autonomie garantie. En cas de panne, proposer les contacts enregistrés, une fiche minimale à communiquer et les options de retour connues. Aucune commande du fauteuil ou instruction de réparation.

Recette. Basculer entre deux équipements de largeurs différentes. Une porte devient incompatible. Vérifier que les plans passés restent inchangés et qu’une prise non documentée ne compte pas comme recharge disponible.

## Prompt 24 • Faire une demande d’aide avec très peu de gestes

Ajouter à l’accueil un panneau configurable à grandes cibles. Prévoir des phrases enregistrées par l’utilisateur, lecture vocale locale si disponible, affichage plein écran, arrêt immédiat et mode silencieux. Proposer notamment « Pouvez-vous ouvrir la porte ? », « Laissez-moi le temps de répondre » et une phrase libre. Donner accès aux favoris hors ligne et permettre le réordonnancement sans glisser.

Pour joindre un proche, afficher le destinataire, le texte et la position facultative avec sa précision avant l’ouverture du canal. Séparer lecture à voix haute, préparation et envoi. Aucun partage permanent, aucune promesse de secours. Prévoir retour rapide à l’écran précédent et masquage des informations privées.

Recette. Sans réseau, sans GPS et sans moteur vocal, afficher une phrase favorite en deux activations depuis l’accueil configuré. Avec lecteur d’écran, éviter les annonces en double. Un retour arrière avant partage ne crée aucun envoi.

## Prompt 25 • Construire un dossier administratif réutilisable

Depuis Démarches, créer une checklist par dossier avec pièces, dates de validité renseignées, étapes, preuves de dépôt, échéances et rappels. Une même pièce peut servir à deux dossiers. Conserver la version utilisée au dépôt et permettre de retirer les copies selon les choix de l’utilisateur. Distinguer une liste personnalisée d’une liste officielle datée.

Importer localement une pièce choisie, proposer un classement et demander confirmation des champs extraits. Permettre un parcours sans OCR ni service externe. Prévisualiser exactement les pages et champs avant export. Prévoir déverrouillage local accessible, suppression et gestion d’une permission révoquée. Aucune pièce dans les traces ou les notifications.

Recette. Deux dossiers utilisent la même pièce. La remplacer dans celui en préparation sans altérer l’historique de celui déposé. Tester un PDF illisible, une date ambiguë, l’annulation de l’export et l’absence de justificatifs dans la session suivante.

## Prompt 26 • Comparer des logements pendant une visite

Proposer un carnet privé de recherche. Ajouter une annonce manuellement ou par partage volontaire de texte. Séparer prix, charges, disponibilité, trajet vers les destinations favorites, accès au bâtiment, pièces et points à mesurer. Ne pas charger automatiquement une URL reçue. Réutiliser les critères de chambre et d’accès.

Fournir un mode visite hors ligne avec une question à la fois, notes facultatives, photos privées et reprise exacte après fermeture. Comparer les logements selon les indispensables de l’utilisateur. Montrer les raisons de chaque exclusion, les travaux envisagés et les questions à poser au bailleur. Un critère bloquant reste visible quel que soit le prix.

Recette. Visiter trois logements fictifs, dont un sans mesure d’ascenseur et un avec marche bloquante. Filtrer par montant mensuel, modifier la largeur requise puis exporter uniquement les questions du logement choisi, sans ses notes privées.

## Prompt 27 • Partager les frais d’une sortie équitablement

Étendre Together avec dépenses prévues et réelles, parts égales, montants personnalisés, exemptions et avances. Calculer en unités monétaires entières avec règle d’arrondi déterministe et somme exacte. Séparer frais individuels privés et dépenses de groupe. Montrer avant validation qui verra le montant. Garder les remboursements déclaratifs, sans transaction bancaire.

Autoriser corrections traçables, annulation et retrait d’un participant sans réécrire silencieusement les comptes déjà approuvés. Signaler les devises différentes sans les additionner en l’absence de conversion explicite.

Recette. Répartir 10 € à trois en 3,34 €, 3,33 € et 3,33 €. Ajouter un accompagnateur exonéré, enregistrer une avance, rejouer une requête et vérifier la somme des soldes à zéro. Un membre ne doit pas voir le plafond personnel d’un autre.

## Prompt 28 • Rendre le planning utilisable depuis Android

Proposer un widget configurable « Prochaine étape » avec heure, raccourci vers le plan et dernière mise à jour. Ajouter une variante discrète qui masque lieu et motif. Créer un raccourci vers le panneau de communication et un autre vers la sortie active. Les liens doivent fonctionner au démarrage à froid comme à chaud, avec contrôle du compte et des droits.

Ajouter un export calendrier volontaire par événement, avec prévisualisation du texte, fuseau, identifiant stable et possibilité d’exclure les détails privés. Distinguer export ponctuel et synchronisation véritable. Ne pas exiger d’accès à tout l’agenda pour un simple export.

Recette. Déplacer une sortie après minuit, changer de fuseau, annuler, redémarrer puis se déconnecter. Le widget doit cesser d’afficher les informations précédentes. Un ancien raccourci ne doit jamais ouvrir le plan d’un autre compte.

## Prompt 29 • Utiliser le Copilot pour plusieurs actions liées

Faire comprendre « Décale le restaurant de 30 minutes, garde mon retour et prépare un message pour le groupe ». Traduire en opérations typées, montrer l’avant/après, les éléments verrouillés et les conséquences indirectes. L’utilisateur peut décocher une action et obtenir un nouveau calcul. Réutiliser le moteur de planification et les contrôles de droits côté serveur.

Associer chaque proposition à une version du plan. Si un autre membre le modifie, présenter la différence et faire reconfirmer. Enregistrer les changements internes compatibles dans une transaction. Garder les messages à l’état de brouillon, avec validation distincte. Prévoir un mode formulaire équivalent si le modèle est indisponible.

Recette. Une modification ferait manquer le dernier trajet. Proposer une durée plus courte ou l’abandon du décalage. Simuler deux validations simultanées, une coupure après écriture et une annulation. Aucun doublon, aucun envoi, aucune perte d’une modification tierce.

## Prompt 30 • Prouver que tout fonctionne ensemble

Exécuter trois récits complets avec comptes de test isolés et horloge contrôlée. Pour chaque récit, documenter état initial, actions, résultat observé, objets écrits, droits, relance et limites.

1. Un étudiant dispose de deux heures. Il trouve une activité, obtient une aide, choisit une entrée, ouvre le widget puis doit annuler. Vérifier disparition des rappels et cohérence des vues.
2. Trois amis organisent un week-end avec chambre et assistance au retour. Une réponse partielle arrive, l’accès ferme, le groupe modifie le plan et répartit les frais. Vérifier qu’aucun détail privé ne traverse les comptes.
3. Une personne visite un appartement sans réseau, reprend sa fiche après arrêt du processus, remplace une pièce, génère ses questions et retire une délégation. Vérifier que le destinataire perd l’accès serveur et que les limites des copies déjà exportées sont expliquées.

Ajouter tests de propriétés pour les intervalles de temps et les centimes, tests de contrats API, migrations sur données synthétiques, tests de widgets et parcours Android. Mesurer les temps avant et après sur le même appareil. Documenter les écarts et supprimer les régressions reproductibles. Ne qualifier aucune fonction de validée sur matériel si seul un émulateur a servi.

Livrer une matrice par exigence reliant code, test, preuve et statut. Fournir l’APK de test si compilé, les paramètres nécessaires au serveur local, une galerie légère sans données personnelles et un guide de cinq minutes. Indiquer clairement les services qui exigent des accès supplémentaires. Ne pas publier.

## Prompt de reprise • Après interruption

Relis ce fichier et docs/CONTINUITE.md. Compare les affirmations au code, à git status et aux dernières preuves de tests. Reprends au premier scénario incomplet, sans écraser les travaux présents ni réinitialiser la base. Termine le parcours, vérifie-le, puis enchaîne les vagues restantes. Si une clé ou un appareil manque, avance sur tout ce qui reste testable et garde une liste précise des vérifications impossibles. À la fin, explique en français ce que je peux essayer, depuis quel écran et avec quel résultat attendu.
