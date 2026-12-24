#!/usr/bin/env python3
"""Récupère les données brutes des zones pilotes (lieux accessibles).

Usage : python3 tools/pilot-data/fetch.py [--zone nancy|lyon|all] [--only acceslibre,osm,commons,toilets]
                                          [--cache-dir DIR] [--out DIR]

Sources (licences vérifiées, voir DATA_SOURCES.md) :
  - Acceslibre (data.gouv.fr) — Licence Ouverte 2.0, attribution + date de mise à jour ;
  - OpenStreetMap via Overpass — ODbL, « © les contributeurs d'OpenStreetMap » ;
  - Wikimedia Commons (photos) — licence propre à chaque photo (CC BY, CC BY-SA, CC0, domaine public) ;
  - Lyon uniquement : toilettes publiques de la commune de Lyon (Ville de Lyon, data.gouv.fr), Licence Ouverte 2.0.

Lancé en CI (les hôtes ne sont pas joignables depuis l'environnement de développement).
Sortie : out/<zone>/*.json.gz + copie base64 dans le journal (lignes PILOT_DATA <nom> i/n <base64 gzip>).
Noms des blocs : « acceslibre », « osm », « commons » pour Nancy (inchangés) ; « lyon-acceslibre », … pour Lyon.

Code de sortie : 1 si Acceslibre ou OSM échoue ; Commons et les toilettes de la Ville de Lyon ne font
jamais échouer le job (avertissement « ::warning:: » et repli sur la dernière extraction valide).
"""
import argparse
import base64
import csv
import gzip
import io
import json
import os
import sys
import time
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import commons_client as cc  # noqa: E402
from zones import acceslibre_row_in_zone, zones_from_arg  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(HERE))
UA = {'User-Agent': cc.USER_AGENT}
OVERPASS = ['https://overpass-api.de/api/interpreter', 'https://overpass.kumi.systems/api/interpreter',
            'https://overpass.private.coffee/api/interpreter']


def now_iso():
    return time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())


def get(url, data=None, timeout=300):
    req = urllib.request.Request(url, data=data, headers=UA)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


_ACCESLIBRE = {}


def acceslibre_national():
    """CSV national téléchargé une seule fois, même pour plusieurs zones."""
    if not _ACCESLIBRE:
        meta = json.loads(get('https://www.data.gouv.fr/api/1/datasets/acceslibre/'))
        res = [r for r in meta['resources'] if r.get('format', '').lower() == 'csv']
        res.sort(key=lambda r: 'with-web-url' in r['title'])  # préfère acceslibre.csv (plus léger)
        r = res[0]
        print('ACCESLIBRE resource', r['title'], r.get('last_modified'), r['url'], flush=True)
        raw = get(r['url'], timeout=900).decode('utf-8-sig')
        rows = list(csv.DictReader(io.StringIO(raw)))
        print('ACCESLIBRE total rows', len(rows), 'columns', list(rows[0].keys()), flush=True)
        _ACCESLIBRE.update(resource=r, rows=rows, fetched_at=now_iso())
    return _ACCESLIBRE


def acceslibre(zone):
    nat = acceslibre_national()
    r = nat['resource']
    keep = [x for x in nat['rows'] if acceslibre_row_in_zone(zone, x)]
    print(f"ACCESLIBRE {zone['id']} kept", len(keep), flush=True)
    return {'source': 'acceslibre', 'license': 'Licence Ouverte 2.0', 'zone': zone['id'], 'resource': r['title'],
            'last_modified': r.get('last_modified'), 'url': r['url'], 'fetched_at': nat['fetched_at'], 'rows': keep}


