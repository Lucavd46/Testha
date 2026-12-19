#!/usr/bin/env python3
"""Récupère les données brutes de la zone pilote (Nancy, Vandœuvre-lès-Nancy).

Sources (licences vérifiées le 19/12/2026, voir DATA_SOURCES.md) :
  - Acceslibre (data.gouv.fr) — Licence Ouverte 2.0, attribution + date de mise à jour ;
  - OpenStreetMap via Overpass — ODbL, « © les contributeurs d'OpenStreetMap ».

Lancé en CI (les hôtes ne sont pas joignables depuis l'environnement de développement).
Sortie : fichiers gzip dans out/ + copie base64 dans le journal (lignes PILOT_DATA).
"""
import base64, csv, gzip, io, json, os, re, sys, time, unicodedata, urllib.parse, urllib.request

OUT = os.path.join(os.path.dirname(__file__), 'out')
os.makedirs(OUT, exist_ok=True)
UA = {'User-Agent': 'unlimited-pilot-import/0.1 (open data reuse)'}
COMMUNES = {'nancy', 'vandoeuvre-les-nancy', 'vandoeuvre les nancy'}
POSTCODES = {'54000', '54100', '54500'}
BBOX = (48.640, 6.120, 48.720, 6.230)  # sud, ouest, nord, est


def norm(s):
    s = unicodedata.normalize('NFD', s or '').encode('ascii', 'ignore').decode().lower().strip()
    return s.replace('œ', 'oe')


def get(url, data=None, timeout=300):
    req = urllib.request.Request(url, data=data, headers=UA)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def acceslibre():
    meta = json.loads(get('https://www.data.gouv.fr/api/1/datasets/acceslibre/'))
    res = [r for r in meta['resources'] if r.get('format', '').lower() == 'csv']
    res.sort(key=lambda r: 'with-web-url' in r['title'])  # préfère acceslibre.csv (plus léger)
    r = res[0]
    print('ACCESLIBRE resource', r['title'], r.get('last_modified'), r['url'], flush=True)
    raw = get(r['url'], timeout=900).decode('utf-8-sig')
    rows = list(csv.DictReader(io.StringIO(raw)))
    print('ACCESLIBRE total rows', len(rows), 'columns', list(rows[0].keys()), flush=True)
    keep = [x for x in rows if norm(x.get('commune', '')) in COMMUNES or (x.get('code_postal') or '')[:5] in POSTCODES and norm(x.get('commune', '')).startswith(('nancy', 'vandoeuvre'))]
    print('ACCESLIBRE kept', len(keep), flush=True)
    return {'source': 'acceslibre', 'license': 'Licence Ouverte 2.0', 'resource': r['title'], 'last_modified': r.get('last_modified'),
            'url': r['url'], 'fetched_at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'rows': keep}


OVERPASS = ['https://overpass-api.de/api/interpreter', 'https://overpass.kumi.systems/api/interpreter',
            'https://overpass.private.coffee/api/interpreter']


def osm():
    s, w, n, e = BBOX
    q = f"""[out:json][timeout:120];
(
  nwr["amenity"~"^(restaurant|bar|cafe|pub|fast_food|cinema|theatre|nightclub|toilets|arts_centre)$"]["wheelchair"]({s},{w},{n},{e});
  nwr["tourism"="museum"]["wheelchair"]({s},{w},{n},{e});
);
out center tags;"""
    body = urllib.parse.urlencode({'data': q}).encode()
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
            time.sleep(10 * (attempt + 1))
    if data is None:
        raise last
    els = data.get('elements', [])
    print('OSM elements', len(els), 'osm_base', data.get('osm3s', {}).get('timestamp_osm_base'), flush=True)
    return {'source': 'openstreetmap', 'license': 'ODbL 1.0', 'osm_base': data.get('osm3s', {}).get('timestamp_osm_base'),
            'fetched_at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'elements': els}


def commons(osm_obj):
    """Photos authentiques : uniquement les catégories Wikimedia Commons citées par OSM, sous licence libre."""
    def api(params):
        u = 'https://commons.wikimedia.org/w/api.php?' + urllib.parse.urlencode({**params, 'format': 'json'})
        for attempt in range(4):
            try:
                return json.loads(get(u, timeout=60))
            except Exception:
                time.sleep(5 * (attempt + 1))
        raise RuntimeError('commons indisponible')
    def p18(qid):
        u = 'https://www.wikidata.org/w/api.php?' + urllib.parse.urlencode({'action': 'wbgetclaims', 'entity': qid, 'property': 'P18', 'format': 'json'})
        try:
            claims = json.loads(get(u, timeout=60)).get('claims', {}).get('P18', [])
            return ['File:' + c['mainsnak']['datavalue']['value'] for c in claims if 'datavalue' in c['mainsnak']]
        except Exception:
            return []
    out = {}
    for el in osm_obj['elements']:
        tags = el['tags']
        cat = tags.get('wikimedia_commons', '')
        files = []
        if cat.startswith('File:'):
            files = [cat]
        elif cat.startswith('Category:'):
            m = api({'action': 'query', 'list': 'categorymembers', 'cmtitle': cat, 'cmtype': 'file', 'cmlimit': '20'})
            files = [x['title'] for x in m['query']['categorymembers']]
        if not files and re.fullmatch(r'Q\d+', tags.get('wikidata', '')):
            files = p18(tags['wikidata'])
        files = [f for f in files if f.lower().endswith(('.jpg', '.jpeg'))]
        if not files:
            continue
        ii = api({'action': 'query', 'titles': '|'.join(files[:20]), 'prop': 'imageinfo', 'iiprop': 'url|extmetadata|size', 'iiurlwidth': '1280'})
        for page in sorted(ii['query']['pages'].values(), key=lambda p: p['title']):
            i = page['imageinfo'][0]
            md = i.get('extmetadata', {})
            lic = md.get('LicenseShortName', {}).get('value', '')
            if not any(k in lic for k in ('CC BY', 'CC0', 'Public domain', 'Domaine public')) or i['width'] < i['height']:
                continue
            out[f"{el['type']}/{el['id']}"] = {'file': page['title'], 'thumb': i.get('thumburl'), 'page': i['descriptionurl'], 'license': lic,
                                                'artist': md.get('Artist', {}).get('value', ''), 'date': md.get('DateTimeOriginal', {}).get('value', '')}
            break
        time.sleep(1)
    print('COMMONS candidates', sum(1 for e in osm_obj['elements'] if e['tags'].get('wikimedia_commons') or e['tags'].get('wikidata')), flush=True)
    print('COMMONS photos', len(out), flush=True)
    return {'source': 'wikimedia_commons', 'fetched_at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'photos': out}


def emit(name, obj):
    blob = gzip.compress(json.dumps(obj, ensure_ascii=False).encode(), 9)
    open(os.path.join(OUT, name + '.json.gz'), 'wb').write(blob)
    b = base64.b64encode(blob).decode()
    chunks = [b[i:i + 60000] for i in range(0, len(b), 60000)]
    for i, c in enumerate(chunks):
        print(f'PILOT_DATA {name} {i + 1}/{len(chunks)} {c}', flush=True)


ok = True
results = {}
for name, fn in (('acceslibre', acceslibre), ('osm', osm), ('commons', lambda: commons(results['osm']))):
    try:
        results[name] = fn()
        emit(name, results[name])
    except Exception as ex:  # une source en panne ne bloque pas l'autre
        ok = False
        print(f'ERROR {name}: {ex!r}', flush=True)
sys.exit(0 if ok else 1)
