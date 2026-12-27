#!/usr/bin/env python3
"""Normalise les données brutes d'une zone pilote en un instantané importable.

Usage : python3 tools/pilot-data/build_snapshot.py <dossier> [--zone nancy|lyon] [--out fichier.json]
  <dossier> contient acceslibre.json.gz, osm.json.gz [, commons.json.gz] [, toilets.json.gz (Lyon)]
  (c'est-à-dire tools/pilot-data/out/<zone>/ après décodage du journal CI).
Sortie par défaut : backend/data/pilot/<zone>.json (nancy.json, lyon.json).

Règles (DATA_SOURCES.md) :
  - aucune information inventée : une valeur absente reste absente (statut inconnu) ;
  - tout est « déclaré », jamais « vérifié » (ni Acceslibre ni OSM ne sont des visites de vérification) ;
  - chaque lieu garde sa source, son identifiant externe, sa licence et la date de la source ;
  - les sources restent des enregistrements séparés (base « collective » au sens de l'ODbL) :
    un lieu OSM déjà présent dans Acceslibre (même nom, < 80 m) n'est pas importé en double ;
  - Lyon : toilettes publiques de la Ville de Lyon (Licence Ouverte 2.0) ; priorité Acceslibre > Ville de Lyon > OSM
    pour les toilettes à moins de 30 m les unes des autres.
"""
import argparse, gzip, json, math, os, re, sys, unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from zones import LYON_COMMUNES, LYON_FORMER_NAMES, get_zone  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(HERE))


def load(src, name):
    p = os.path.join(src, name + '.json.gz')
    if not os.path.exists(p):
        return None
    with open(p, 'rb') as f:
        return json.loads(gzip.decompress(f.read()))


def norm(s):
    # « œ » n'a pas de décomposition NFD : sans ce remplacement, « Vandœuvre » devenait « vanduvre ».
    s = (s or '').replace('œ', 'oe').replace('Œ', 'OE')
    s = unicodedata.normalize('NFD', s).encode('ascii', 'ignore').decode().lower()
    return re.sub(r'[^a-z0-9]+', ' ', s).strip()


ABBR = {'st': 'saint', 'ste': 'sainte', 'bd': 'boulevard', 'av': 'avenue', 'pl': 'place'}
STOP = {'le', 'la', 'les', 'l', 'de', 'du', 'des', 'd', 'et', 'a', 'au', 'aux', 'en'}


def tokens(s):
    return {ABBR.get(w, w) for w in norm(s).split() if w not in STOP}


def same_place(a, b):
    """Même établissement : noms dont l'un contient l'autre (après normalisation) ou très proches."""
    ta, tb = tokens(a), tokens(b)
    ca, cb = ''.join(sorted(ta)), ''.join(sorted(tb))
    if ca and ca == cb or norm(a).replace(' ', '') == norm(b).replace(' ', ''):
        return True
    if not ta or not tb:
        return False
    small, big = (ta, tb) if len(ta) <= len(tb) else (tb, ta)
    return small <= big or len(ta & tb) / len(ta | tb) >= 0.6


def pretty(name):
    """Noms saisis tout en majuscules (fréquent dans Acceslibre) : mise en casse lisible, sans changer le contenu."""
    if name != name.upper() or not any(c.isalpha() for c in name):
        return name
    small = {'de', 'du', 'des', 'la', 'le', 'les', 'et', 'en', 'au', 'aux', 'à', 'sur', "d'", "l'"}
    out = []
    for i, w in enumerate(name.lower().split()):
        out.append(w if (i and w in small) else w[:1].upper() + w[1:])
    return re.sub(r"\b([dl])'(\w)", lambda m: m[1] + "'" + m[2].upper(), ' '.join(out))


def dist_m(a, b):
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 6371000 * 2 * math.asin(math.sqrt(h))