def overpass_query(zone):
    s, w, n, e = zone['bbox']
    extra = ''
    if zone.get('osm_toilets_wheelchair'):
        # Lyon : aussi les établissements qui ne renseignent que toilets:wheelchair, et toutes les toilettes avec wheelchair.
        extra = (f'\n  nwr["amenity"~"^(restaurant|bar|cafe|pub|fast_food|cinema|theatre|nightclub|arts_centre)$"]["toilets:wheelchair"]({s},{w},{n},{e});'
                 f'\n  nwr["amenity"="toilets"]["wheelchair"]({s},{w},{n},{e});')
    return f"""[out:json][timeout:180];
(
  nwr["amenity"~"^(restaurant|bar|cafe|pub|fast_food|cinema|theatre|nightclub|toilets|arts_centre)$"]["wheelchair"]({s},{w},{n},{e});
  nwr["tourism"="museum"]["wheelchair"]({s},{w},{n},{e});{extra}
);
out center meta;"""


def osm(zone, sleep=time.sleep):
    body = urllib.parse.urlencode({'data': overpass_query(zone)}).encode()
    data, last = None, None
    for attempt in range(6):  # Overpass est parfois injoignable : réessais + instances publiques alternatives
        url = OVERPASS[attempt % len(OVERPASS)]
        try:
            data = json.loads(get(url, data=body))
            print('OSM endpoint', url, flush=True)
            break
        except Exception as ex:
            last = ex
            print(f'OSM retry {attempt + 1} {url}: {ex!r}', flush=True)
            sleep(10 * (attempt + 1))
    if data is None:
        raise last
    els = data.get('elements', [])
    print(f"OSM {zone['id']} elements", len(els), 'osm_base', data.get('osm3s', {}).get('timestamp_osm_base'), flush=True)
    return {'source': 'openstreetmap', 'license': 'ODbL 1.0', 'zone': zone['id'], 'bbox': list(zone['bbox']),
            'osm_base': data.get('osm3s', {}).get('timestamp_osm_base'), 'fetched_at': now_iso(), 'elements': els}


def toilets_open_data(zone):
    """Jeu ouvert des toilettes publiques (Lyon). Brut, tel que publié ; l'interprétation est dans build_snapshot.py."""
    src = zone['toilets_open_data']
    raw = get(src['url'], timeout=120)
    gj = json.loads(raw.decode('utf-8-sig'))
    feats = gj.get('features', [])
    keys = sorted({k for f in feats for k in (f.get('properties') or {})})
    # Les noms de champs n'ont pas pu être vérifiés hors CI : on les journalise pour contrôle humain.
    print('TOILETS', src['name'], 'features', len(feats), 'properties', json.dumps(keys, ensure_ascii=False), flush=True)
    print('TOILETS sample', json.dumps([f.get('properties') for f in feats[:2]], ensure_ascii=False)[:3000], flush=True)
    last_modified = None
    try:  # date de mise à jour publiée par data.gouv.fr pour cette ressource (jamais devinée)
        slug = src['dataset'].rstrip('/').rsplit('/', 1)[-1]
        meta = json.loads(get(f'https://www.data.gouv.fr/api/1/datasets/{slug}/', timeout=60))
        rid = src['url'].rstrip('/').rsplit('/', 1)[-1]
        res = next((r for r in meta.get('resources', []) if r.get('id') == rid), None)
        last_modified = (res or {}).get('last_modified') or meta.get('last_modified')
    except Exception as ex:
        print(f'::warning::date de mise à jour des toilettes non récupérée : {ex!r}', flush=True)
    return {'source': src['name'], 'license': src['license'], 'attribution': src['attribution'], 'dataset': src['dataset'],
            'url': src['url'], 'zone': zone['id'], 'last_modified': last_modified, 'fetched_at': now_iso(), 'geojson': gj}


