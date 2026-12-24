"""Zones géographiques couvertes par la chaîne de données pilote.

Une zone décrit où chercher (emprise rectangulaire, communes, codes postaux) et où écrire les sorties.
Aucune donnée n'est stockée ici : seulement des paramètres de filtrage.

Nancy : paramètres historiques inchangés (instantané du 19/12/2026).
Lyon : Lyon et les communes de la Métropole de Lyon (58 communes depuis la fusion
Oullins + Pierre-Bénite au 01/01/2024 ; les anciens noms restent acceptés).
"""
import re
import unicodedata


def norm(s):
    # « œ » n'a pas de décomposition NFD : sans ce remplacement, « Vandœuvre » devenait « vanduvre ».
    s = (s or '').replace('œ', 'oe').replace('Œ', 'OE')
    s = unicodedata.normalize('NFD', s).encode('ascii', 'ignore').decode().lower()
    return re.sub(r'[^a-z0-9]+', ' ', s).strip()


# Communes de la Métropole de Lyon (noms officiels ; comparaison après normalisation sans accents ni tirets).
LYON_COMMUNES = [
    'Albigny-sur-Saône', 'Bron', 'Cailloux-sur-Fontaines', 'Caluire-et-Cuire', "Champagne-au-Mont-d'Or",
    'Charbonnières-les-Bains', 'Charly', 'Chassieu', "Collonges-au-Mont-d'Or", 'Corbas', "Couzon-au-Mont-d'Or",
    'Craponne', "Curis-au-Mont-d'Or", 'Dardilly', 'Décines-Charpieu', 'Écully', 'Feyzin', 'Fleurieu-sur-Saône',
    'Fontaines-Saint-Martin', 'Fontaines-sur-Saône', 'Francheville', 'Genay', 'Givors', 'Grigny', 'Irigny', 'Jonage',
    'La Mulatière', 'La Tour-de-Salvagny', 'Limonest', 'Lissieu', 'Lyon', "Marcy-l'Étoile", 'Meyzieu', 'Mions',
    'Montanay', 'Neuville-sur-Saône', 'Oullins-Pierre-Bénite', "Poleymieux-au-Mont-d'Or", 'Quincieux',
    'Rillieux-la-Pape', 'Rochetaillée-sur-Saône', "Saint-Cyr-au-Mont-d'Or", "Saint-Didier-au-Mont-d'Or", 'Saint-Fons',
    'Saint-Genis-Laval', 'Saint-Genis-les-Ollières', "Saint-Germain-au-Mont-d'Or", 'Saint-Priest',
    "Saint-Romain-au-Mont-d'Or", 'Sainte-Foy-lès-Lyon', 'Sathonay-Camp', 'Sathonay-Village', 'Solaize',
    'Tassin-la-Demi-Lune', 'Vaulx-en-Velin', 'Vénissieux', 'Vernaison', 'Villeurbanne',
]
LYON_FORMER_NAMES = ['Oullins', 'Pierre-Bénite']

ZONES = {
    'nancy': {
        'id': 'nancy',
        'label': 'Nancy et Vandœuvre-lès-Nancy',
        # Lieux (Acceslibre + OSM) : emprise historique (sud, ouest, nord, est).
        'bbox': (48.640, 6.120, 48.720, 6.230),
        # Événements et arrêts : Grand Nancy élargi.
        'events_bbox': (48.600, 6.050, 48.760, 6.320),
        'events_zone_label': 'Grand Nancy (48.60–48.76 N, 6.05–6.32 E)',
        'communes': {'nancy', 'vandoeuvre les nancy'},
        'postcodes': {'54000', '54100', '54500'},
        'postcode_prefixes': (),
        'events_postcode_prefixes': (),
        'osm_toilets_wheelchair': False,  # requête OSM historique conservée telle quelle
        'snapshot': 'nancy.json',
        'events': 'nancy-events.json',
        'gtfs': True,
        'toilets_open_data': None,
    },
    'lyon': {
        'id': 'lyon',
        'label': 'Lyon et Métropole de Lyon',
        # Ville affichée quand la source ne donne pas la commune (honnête : on ne la devine pas).
        'unknown_city': 'Métropole de Lyon',
        # Emprise rectangulaire de la Métropole (Givors/Grigny au sud, Quincieux/Genay au nord, Jonage à l'est).
        # Elle déborde sur quelques communes voisines (Ain, Isère, ouest lyonnais) : les lignes Acceslibre sont
        # filtrées par commune, les événements par code postal 69 + commune ; les objets OSM, sans commune
        # fiable, sont gardés sur l'emprise (limite documentée dans DATA_SOURCES.md).
        'bbox': (45.550, 4.660, 45.930, 5.070),
        'events_bbox': (45.550, 4.660, 45.930, 5.070),
        'events_zone_label': 'Métropole de Lyon (45.55–45.93 N, 4.66–5.07 E, codes postaux 69, communes de la Métropole)',
        'communes': {norm(c) for c in LYON_COMMUNES + LYON_FORMER_NAMES},
        'postcodes': set(),
        'postcode_prefixes': ('69',),
        'events_postcode_prefixes': ('69',),
        'osm_toilets_wheelchair': True,
        'snapshot': 'lyon.json',
        'events': 'lyon-events.json',
        # GTFS TCL : compte data.grandlyon.com + « Licence Mobilités » → non branché (voir DATA_SOURCES.md).
        'gtfs': False,
        # Toilettes publiques de la commune de Lyon (Ville de Lyon), Licence Ouverte 2.0, via data.gouv.fr.
        'toilets_open_data': {
            'name': 'ville_de_lyon',
            'dataset': 'https://www.data.gouv.fr/fr/datasets/toilettes-publiques-de-la-commune-de-lyon/',
            'url': 'https://www.data.gouv.fr/api/1/datasets/r/ac778842-76fd-48ac-8697-3eec0bfd9ce5',
            'license': 'Licence Ouverte 2.0',
            'attribution': 'Ville de Lyon – Toilettes publiques de la commune de Lyon (data.gouv.fr)',
        },
    },
}


def get_zone(zone_id):
    if zone_id not in ZONES:
        raise SystemExit(f"zone inconnue : {zone_id!r} (attendu : {', '.join(ZONES)})")
    return ZONES[zone_id]


def zones_from_arg(arg):
    """« all » → toutes les zones ; sinon liste séparée par des virgules."""
    ids = list(ZONES) if arg in (None, '', 'all') else [z.strip() for z in arg.split(',') if z.strip()]
    return [get_zone(z) for z in ids]


def in_bbox(bbox, lat, lon):
    try:
        lat, lon = float(lat), float(lon)
    except (TypeError, ValueError):
        return False
    return bbox[0] <= lat <= bbox[2] and bbox[1] <= lon <= bbox[3]


def commune_in_zone(zone, commune):
    """Commune de la zone (Lyon : « Lyon 3e Arrondissement » compte pour Lyon)."""
    c = norm(commune)
    if not c:
        return False
    if c in zone['communes']:
        return True
    return zone['id'] == 'lyon' and re.fullmatch(r'lyon( \d+(er|e|eme)?( arrondissement)?)?', c) is not None


def acceslibre_row_in_zone(zone, row):
    commune = row.get('commune', '')
    cp = (row.get('postal_code') or row.get('code_postal') or '')[:5]
    if zone['id'] == 'nancy':
        # Règle historique (inchangée).
        return norm(commune) in zone['communes'] or (cp in zone['postcodes'] and norm(commune).startswith(('nancy', 'vandoeuvre')))
    if not commune_in_zone(zone, commune):
        return False
    return not cp or cp.startswith(zone['postcode_prefixes'])