ACT = {
    'Restaurant': 'RESTAURANT', 'Restauration rapide': 'RESTAURANT', 'Hôtel restaurant': 'RESTAURANT',
    'Café, bar, brasserie': 'BAR', 'Bar tabac': 'BAR', 'Cinéma': 'CINEMA', 'Musée': 'MUSEUM',
    'Théâtre': 'CONCERT_VENUE', 'Salle de concert': 'CONCERT_VENUE', 'Salle de spectacle': 'CONCERT_VENUE',
    'Hôtel': 'HOTEL', 'Sports et loisirs': 'SPORT', 'Club de sport': 'SPORT', 'Complexe sportif': 'SPORT',
    'Piscine, centre aquatique': 'SPORT', 'Salle multisports': 'SPORT', 'Salle de remise en forme': 'SPORT',
    'Toilettes publiques': 'TOILET', 'Bibliothèque médiathèque': 'OTHER', 'Office de tourisme': 'OTHER',
    'Salle de jeux': 'OTHER', 'Centre de loisirs': 'OTHER',
}
OSM_CAT = {'restaurant': 'RESTAURANT', 'fast_food': 'RESTAURANT', 'bar': 'BAR', 'pub': 'BAR', 'cafe': 'BAR', 'nightclub': 'NIGHTCLUB',
           'cinema': 'CINEMA', 'theatre': 'CONCERT_VENUE', 'arts_centre': 'OTHER', 'toilets': 'TOILET', 'museum': 'MUSEUM'}

T = lambda v: v == 'True'
F = lambda v: v == 'False'


def acceslibre_attrs(r):
    a = {}
    src = 'Acceslibre (information déclarative)'
    if T(r.get('entree_plain_pied')):
        a['ENTRANCE_STEP_FREE'] = 'yes'
    elif F(r.get('entree_plain_pied')):
        # Marches à l'entrée : une rampe ou un ascenseur rend l'accès « partiel », jamais « oui ».
        a['ENTRANCE_STEP_FREE'] = 'partial' if r.get('entree_marches_rampe') in ('fixe', 'amovible') or T(r.get('entree_ascenseur')) else 'no'
    try:
        w = float(r.get('entree_largeur_mini') or '')
        if 30 <= w <= 400:
            a['DOOR_WIDTH_CM'] = str(int(round(w)))
    except ValueError:
        pass
    if T(r.get('sanitaires_presence')) and T(r.get('sanitaires_adaptes')):
        a['ACCESSIBLE_TOILET'] = 'yes'
    elif F(r.get('sanitaires_presence')) or (T(r.get('sanitaires_presence')) and F(r.get('sanitaires_adaptes'))):
        a['ACCESSIBLE_TOILET'] = 'no'
    if T(r.get('stationnement_pmr')) or T(r.get('stationnement_ext_pmr')):
        a['PMR_PARKING'] = 'yes'
    elif F(r.get('stationnement_pmr')) and F(r.get('stationnement_ext_pmr')):
        a['PMR_PARKING'] = 'no'
    if T(r.get('accueil_cheminement_ascenseur')):
        a['ELEVATOR'] = 'yes'
    if T(r.get('accueil_cheminement_plain_pied')):
        a['INTERIOR_CIRCULATION'] = 'yes'
    elif F(r.get('accueil_cheminement_plain_pied')):
        a['INTERIOR_CIRCULATION'] = 'partial' if r.get('accueil_cheminement_rampe') in ('fixe', 'amovible') or T(r.get('accueil_cheminement_ascenseur')) else 'no'
    return [{'key': k, 'value': v, 'source': src} for k, v in a.items()]


def osm_attrs(t, cat):
    a = {}
    src = 'OpenStreetMap (contributeurs, déclaratif)'
    wc = t.get('wheelchair')
    m = {'yes': 'yes', 'designated': 'yes', 'limited': 'partial', 'no': 'no'}
    if wc in m:
        a['ENTRANCE_STEP_FREE'] = m[wc]
        if cat == 'TOILET':
            a['ACCESSIBLE_TOILET'] = m[wc] if m[wc] != 'partial' else 'partial'
    tw = t.get('toilets:wheelchair')
    if tw in ('yes', 'no'):
        a['ACCESSIBLE_TOILET'] = tw
    return [{'key': k, 'value': v, 'source': src} for k, v in a.items()]


