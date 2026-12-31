# Sources de données réelles (zone pilote)

Zones : **Nancy et Vandœuvre-lès-Nancy** (données réelles livrées) et **Lyon et Métropole de Lyon** (chaîne prête, aucune donnée lyonnaise livrée à ce jour : voir la section « Lyon » plus bas).

## Conditions d'utilisation vérifiées le 19/12/2026

| Source | Licence | Ce qu'elle impose | Ce que fait UNLIMITED |
|---|---|---|---|
| **Acceslibre** (jeu `acceslibre` sur data.gouv.fr) | Licence Ouverte / Etalab 2.0 | Citer la source et la date de mise à jour. | Chaque fiche affiche « Ministère de la Transition écologique – Téléchargées sur acceslibre.beta.gouv.fr » et la date de publication du jeu. |
| **OpenStreetMap** (via Overpass) | ODbL 1.0 | Mention « © les contributeurs d'OpenStreetMap ». Base dérivée partagée sous ODbL si elle est diffusée publiquement. | Mention sur chaque fiche OSM et sur la carte. Les enregistrements OSM restent **séparés** des enregistrements Acceslibre : aucune donnée n'est fusionnée, les doublons OSM sont écartés (voir plus bas). |
| **Wikimedia Commons** (photos) | Licence propre à chaque photo | Créditer l'auteur et la licence, avec un lien. | On ne garde que CC BY, CC BY-SA, CC0 ou domaine public. Pas de photo sans auteur identifiable. Le crédit est affiché sur la photo et dans la provenance. |
| **Tuiles de carte** OpenFreeMap | Données OSM (ODbL), style libre | Attribution OSM sur la carte. | Bouton d'attribution MapLibre affiché en bas à gauche. |

**Décision à prendre par luca.** L'API publique diffuse des données dérivées d'OSM. Il faudra donc publier la base dérivée sous ODbL, ou ne pas l'exposer publiquement. Aucune mise en production n'a été faite.

## Chaîne de traitement

1. `.github/workflows/pilot-data.yml` lance `tools/pilot-data/fetch.py --zone <nancy|lyon|all>` en CI. Les sources sont bloquées depuis l'environnement de développement, d'où ce passage par la CI.
   - Acceslibre : le CSV national est téléchargé, puis filtré sur les deux communes.
   - OSM : requête Overpass avec `out meta`, pour obtenir la date de modification de chaque objet.
   - Photos : catégorie Commons ou propriété Wikidata P18 indiquées par l'objet OSM.
2. Les fichiers bruts sont recopiés dans le journal en base64 compressé (`PILOT_DATA <nom> i/n <base64>` ; noms historiques pour Nancy, préfixe `lyon-` pour Lyon), puis décodés localement avec `python3 -I tools/pilot-data/decode_log.py <journal.txt>` vers `tools/pilot-data/out/<zone>/`.
3. `tools/pilot-data/build_snapshot.py tools/pilot-data/out/<zone> --zone <zone>` les normalise et produit `backend/data/pilot/<zone>.json`. Correspondance des champs :
   - `entree_plain_pied`, rampe et ascenseur donnent l'entrée de plain-pied (oui, non ou partiel) ;
   - `entree_largeur_mini` donne la largeur de porte ;
   - sanitaires adaptés, stationnement PMR et ascenseur sont repris tels quels ;
   - côté OSM, `wheelchair` et `toilets:wheelchair`.