def commons(zone, osm_obj, out_dir, cache_dir, client=None, log=print):
    """Photos Commons robustes : cache, tentatives, repli sur la dernière extraction valide. Ne lève jamais."""
    zdir = os.path.join(cache_dir, zone['id'])
    last_valid = os.path.join(zdir, 'commons-last.json.gz')
    previous, prev_from = cc.load_previous(
        [last_valid, os.path.join(out_dir, 'commons.json.gz')],
        snapshot_path=os.path.join(ROOT, 'backend', 'data', 'pilot', zone['snapshot']))
    if previous:
        log(f"COMMONS {zone['id']} dernière extraction valide : {prev_from} ({previous.get('fetched_at')}, {len(previous['photos'])} photos)", flush=True)
    cache = cc.ResponseCache(os.path.join(zdir, 'commons-responses.json'))
    if client is None:
        budget = float(os.environ.get('COMMONS_MAX_SECONDS', '900'))
        client = cc.CommonsClient(cache=cache, total_budget=budget, log=log)
    elif client.cache is None:
        client.cache = cache
    try:
        res, ok = cc.fetch_photos((osm_obj or {}).get('elements', []), client, previous=previous, log=log)
    except Exception as ex:  # filet de sécurité : jamais d'échec du job à cause de Commons
        log(f'::warning::Wikimedia Commons : erreur inattendue {ex!r} ; repli sur la dernière extraction valide.', flush=True)
        res, ok = (dict(previous, stale=True, staleReason=repr(ex)) if previous else None), bool(previous)
    try:
        cache.save()
    except OSError as ex:
        log(f'::warning::cache Commons non enregistré : {ex!r}', flush=True)
    if res is not None and not res.get('stale'):
        cc.write_gz_json(last_valid, res)
    if res is not None:
        log(f"COMMONS {zone['id']} photos {len(res['photos'])} stats {json.dumps(res.get('stats', {}))}", flush=True)
    return res


def block_name(zone, base):
    return base if zone['id'] == 'nancy' else f"{zone['id']}-{base}"


def emit(out_dir, name, obj, file_base=None):
    blob = gzip.compress(json.dumps(obj, ensure_ascii=False).encode(), 9)
    os.makedirs(out_dir, exist_ok=True)
    with open(os.path.join(out_dir, (file_base or name) + '.json.gz'), 'wb') as f:
        f.write(blob)
    b = base64.b64encode(blob).decode()
    chunks = [b[i:i + 60000] for i in range(0, len(b), 60000)]
    for i, c in enumerate(chunks):
        print(f'PILOT_DATA {name} {i + 1}/{len(chunks)} {c}', flush=True)


def run_zone(zone, parts, out_root, cache_dir):
    out_dir = os.path.join(out_root, zone['id'])
    ok = True
    results = {}
    for base in ('acceslibre', 'osm'):
        if base not in parts:
            continue
        try:
            results[base] = acceslibre(zone) if base == 'acceslibre' else osm(zone)
            emit(out_dir, block_name(zone, base), results[base], base)
        except Exception as ex:  # une source en panne ne bloque pas l'autre
            ok = False
            print(f"ERROR {zone['id']} {base}: {ex!r}", flush=True)
    if 'toilets' in parts and zone.get('toilets_open_data'):
        try:
            emit(out_dir, block_name(zone, 'toilets'), toilets_open_data(zone), 'toilets')
        except Exception as ex:  # source complémentaire : avertissement seulement
            print(f"::warning::{zone['id']} toilettes (données ouvertes) non récupérées : {ex!r}", flush=True)
    if 'commons' in parts:
        if 'osm' in results:
            res = commons(zone, results['osm'], out_dir, cache_dir)
            if res is not None:
                emit(out_dir, block_name(zone, 'commons'), res, 'commons')
        else:
            print(f"::warning::{zone['id']} photos Commons non mises à jour : extraction OSM indisponible.", flush=True)
    return ok


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--zone', default=os.environ.get('PILOT_ZONE', 'nancy'), help='nancy, lyon ou all (défaut : nancy)')
    ap.add_argument('--only', default='acceslibre,osm,commons,toilets')
    ap.add_argument('--out', default=os.path.join(HERE, 'out'))
    ap.add_argument('--cache-dir', default=os.environ.get('PILOT_CACHE_DIR', os.path.join(HERE, 'cache')))
    a = ap.parse_args(argv)
    parts = {p.strip() for p in a.only.split(',') if p.strip()}
    ok = True
    for zone in zones_from_arg(a.zone):
        print(f"== Zone {zone['id']} ({zone['label']})", flush=True)
        ok = run_zone(zone, parts, a.out, a.cache_dir) and ok
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