LYON_OFFICIAL = {norm(c): c for c in LYON_COMMUNES}
LYON_OFFICIAL.update({norm(c): 'Oullins-Pierre-Bénite' for c in LYON_FORMER_NAMES})  # fusion au 01/01/2024


def acceslibre_city(zone, r):
    if zone['id'] == 'nancy':
        return 'Vandœuvre-lès-Nancy' if norm(r['commune']).startswith('vandoeuvre') else 'Nancy'
    c = norm(r.get('commune'))
    if c == 'lyon' or c.startswith('lyon '):  # arrondissements de Lyon
        return 'Lyon'
    return LYON_OFFICIAL.get(c) or (r.get('commune') or '').strip() or zone.get('unknown_city', zone['label'])


def osm_city(zone, t, lat):
    if zone['id'] == 'nancy':
        return t.get('addr:city') or ('Vandœuvre-lès-Nancy' if lat < 48.665 else 'Nancy')
    # Pas de commune déduite des coordonnées : sans addr:city, on n'affiche que la zone.
    return t.get('addr:city') or zone.get('unknown_city', zone['label'])


# ---------- toilettes publiques (données ouvertes de la Ville de Lyon) ----------
# Les noms de champs n'ont pas pu être vérifiés hors CI : lecture tolérante, et une valeur PMR
# non reconnue reste inconnue (jamais « oui » par défaut).
PMR_KEY = re.compile(r'pmr|handicap|fauteuil', re.I)
YES = {'oui', 'yes', 'true', '1', 'o', 'accessible', 'accessible pmr', 'acces pmr', 'pmr'}
NO = {'non', 'no', 'false', '0', 'n', 'non accessible', 'inaccessible'}


def yes_no(v):
    if isinstance(v, bool):
        return 'yes' if v else 'no'
    x = norm(str(v)) if v is not None else ''
    return 'yes' if x in YES else 'no' if x in NO else None


def toilet_pmr(props):
    vals = {yes_no(v) for k, v in props.items() if PMR_KEY.search(k)}
    vals.discard(None)
    return vals.pop() if len(vals) == 1 else None  # absent ou contradictoire → inconnu


def first(props, *keys):
    low = {k.lower(): v for k, v in props.items()}
    return next((str(low[k]).strip() for k in keys if low.get(k) not in (None, '')), None)


def toilet_places(toi):
    out = []
    for f in toi.get('geojson', {}).get('features', []):
        g = f.get('geometry') or {}
        coords = g.get('coordinates')
        if g.get('type') == 'MultiPoint' and coords:
            coords = coords[0]
        if g.get('type') not in ('Point', 'MultiPoint') or not coords or len(coords) < 2:
            continue
        lon, lat = float(coords[0]), float(coords[1])
        props = f.get('properties') or {}
        ext = first(props, 'gid', 'identifiant', 'id', 'idtoilette') or f'{lon:.6f},{lat:.6f}'
        pmr = toilet_pmr(props)
        attrs = [{'key': 'ACCESSIBLE_TOILET', 'value': pmr, 'source': 'Ville de Lyon (données ouvertes, déclaratif)'}] if pmr else []
        address = first(props, 'adresse', 'address', 'voie', 'localisation') or ''
        out.append({
            'sourceName': toi['source'], 'externalId': ext, 'name': first(props, 'nom', 'name', 'libelle') or 'Toilettes publiques',
            'category': 'TOILET', 'activity': 'toilettes publiques',
            'address': f'{address}, Lyon' if address else 'Lyon', 'city': 'Lyon', 'latitude': lat, 'longitude': lon,
            'website': None, 'license': f"{toi['license']} — {toi['attribution']}", 'sourceUrl': toi['dataset'],
            'sourceUpdatedAt': toi.get('last_modified'), 'attributes': attrs, 'photo': None,
        })
    return out


