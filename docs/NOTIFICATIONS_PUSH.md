# Notifications push (Google FCM)

Préparées le 25 décembre 2026, après l'accord de luca (« Go »). **Inactives aujourd'hui** : aucun projet Firebase n'existe, donc aucun appel à Google et aucun réglage visible dans l'application.

## Ce que ça change pour la personne

- Sans push, les alertes Together arrivent seulement quand UNLIMITED est ouverte ou vient de passer en arrière-plan.
- Avec push, un réglage apparaît dans « Notifications Together » : **« Même quand UNLIMITED est fermée »**. Il est désactivé par défaut et demande un accord qui explique le passage par Google.
- Les rappels du planning et des démarches ne changent pas : ils sont programmés sur le téléphone, sans Google.

## Ce que Google reçoit

| Envoyé | Jamais envoyé |
|---|---|
| Un identifiant de cet appareil, créé après l'accord | Pseudo, nom de groupe, titre, texte d'un message |
| L'heure d'envoi | Besoins, planning, démarches |
| Le texte fixe « Du nouveau dans Together » | E-mail ou identifiant du compte |

Le fait d'utiliser UNLIMITED, une application pour personnes en situation de handicap, peut lui-même renseigner Google. L'accord est donc séparé et le réglage facultatif. À faire relire avec le reste de l'[AIPD](AIPD_BROUILLON.md).

## Quand une notification part

Après un message, une invitation, une sortie, un sondage ou une demande de trajet, le serveur refait le calcul de l'écran d'activité pour chaque destinataire. Il n'envoie rien si la personne ne verrait rien de nouveau : type désactivé, groupe coupé, personne bloquée, heures calmes (à son heure), accès suspendu, âge ou règles à confirmer. Une rafale de messages non lus ne sonne pas plus d'une fois par minute.

L'appareil est oublié à la déconnexion, à la suppression du compte, quand la session expire (30 jours sans ouvrir l'application), quand Google le déclare disparu, ou quand un autre compte se connecte dessus.

## Étapes pour luca

Rien à payer : Cloud Messaging fait partie de l'offre gratuite « Spark ». Ne pas passer à l'offre « Blaze ».

1. Ouvrir <https://console.firebase.google.com>, se connecter avec un compte Google, puis créer un projet, par exemple « UNLIMITED ».
2. Refuser Google Analytics et Gemini quand la console les propose : l'application n'en a pas besoin.
3. Sur la page du projet, ajouter une application **Android**. Nom du package : `app.unlimited.unlimited` (à recopier exactement).
4. Télécharger `google-services.json` et l'envoyer dans le fil du projet. Ce fichier n'est pas un mot de passe, mais il reste hors du dépôt public.
5. **Plus tard, quand un serveur existera** : Paramètres du projet, onglet « Comptes de service », « Générer une nouvelle clé privée ». Ce second fichier **est un secret** : ne l'envoyer ni dans le fil ni sur GitHub. Le coller seulement dans la variable `FCM_SERVICE_ACCOUNT`, chez l'hébergeur.

## Technique

- Serveur : `backend/src/modules/push/`. `FCM_SERVICE_ACCOUNT` accepte le JSON ou sa version base64. Vide ou illisible : push désactivé.
- Application : `mobile/lib/core/notifications/push.dart`. `google-services.json` se place dans `mobile/android/app/` (ignoré par git). Sans lui, l'application se construit et fonctionne normalement.
- Identifiants d'installation Firebase (FID) et non anciens jetons, que Google déclare obsolètes. L'identifiant est chiffré en base.
- `firebase_messaging` reste en 17.0.x : les versions suivantes demandent Flutter 3.44 ou plus.

## Vérifié et non vérifié

- Vérifié : tests automatiques avec un faux service Google ; construction de l'APK avec et sans fichier de configuration (fichier fictif).
- **Jamais vérifié** : réception d'une vraie notification sur un téléphone, faute de projet Firebase. C'est la première chose à essayer après l'étape 4 et l'étape 5.
- Un téléphone sans les services Google ne reçoit pas ces notifications. iOS n'est pas pris en charge.
