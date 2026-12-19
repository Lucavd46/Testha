# Sources de données réelles (zone pilote)

Zone : **Nancy et Vandœuvre-lès-Nancy**. Lyon viendra ensuite.

## Conditions d'utilisation vérifiées le 19/12/2026

| Source | Licence | Ce qu'elle impose | Ce que fait UNLIMITED |
|---|---|---|---|
| **Acceslibre** (jeu `acceslibre` sur data.gouv.fr) | Licence Ouverte / Etalab 2.0 | Citer la source et la date de mise à jour. | Chaque fiche affiche « Ministère de la Transition écologique – Téléchargées sur acceslibre.beta.gouv.fr » et la date de publication du jeu. |
| **OpenStreetMap** (via Overpass) | ODbL 1.0 | Mention « © les contributeurs d'OpenStreetMap ». Base dérivée partagée sous ODbL si elle est diffusée publiquement. | Mention sur chaque fiche OSM et sur la carte. Les enregistrements OSM restent **séparés** des enregistrements Acceslibre : aucune donnée n'est fusionnée, les doublons OSM sont écartés (voir plus bas). |
| **Wikimedia Commons** (photos) | Licence propre à chaque photo | Créditer l'auteur et la licence, avec un lien. | On ne garde que CC BY, CC BY-SA, CC0 ou domaine public. Pas de photo sans auteur identifiable. Le crédit est affiché sur la photo et dans la provenance. |
| **Tuiles de carte** OpenFreeMap | Données OSM (ODbL), style libre | Attribution OSM sur la carte. | Bouton d'attribution MapLibre affiché en bas à gauche. |

**Décision à prendre par luca.** L'API publique diffuse des données dérivées d'OSM. Il faudra donc publier la base dérivée sous ODbL, ou ne pas l'exposer publiquement. Aucune mise en production n'a été faite.

## Chaîne de traitement

1. `.github/workflows/pilot-data.yml` lance `tools/pilot-data/fetch.py` en CI. Les sources sont bloquées depuis l'environnement de développement, d'où ce passage par la CI.
   - Acceslibre : le CSV national est téléchargé, puis filtré sur les deux communes.
   - OSM : requête Overpass avec `out meta`, pour obtenir la date de modification de chaque objet.
   - Photos : catégorie Commons ou propriété Wikidata P18 indiquées par l'objet OSM.
2. Les fichiers bruts sont recopiés dans le journal en base64 compressé, puis décodés localement.
3. `tools/pilot-data/build_snapshot.py` les normalise et produit `backend/data/pilot/nancy.json`. Correspondance des champs :
   - `entree_plain_pied`, rampe et ascenseur donnent l'entrée de plain-pied (oui, non ou partiel) ;
   - `entree_largeur_mini` donne la largeur de porte ;
   - sanitaires adaptés, stationnement PMR et ascenseur sont repris tels quels ;
   - côté OSM, `wheelchair` et `toilets:wheelchair`.
4. `npm run import:pilot` (en production : `node dist/src/importers/pilot.js`) écrit l'instantané en base. L'import est idempotent :
   - les lieux sont enregistrés avec l'origine `IMPORTED`, jamais `isDemo` ;
   - chaque information a le statut **déclaré**, jamais « vérifié », et la date de collecte reste vide (non fournie par les sources) ;
   - une information communautaire modérée ou vérifiée sur place n'est **jamais écrasée** ; si l'import la contredit, elle passe en « contestée » ;
   - chaque changement de valeur est historisé (`AttributeChange`) et visible sur la fiche ;
   - un lieu disparu de la source est retiré, sauf s'il porte des avis, des favoris, des signalements ou des contributions.

## Instantané actuel (réel)