def near_toilet(places, lat, lon, sources, radius=30):
    return next((p for p in places if p['category'] == 'TOILET' and p['sourceName'] in sources
                 and dist_m((lat, lon), (p['latitude'], p['longitude'])) < radius), None)


def build(src, zone):
    acs, osm, com, toi = load(src, 'acceslibre'), load(src, 'osm'), load(src, 'commons'), load(src, 'toilets')
    if acs is None or osm is None:
        raise SystemExit(f'acceslibre.json.gz et osm.json.gz sont requis dans {src}')
    places = []
    for r in acs['rows']:
        cat = ACT.get(r.get('activite'))
        if not cat or not r.get('latitude') or not r.get('name'):
            continue
        addr = ' '.join(x for x in (r.get('numero'), r.get('voie') or r.get('lieu_dit')) if x).strip()
        city = acceslibre_city(zone, r)
        places.append({
            'sourceName': 'acceslibre', 'externalId': r['id'], 'name': pretty(r['name'].strip()), 'category': cat, 'activity': r.get('activite'),
            'address': f"{addr}, {r.get('postal_code', '')} {city}".strip(', '), 'city': city,
            'latitude': float(r['latitude']), 'longitude': float(r['longitude']), 'website': r.get('site_internet') or None,
            'license': 'Licence Ouverte 2.0 — Acceslibre (ministère de la Transition écologique)',
            'sourceUrl': 'https://acceslibre.beta.gouv.fr/',
            'sourceUpdatedAt': acs['last_modified'], 'attributes': acceslibre_attrs(r), 'photo': None,
        })

    toilets_skipped = 0
    if toi:
        for tp in toilet_places(toi):
            if near_toilet(places, tp['latitude'], tp['longitude'], {'acceslibre'}):
                toilets_skipped += 1  # déjà décrite par Acceslibre (plus détaillé)
                continue
            places.append(tp)

    skipped_dupes = 0
    for el in osm['elements']:
        t = el['tags']
        cat = OSM_CAT.get(t.get('amenity')) or ('MUSEUM' if t.get('tourism') == 'museum' else None)
        lat = el.get('lat') or el.get('center', {}).get('lat')
        lon = el.get('lon') or el.get('center', {}).get('lon')
        name = t.get('name') or ('Toilettes publiques' if cat == 'TOILET' else None)
        if not cat or lat is None or not name:
            continue
        key = f"{el['type']}/{el['id']}"
        photo = (com or {}).get('photos', {}).get(key)
        # Crédit obligatoire (CC BY/BY-SA) : sans auteur identifiable, la photo n'est pas reprise.
        if photo and (not re.sub('<[^>]+>', '', photo['artist']).strip() or 'unknown author' in photo['artist'].lower()):
            photo = None
        photo = photo and {'url': photo['thumb'], 'pageUrl': photo['page'], 'license': photo['license'],
                           'author': re.sub('<[^>]+>', '', photo['artist']).strip()[:200], 'source': 'Wikimedia Commons'}
        if cat == 'TOILET' and toi:
            other = near_toilet(places, lat, lon, {'acceslibre', toi['source']})
            if other:
                if other['sourceName'] != 'acceslibre' and not other['attributes'] and osm_attrs(t, cat):
                    # Toilette de la Ville sans information PMR : l'objet OSM, qui en a une, la remplace.
                    places.remove(other)
                else:
                    skipped_dupes += 1
                    continue
        dup = next((p for p in places if p['sourceName'] == 'acceslibre' and dist_m((lat, lon), (p['latitude'], p['longitude'])) < (150 if norm(p['name']) == norm(name) else 80) and same_place(p['name'], name)), None)
        if dup:
            # Doublon d'un lieu Acceslibre : l'enregistrement OSM n'est pas repris (bases distinctes),
            # seule la photo Commons (indépendante d'OSM, créditée) est rattachée au lieu, avec un nom plus lisible si besoin.
            skipped_dupes += 1
            if photo and not dup['photo']:
                dup['photo'] = photo
            continue
        city = osm_city(zone, t, lat)
        street = ' '.join(x for x in (t.get('addr:housenumber'), t.get('addr:street')) if x)
        places.append({
            'sourceName': 'openstreetmap', 'externalId': key, 'name': name, 'category': cat, 'activity': t.get('amenity') or t.get('tourism'),
            'address': f"{street}, {city}" if street else city, 'city': city, 'latitude': lat, 'longitude': lon,
            'website': t.get('website') or t.get('contact:website'), 'phone': t.get('phone') or t.get('contact:phone'), 'openingHours': t.get('opening_hours'),
            'license': 'ODbL 1.0 — © les contributeurs d’OpenStreetMap', 'sourceUrl': f"https://www.openstreetmap.org/{key}",
            # Date de dernière modification de l'objet OSM (out meta) ; à défaut, date de l'extraction.
            'sourceUpdatedAt': el.get('timestamp') or osm['osm_base'], 'attributes': osm_attrs(t, cat),
            'photo': photo,
        })

    sources = [
        {'name': 'acceslibre', 'license': 'Licence Ouverte 2.0', 'attribution': 'Ministère de la Transition écologique – Téléchargées sur acceslibre.beta.gouv.fr', 'updatedAt': acs['last_modified'], 'fetchedAt': acs['fetched_at']},
        {'name': 'openstreetmap', 'license': 'ODbL 1.0', 'attribution': '© les contributeurs d’OpenStreetMap', 'updatedAt': osm['osm_base'], 'fetchedAt': osm['fetched_at']},
    ]
    if com:
        c = {'name': 'wikimedia_commons', 'license': 'Selon chaque photo (CC BY, CC BY-SA, CC0, domaine public)', 'fetchedAt': com['fetched_at']}
        if com.get('stale') or com.get('partial'):
            c['note'] = 'Photos reprises (en tout ou partie) de la dernière extraction valide : API Commons indisponible lors de la récupération.'
        sources.append(c)
    if toi:
        sources.append({'name': toi['source'], 'license': toi['license'], 'attribution': toi['attribution'],
                        'updatedAt': toi.get('last_modified'), 'fetchedAt': toi['fetched_at'], 'url': toi['dataset']})
    counts = {'acceslibre': sum(p['sourceName'] == 'acceslibre' for p in places), 'openstreetmap': sum(p['sourceName'] == 'openstreetmap' for p in places),
              'osmDuplicatesSkipped': skipped_dupes, 'photos': sum(1 for p in places if p['photo'])}
    if toi:
        counts[toi['source']] = sum(p['sourceName'] == toi['source'] for p in places)
        counts['toiletsDuplicatesSkipped'] = toilets_skipped
    # zoneId et bbox : l'importeur limite le retrait des lieux disparus à cette zone (multi-zones).
    meta = {'zone': zone['label'], 'zoneId': zone['id'], 'bbox': list(zone['bbox']), 'sources': sources, 'counts': counts}
    return {'meta': meta, 'places': places}


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument('src')
    ap.add_argument('--zone', default='nancy')
    ap.add_argument('--out')
    a = ap.parse_args(argv)
    zone = get_zone(a.zone)
    out = a.out or os.path.join(ROOT, 'backend', 'data', 'pilot', zone['snapshot'])
    snap = build(a.src, zone)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, 'w') as f:
        json.dump(snap, f, ensure_ascii=False, indent=0)
    print(json.dumps(snap['meta'], ensure_ascii=False, indent=1))


if __name__ == '__main__':
    main()
