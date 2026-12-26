# Protocole : valider les vraies notifications

À suivre une fois les fichiers Firebase fournis. Création du projet : [NOTIFICATIONS_PUSH.md](NOTIFICATIONS_PUSH.md).

**État actuel : aucune vraie notification n'a jamais été reçue.** Les essais automatiques parlent à un faux service Google, sur l'ordinateur. La grille plus bas est vide exprès : n'y écrire que ce qui a été vu sur un téléphone.

## Ce qu'il faut

- `google-services.json` (application Android `app.unlimited.unlimited`).
- La clé du compte de service. **C'est un secret** : seulement dans la variable `FCM_SERVICE_ACCOUNT` du serveur. Jamais dans le dépôt, un message ou une capture.
- Un serveur joignable en HTTPS, et l'accord de luca pour cet essai.
- Deux téléphones Android avec les services Google (A et B), ou un téléphone et un émulateur « Google APIs ».
- Deux comptes d'essai fictifs, adultes, en contact dans Together. En production, il faut aussi `TOGETHER_ENABLED=true` et deux comptes de modération.

## Préparation

1. Placer `google-services.json` dans `mobile/android/app/`. Vérifier avec `git status` qu'il n'apparaît pas : il est ignoré.
2. Construire et installer l'application sur A et B.
3. Sur le serveur, renseigner `FCM_SERVICE_ACCOUNT` (JSON sur une ligne, ou base64), puis redémarrer.
4. Noter la version de l'application, le modèle et la version d'Android.
5. Sur B : Together, « Notifications Together ». Le réglage « **Même quand UNLIMITED est fermée** » doit apparaître, désactivé. S'il manque : fichier absent de l'application, ou clé absente ou illisible sur le serveur.

## Essais

A écrit, B reçoit. Attendre jusqu'à 2 minutes avant de noter un échec. Entre deux essais, ouvrir la conversation sur B puis attendre 1 minute : une rafale non lue ne sonne qu'une fois par minute.

| N° | Faire | Attendu |
|---|---|---|
| 1 | B refuse l'accord, ferme UNLIMITED ; A écrit | Rien sur B |
| 2 | B accepte l'accord et la permission Android, ferme UNLIMITED ; A écrit | Une notification « Du nouveau dans Together » |
| 3 | Lire la notification sur l'écran verrouillé | Ni pseudo, ni groupe, ni message |
| 4 | Appuyer dessus | UNLIMITED s'ouvre |
| 5 | B laisse UNLIMITED ouverte ; A écrit | L'écran se met à jour, pas de notification Google en double |
| 6 | A écrit cinq messages de suite, B ne lit pas | Une seule sonnerie par minute, pas cinq |
| 7 | B active les heures calmes sur l'heure actuelle ; A écrit | Rien |
| 8 | B coupe « Messages privés » ; A écrit | Rien |
| 9 | B coupe le groupe commun ; A écrit dans le groupe | Rien |
| 10 | B se déconnecte ; A écrit | Rien |
| 11 | Un autre compte se connecte sur le téléphone B ; A écrit à l'ancien compte | Rien |
| 12 | B bloque A ; A essaie d'écrire | Rien |
| 13 | B passe en mode avion ; A écrit une fois ; B revient en ligne | Une notification au plus |
| 14 | B redémarre son téléphone, sans ouvrir UNLIMITED ; A écrit | Une notification |
| 15 | B désinstalle UNLIMITED ; A écrit deux fois à quelques minutes d'écart | L'envoi fonctionne pour A ; l'appareil est oublié du serveur (Google peut tarder à le déclarer disparu) |
| 16 | Retirer `FCM_SERVICE_ACCOUNT`, redémarrer | Le réglage disparaît ; messages et alertes application ouverte fonctionnent |
| 17 | Avec TalkBack, recevoir puis ouvrir la notification | Annoncée clairement, ouverture possible sans geste précis |
| 18 | Créer un rappel de planning, fermer l'application | Le rappel arrive, même sans Google |

Pendant les essais, regarder les journaux du serveur : ils ne doivent contenir ni pseudo, ni message, ni identifiant d'appareil.

Limite connue : si Google accepte l'envoi mais répond trop tard, la notification peut repartir une fois. La seconde remplace la première sur le téléphone.

## En cas d'échec

| Constat | À vérifier |
|---|---|
| Réglage absent | Fichier dans l'application, clé sur le serveur, services Google sur le téléphone |
| Accord accepté puis erreur | Réseau, nom du package, date et heure du téléphone |
| Rien n'arrive | Permission Android, économie de batterie de la marque, heures calmes, préférences, même projet Firebase pour les deux fichiers |
| Le serveur note un refus de clé | Clé révoquée ou d'un autre projet ; API Cloud Messaging désactivée |

Clé montrée par erreur : la révoquer dans la console Google, en créer une autre, remplacer la variable, redémarrer.

## Grille de résultats

Résultat : `Réussi`, `Échoué` ou `Non fait`. Laisser vide tant que l'essai n'a pas eu lieu.

Date : ........ Version de l'application : ........ Personne : ........
Téléphone A : ........ Téléphone B : ........

| N° | Résultat | Délai observé | Remarque |
|---|---|---|---|
| 1 | | | |
| 2 | | | |
| 3 | | | |
| 4 | | | |
| 5 | | | |
| 6 | | | |
| 7 | | | |
| 8 | | | |
| 9 | | | |
| 10 | | | |
| 11 | | | |
| 12 | | | |
| 13 | | | |
| 14 | | | |
| 15 | | | |
| 16 | | | |
| 17 | | | |
| 18 | | | |

**Décision** : notifications proposées aux testeurs seulement si 1 à 12, 16 et 18 sont réussis. Signature et date : ........