| | Nombre |
|---|---|
| Lignes Acceslibre au niveau national | 685 741 |
| Lignes gardées sur les deux communes | 1 418 |
| Lieux Acceslibre retenus (catégories utiles à l'app) | 352 |
| Objets OSM (amenity avec tag `wheelchair`, musées) | 386 |
| Lieux OSM retenus | 309 |
| Doublons OSM écartés (même lieu qu'Acceslibre, à moins de 80 m) | 76 |
| Photos Commons créditées | 8 |

Dates :
- jeu Acceslibre publié le 19/12/2026 à 00:06 UTC ;
- extraction OSM du 19/12/2026 vers 12:53 UTC ;
- photos extraites à 12:36 UTC (lors de la dernière exécution, l'API Commons a renvoyé une erreur de quota ; les photos de l'exécution précédente ont été reprises).

## Séparation réel / fictif

- L'API reçoit `dataset=real|demo|all` et l'app n'envoie que `real` ou `demo` : une même liste ou une même carte ne mélange jamais les deux.
- Les données fictives ne sont jamais servies quand `SHOW_DEMO_DATA=false`, ce qui est la valeur par défaut en production.
- Chaque lieu porte une pastille de provenance (« Acceslibre », « OpenStreetMap » ou « DÉMO ») et un bloc « D'où viennent ces informations ? ». Ce bloc indique la source, la licence, l'attribution, la date à la source, la date d'import et la dernière vérification sur place. Pour les données importées, il affiche « Jamais vérifié sur place ».

## Limites connues

- **Acceslibre ne date pas chaque fiche.** La date affichée est celle du jeu de données, et l'app la présente comme telle.
- **Lien vers la source Acceslibre.** Il pointe vers l'accueil du site : le CSV allégé ne contient pas l'URL de chaque fiche.
- **Dédoublonnage approximatif.** Il repose sur des noms proches et une distance de 80 m (150 m si les noms sont identiques). Il reste des cas non fusionnés, par exemple « Salle Raugraff » à plus de 150 m, et des doublons internes à Acceslibre (« Muséum-Aquarium de Nancy » présent deux fois).
- **Peu de photos.** Seulement 8 lieux sur 661 ont une photo : seuls les objets OSM qui citent Commons ou Wikidata en fournissent. Les autres lieux affichent un en-tête graphique, jamais une photo d'illustration.
- **Fiabilité des données.** Les informations OSM et Acceslibre sont déclaratives. Elles peuvent être anciennes ou fausses, et l'app les présente comme « déclarées ».

## Freedom Night : événements (Phase 2)

| Source | Licence | Usage |
|---|---|---|
| DATAtourisme, flux national JSON-LD, filtré sur le Grand Nancy par coordonnées | Licence Ouverte / Etalab 2.0 | Événements, horaires, lieux, contacts et tarifs publiés |
| OpenAgenda | Clé de compte requise | **Non branché** : la décision revient à Luca |

- Chaîne : `pilot-data.yml` (paramètre `parts=events`), puis `tools/pilot-data/build_events.py` pour produire `backend/data/pilot/nancy-events.json`, puis `npm run import:events`.
- L'import est idempotent par (source, identifiant). Les événements disparus de la source sont retirés avec l'option `retire`.
- Instantané actuel : 71 fiches, 128 occurrences. 22 ont un tarif, 102 un téléphone, 113 un site.
- Un jour isolé donne une occurrence par date (12 au maximum par fiche). Une période de plusieurs jours donne une seule ligne, dont la description reprend les horaires publiés.
- Rattachement à un lieu connu : à moins de 40 m et avec des noms proches (Jaccard ≥ 0,34 sur les mots distinctifs). Les « Place … » ne sont jamais rattachées, pour éviter de confondre une place publique avec un commerce. 9 rattachements, tous vérifiés à la main.
- **Absent de la source pour Nancy** : informations PMR et liens de billetterie. L'app affiche « non communiqué » et n'invente rien.

## Freedom Move : itinéraires (Phase 2)

| Fournisseur étudié | Verdict |
|---|---|
| **GTFS STAN** (transport.data.gouv.fr / data.gouv.fr, ressource `6fa33c41-dc16-4328-a010-8ce2fcac10f0`), Licence Ouverte 2.0 | **Retenu**. Horaires théoriques valables du 28/10/2026 au 24/02/2027, calculés hors ligne (Connection Scan). Accessibilité quasi absente : 1 arrêt, 0 course. |
| OpenStreetMap (arrêts, tags `wheelchair`), ODbL | **Retenu en complément** : 50 arrêts STAN sur 962 reçoivent une information (appariement à moins de 30 m). Concerné par la décision ODbL en attente. |
| OSRM public (FOSSGIS) | Non retenu : aucun profil fauteuil et une politique d'usage limitée. |
| Navitia, Google, HERE | Non évalués en détail : clé de compte et coût éventuel, à décider par Luca. |
| Handistan (transport adapté STAN) | Contact uniquement (03 83 51 05 43). Aucune donnée ouverte de réservation. Source : guide « Se déplacer à Nancy et dans le Grand Nancy 2025-2026 » (Destination Nancy). |

- Chaîne : `pilot-data.yml` (`parts=gtfs,osm`), puis `tools/transit/build_transit.py`, pour produire `backend/data/pilot/stan-transit.json.gz` (environ 160 Ko, empreinte sha256 conservée).
- Un trajet est « confirmé accessible » seulement si tous ses arrêts et véhicules sont déclarés accessibles par une source. Avec les données actuelles, cela n'arrive pas.
- Marche ou fauteuil : distance à vol d'oiseau × 1,3, à une vitesse qui dépend du mode de déplacement. C'est une estimation, et l'app la présente comme telle.