4. `npm run import:pilot` (Nancy ; `-- --zone lyon` ou `-- --all` pour les autres zones ; en production `deployImport` importe toutes les zones présentes) écrit l'instantané en base. L'import est idempotent :
   - les lieux sont enregistrés avec l'origine `IMPORTED`, jamais `isDemo` ;
   - chaque information a le statut **déclaré**, jamais « vérifié », et la date de collecte reste vide (non fournie par les sources) ;
   - une information communautaire modérée ou vérifiée sur place n'est **jamais écrasée** ; si l'import la contredit, elle passe en « contestée » ;
   - une information que la source ne publie plus redevient **inconnue** (« oui → inconnu » dans l'historique), sauf si elle vient de la communauté ou d'une vérification ;
   - chaque changement de valeur est historisé (`AttributeChange`) et visible sur la fiche ;
   - un lieu disparu de la source est retiré, sauf s'il porte des avis, des favoris, des signalements ou des contributions ;
   - le retrait est **limité à l'emprise de la zone** de l'instantané (`meta.bbox`, ou à défaut l'enveloppe de ses lieux élargie d'environ 5 km) : importer Lyon ne retire jamais un lieu ou un événement de Nancy, et inversement. Un événement sans coordonnées n'est jamais retiré automatiquement.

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

## Photos Wikimedia Commons : robustesse de la récupération (21/12/2026)

L'API Commons répond souvent 429 (« too many requests », avec `Retry-After`) depuis les adresses partagées des runners GitHub ; c'était la cause des échecs du job `fetch`. Depuis le 21/12/2026 (`tools/pilot-data/commons_client.py`) :

- **Tentatives** : jusqu'à 6 par requête, backoff exponentiel avec gigue (2 s, 4 s, 8 s… plafonné à 120 s), en respectant `Retry-After` (secondes ou date HTTP) et les erreurs API `maxlag` / `ratelimited` ; paramètre `maxlag=5` envoyé comme le recommande Wikimedia pour les robots.
- **Plafond total** : `COMMONS_MAX_SECONDS` (900 s par zone en CI), puis coupe-circuit après 5 échecs consécutifs.
- **User-Agent** générique : `UNLIMITED-pilot-data/0.3 (https://github.com/Lucavd46/Testha; open data reuse)`, sans adresse e-mail.
- **Cache** : réponses réussies gardées 30 jours dans `tools/pilot-data/cache/<zone>/commons-responses.json`, restauré et sauvegardé par `actions/cache` (clé par exécution, restauration du plus récent).
- **Dernières données valides** : `cache/<zone>/commons-last.json.gz`. Un objet en échec reprend sa photo de cette extraction ; si Commons est totalement injoignable, l'extraction précédente est reprise telle quelle (date d'origine conservée, `stale: true`, mention dans `meta.sources` de l'instantané). À défaut de cache, les photos déjà publiées dans `backend/data/pilot/<zone>.json` servent de dernier recours. Sans aucune donnée antérieure, aucun fichier `commons` n'est écrit (jamais de fichier vide).
- Commons ne fait **plus jamais échouer le job** : avertissement `::warning::` dans le journal. Acceslibre et OSM restent bloquants.
- Tests hors ligne : `python3 -m unittest discover -s tools/pilot-data/tests -v` (faux client HTTP, aucune requête réseau), exécutés aussi en tête du workflow.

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
- **Vandœuvre absente d'Acceslibre dans l'instantané du 19/12/2026 (corrigé dans le code le 21/12/2026).** La normalisation des noms supprimait la ligature « œ » (« Vandœuvre » devenait « vanduvre ») : les fiches Acceslibre écrites « Vandœuvre-lès-Nancy » étaient écartées (0 fiche Acceslibre de Vandœuvre sur 352). Le correctif s'appliquera à la prochaine extraction de Nancy, qui devrait donc compter davantage de lieux.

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

## Lyon et Métropole de Lyon (chaîne ajoutée le 21/12/2026)

**État : aucune donnée réelle de Lyon n'est livrée.** Les hôtes des sources sont bloqués depuis l'environnement de développement. Il faut lancer le workflow en CI, décoder le journal, puis construire et relire les instantanés. Les tests utilisent uniquement de petites fixtures construites à la main, marquées comme telles.

### Zone

- Communes : les 58 communes de la Métropole de Lyon, dont Lyon et ses arrondissements. Oullins et Pierre-Bénite sont fusionnées depuis le 01/01/2024 ; les anciens noms restent acceptés (liste dans `tools/pilot-data/zones.py`).
- Emprise : 45,55–45,93 N, 4,66–5,07 E.
- Filtrage selon la source :
  - Acceslibre : par commune, avec un code postal en 69.
  - DATAtourisme : par emprise, code postal en 69 et commune de la Métropole quand elle est publiée.
  - OSM : par emprise seulement.
- **Limite : les objets OSM sont filtrés par emprise seulement.** Elle déborde un peu sur l'Ain, l'Isère et l'ouest lyonnais. Sans `addr:city`, la commune affichée est « Lyon et Métropole de Lyon » : aucune commune n'est déduite des coordonnées.

### Sources et licences (vérifiées le 21/12/2026)

| Besoin | Source | Licence | Statut |
|---|---|---|---|
| Lieux accessibles, bars, restaurants | Acceslibre (CSV national, data.gouv.fr) | Licence Ouverte 2.0 | Branché, même chaîne que Nancy |
| Lieux accessibles, bars, restaurants, toilettes | OpenStreetMap via Overpass : `wheelchair` et, pour Lyon, aussi `toilets:wheelchair` et `amenity=toilets` + `wheelchair` | ODbL 1.0, « © les contributeurs d'OpenStreetMap » | Branché |
| Toilettes publiques | « Toilettes publiques de la commune de Lyon », Ville de Lyon, sur data.gouv.fr (GeoJSON, ressource `ac778842-76fd-48ac-8697-3eec0bfd9ce5`). La page indique des informations d'accès PMR, d'horaires et de prix. | Licence Ouverte 2.0 | Branché, source `ville_de_lyon` |
| Photos | Wikimedia Commons, via les tags OSM | Selon chaque photo | Branché, avec les mêmes règles et la même robustesse que Nancy |
| Concerts, festivals, événements | DATAtourisme, flux national, même pipeline que Nancy (lecture en flux unique pour toutes les zones) | Licence Ouverte / Etalab 2.0 | Branché |
| Transports en commun | GTFS TCL (SYTRAL Mobilités) | « Licence Mobilités » de la Métropole, **avec compte data.grandlyon.com** | **Non branché : « à venir »** |

**Toilettes de la Ville de Lyon.**
- Le jeu ne couvre que la commune de Lyon. Les autres communes publient des jeux séparés (Écully, Mions, Saint-Genis-Laval…) : ils restent à ajouter un par un.
- Les noms de champs n'ont pas pu être vérifiés hors CI. Le workflow journalise donc la liste des propriétés et deux exemples (lignes `TOILETS`), qu'il faut relire.
- Le constructeur ne retient une information « toilette adaptée » que pour un champ dont le nom contient `pmr`, `handicap` ou `fauteuil` et dont la valeur se lit clairement oui ou non. Sinon l'information reste inconnue, jamais « oui » par défaut.
- Pour les toilettes à moins de 30 m l'une de l'autre, la priorité va à Acceslibre, puis à la Ville de Lyon, puis à OSM. Exception : une toilette de la Ville sans information PMR laisse sa place à l'objet OSM qui en a une.

**GTFS TCL : pourquoi il n'est pas branché.**
- La fiche data.gouv.fr « Horaires théoriques du réseau Transports en Commun Lyonnais » (SYTRAL Mobilités) précise qu'il faut **créer un compte sur data.grandlyon.com** pour récupérer les données, et renvoie à la « licence Mobilité ».
- La [Licence Mobilités (v. 02/2021)](https://data.grandlyon.com/portail/fr/assets/licences/Licence_mobilites_V_02_2021_EN.pdf) prévoit :
  - une identification possible et un seul compte par licencié (art. 4) ;
  - un **partage à l'identique** des bases dérivées diffusées publiquement, avec mise à disposition d'une copie (art. 5.5, 5.8) ;
  - une réutilisation compatible avec la politique de mobilité de l'autorité organisatrice (art. 5.2) ;
  - une possible **contrepartie financière** au-delà de certains seuils (art. 4.3).
- L'ancienne URL de téléchargement direct (`download.data.grandlyon.com/.../GTFS_TCL.ZIP`, référencée sur transport.data.gouv.fr avec une validité 2022) n'est pas utilisée : contourner le compte n'est pas acceptable.
- **Décision de luca (25/12/2026)** : d'accord pour préparer TCL. Le code et l'import sont prêts ; le compte reste à créer par luca ([docs/TRANSPORTS_LYON.md](docs/TRANSPORTS_LYON.md)). D'ici là, l'app présente le transport lyonnais comme « à venir ». Le workflow l'indique par une ligne `::notice::` et ne récupère ni GTFS ni arrêts OSM pour Lyon.

### Lancer la récupération et construire les instantanés

1. CI : Actions → « Données pilote (Nancy, Lyon) » → *Run workflow*, zone `lyon` (ou `all`). En ligne de commande, une fois la branche poussée : `gh workflow run pilot-data.yml --ref <branche> -f zone=lyon`. Un push qui modifie `tools/pilot-data/**` lance toutes les zones.
2. Récupérer le journal (`gh run view <id> --log > run.log`), puis `python3 -I tools/pilot-data/decode_log.py run.log`.
3. `python3 -I tools/pilot-data/build_snapshot.py tools/pilot-data/out/lyon --zone lyon` produit `backend/data/pilot/lyon.json`.
4. `gunzip -k tools/pilot-data/out/lyon/events-jsonld.json.gz && python3 -I tools/pilot-data/build_events.py tools/pilot-data/out/lyon/events-jsonld.json backend/data/pilot/lyon-events.json --zone lyon`.
5. Relire les comptes (`meta.counts`) et les lignes `TOILETS` du journal. Ensuite `npm run import:pilot -- --zone lyon` et `npm run import:events -- --zone lyon`. Au déploiement, `deployImport` importe toutes les zones présentes, et l'empreinte change dès que `lyon*.json` est livré.

### Fraîcheur prévue

- Chaque lieu garde la date de sa source :
  - Acceslibre : date du jeu de données ;
  - OSM : dernière modification de l'objet ;
  - Ville de Lyon : date de mise à jour publiée par data.gouv.fr, sinon vide.
- `meta.sources` garde aussi la date de récupération.
- Les dates réelles seront connues à la première extraction.

### Reste à faire

- Première extraction réelle en CI, relecture humaine, puis livraison de `lyon.json` et `lyon-events.json`.
- Vérifier les champs du jeu « toilettes » de la Ville de Lyon à partir du journal, et ajuster la lecture si besoin.
- Ajouter les jeux « toilettes publiques » des autres communes de la Métropole, après vérification de la licence de chacun.
- Transports : compte data.grandlyon.com à créer par luca, puis import du vrai GTFS TCL.
- App : la recherche par ville, le planificateur, le Copilot et « Freedom Move » (GTFS STAN seulement) n'ont pas été vérifiés avec des lieux lyonnais. Ce chantier relève du mobile et du backend applicatif, pas de cette chaîne de données.
- Décision ODbL déjà en attente pour Nancy : elle s'applique de la même façon à Lyon.
