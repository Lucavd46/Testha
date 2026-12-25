# Transports de Lyon (TCL)

Code préparé le 25 décembre 2026, après l'accord de luca (« Go »). **Aucun horaire TCL réel n'est présent** : il faut un compte, et c'est à luca de le créer. Tout a été testé sur un réseau fictif.

## Ce qui est prêt

- L'application gère plusieurs réseaux. Le trajet utilise celui du point de départ ; la recherche d'arrêts indique le réseau de chaque arrêt.
- Métro, tram, bus et funiculaire sont reconnus. L'accessibilité vient seulement de ce que le fichier déclare.
- Les numéros utiles suivent la ville : Optibus et Allô TCL à Lyon, Handistan et STAN à Nancy. Avant, un plan à Lyon affichait les numéros de Nancy.
- Sans horaires TCL, un plan à Lyon garde une durée forfaitaire, annoncée comme telle.
- Essai de vitesse avec un réseau fictif de 8 000 arrêts et 60 300 courses : chargement en 0,2 s, premier trajet du jour en 0,3 s, suivants en moins de 0,1 s, environ 280 Mo de mémoire. Prévoir au moins 1 Go chez l'hébergeur.

## Étapes pour luca

1. Lire la [Licence Mobilités](https://data.grandlyon.com/portail/fr/assets/licences/Licence_mobilites_V_02_2021_EN.pdf). L'accepter engage la personne qui crée le compte. Points à connaître :
   - un seul compte par personne ou structure, avec nom, prénom et e-mail (ou SIREN) ;
   - une contrepartie financière est possible au-delà de seuils de téléchargement. Une récupération par semaine devrait rester très en dessous, mais c'est à vérifier dans les conditions du portail. **Ne rien accepter de payant** ;
   - une base dérivée utilisée publiquement doit être partagée sous la même licence. À faire confirmer par le juriste avant d'ouvrir l'application au public.
2. Créer le compte GrandLyon Connect : <https://moncompte.grandlyon.com/login/>.
3. Définir le mot de passe de la plateforme de données, en étant déconnecté : <https://data.grandlyon.com/portail/fr/mot-de-passe-oublie>.
4. Se connecter sur <https://data.grandlyon.com/portail/fr/connexion>, chercher « Horaires théoriques du réseau Transports en Commun Lyonnais », puis télécharger le fichier **GTFS**.
5. Envoyer ce fichier dans le fil du projet. Ne jamais y envoyer le mot de passe.

Les étapes 2 et 3 viennent de la documentation d'un [projet tiers](https://github.com/justeyanis/tcl-home-assistant), car le portail n'est pas lisible depuis l'environnement de développement. Les écrans peuvent différer.

## Importer le fichier

```bash
python3 -I tools/transit/build_transit.py GTFS_TCL.ZIP - backend/data/pilot/tcl-transit.json.gz tcl
```

Le serveur le charge à son prochain démarrage. Le fichier est ignoré par git : le dépôt est public, et le publier serait une redistribution soumise à la licence.

## À vérifier avec les vraies données

- Le contenu des champs d'accessibilité (`wheelchair_boarding`, `wheelchair_accessible`), inconnu à ce jour.
- Les correspondances dans les grandes stations : seuls les arrêts à moins de 150 m, ou reliés par `transfers.txt`, sont enchaînés.
- La fraîcheur : le jeu couvre environ 60 jours. Il faudra le renouveler chaque semaine, puis automatiser. Après la dernière date, l'application refuse de proposer un horaire.
- La mention de la licence dans l'application, avec un lien.
