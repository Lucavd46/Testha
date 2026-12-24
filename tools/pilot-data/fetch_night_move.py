#!/usr/bin/env python3
"""Phase 2 — données ouvertes pour Freedom Night (événements) et Freedom Move (transports).

  - Événements : DATAtourisme, export quotidien des « événements touristiques » (data.gouv.fr),
    Licence Ouverte / Etalab. Filtré par zone (Grand Nancy, Métropole de Lyon), événements non terminés.
    Le JSON-LD national (≈ 650 Mo) est lu en flux UNE seule fois pour toutes les zones demandées.
  - Transports : GTFS du réseau STAN (Métropole du Grand Nancy / Fluo Grand Est), Licence Ouverte.
    Lyon : GTFS TCL non branché (compte data.grandlyon.com + « Licence Mobilités », voir DATA_SOURCES.md).

Usage : PHASE2_PARTS=osm,events,gtfs python3 fetch_night_move.py [--zone nancy|lyon|all]
Lancé en CI. Sortie : out/<zone>/*.gz + lignes PILOT_DATA (base64) dans le journal
(noms historiques pour Nancy, préfixe « lyon- » pour Lyon).
"""
import argparse, base64, csv, gzip, io, json, os, sys, time, urllib.parse, urllib.request, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from zones import in_bbox, zones_from_arg  # noqa: E402
from commons_client import USER_AGENT  # noqa: E402

OUT = os.path.join(HERE, 'out')
UA = {'User-Agent': USER_AGENT}
TODAY = time.strftime('%Y-%m-%d', time.gmtime())

CSV_URL = 'https://www.data.gouv.fr/api/1/datasets/r/dd0510e1-5be5-491d-bbba-3bd2c37371c2'
JSONLD_URL = 'https://www.data.gouv.fr/api/1/datasets/r/b3ff8ed5-06f1-429e-a452-d2dabc52cdb4'
GTFS_URLS = [
    ('fluo-stan', 'https://www.data.gouv.fr/api/1/datasets/r/6fa33c41-dc16-4328-a010-8ce2fcac10f0'),
    ('grand-nancy-historique', 'https://www.data.gouv.fr/api/1/datasets/r/22ff00b8-aa07-4f01-af47-8f198964bb1a'),
]


def get(url, timeout=900):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=timeout) as r:
        return r.read(), r.geturl()


def block_name(zone, name):
    return name if zone['id'] == 'nancy' else f"{zone['id']}-{name}"


def emit(zone, name, raw: bytes):
    blob = gzip.compress(raw, 9)
    d = os.path.join(OUT, zone['id'])
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, name + '.gz'), 'wb') as f:
        f.write(blob)
    b = base64.b64encode(blob).decode()
    chunks = [b[i:i + 60000] for i in range(0, len(b), 60000)]
    label = block_name(zone, name)
    for i, c in enumerate(chunks):
        print(f'PILOT_DATA {label} {i + 1}/{len(chunks)} {c}', flush=True)


def zone_of(zones, lat, lon):
    """Première zone dont l'emprise « événements » contient le point (les zones ne se chevauchent pas)."""
    return next((z for z in zones if in_bbox(z['events_bbox'], lat, lon)), None)


def events_csv(zones):
    raw, final = get(CSV_URL)
    if raw[:2] == b'\x1f\x8b':  # servi compressé (miroir data.cquest.org)
        raw = gzip.decompress(raw)
    text = raw.decode('utf-8-sig', 'replace')
    rows = list(csv.DictReader(io.StringIO(text, newline='')))
    print('EVENTS csv url', final, 'rows', len(rows), 'columns', list(rows[0].keys()) if rows else [], flush=True)
    per_zone = {z['id']: [] for z in zones}
    for r in rows:
        z = zone_of(zones, r.get('latitude'), r.get('longitude'))
        if z and (r.get('enddate') or r.get('startdate') or '')[:10] >= TODAY:
            per_zone[z['id']].append(r)
    fetched = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
    out = {}
    for z in zones:
        print(f"EVENTS csv {z['id']} kept", len(per_zone[z['id']]), flush=True)
        out[z['id']] = {'source': 'datatourisme', 'license': 'Licence Ouverte / Etalab', 'url': final, 'zone': z['id'],
                        'fetched_at': fetched, 'rows': per_zone[z['id']]}
    return out


def events_jsonld(zone_ids, zones):
    """Lit le JSON-LD en flux (ijson) une seule fois ; chaque fiche va à la zone de ses coordonnées
    (ou, sans coordonnées, à la zone dont le CSV citait l'identifiant)."""
    import ijson  # installé par le workflow
    req = urllib.request.Request(JSONLD_URL, headers=UA)
    out = {z['id']: [] for z in zones}
    with urllib.request.urlopen(req, timeout=1800) as r:
        stream = r
        # le fichier peut être servi compressé (zip ou gzip) : on détecte
        head = r.peek(4) if hasattr(r, 'peek') else b''
        if head[:2] == b'\x1f\x8b':
            stream = gzip.GzipFile(fileobj=r)
        items = ijson.items(stream, '@graph.item')
        n = 0
        samples = []
        for it in items:
            n += 1
            ident = str(it.get('@id', ''))
            lat, lon = find_geo(it)
            z = zone_of(zones, lat, lon)
            if z is None:
                tail = ident.rsplit('/', 1)[-1]
                z = next((zz for zz in zones if tail and tail in zone_ids.get(zz['id'], ())), None)
            if z is not None:
                out[z['id']].append(json.loads(json.dumps(it, default=str)))
            elif len(samples) < 2:
                samples.append(json.loads(json.dumps(it, default=str)))
    for z in zones:
        print(f"EVENTS jsonld {z['id']} scanned", n, 'kept', len(out[z['id']]), flush=True)
    if not any(out.values()):
        print('EVENTS jsonld sample', json.dumps(samples, ensure_ascii=False)[:6000], flush=True)
    return out


def find_geo(o, depth=0):
    """Cherche récursivement une paire latitude/longitude (clés « …latitude » / « …longitude »)."""
    if depth > 8:
        return None, None
    if isinstance(o, dict):
        lat = next((v for k, v in o.items() if str(k).lower().endswith('latitude')), None)
        lon = next((v for k, v in o.items() if str(k).lower().endswith('longitude')), None)
        if lat is not None and lon is not None:
            unwrap = lambda v: (v.get('@value') if isinstance(v, dict) else v[0] if isinstance(v, list) and v else v)
            return unwrap(lat), unwrap(lon)
        for v in o.values():
            r = find_geo(v, depth + 1)
            if r[0] is not None:
                return r
    elif isinstance(o, list):
        for v in o:
            r = find_geo(v, depth + 1)
            if r[0] is not None:
                return r
    return None, None


def gtfs(zone):
    report = []
    for name, url in GTFS_URLS:
        try:
            raw, final = get(url)
            z = zipfile.ZipFile(io.BytesIO(raw))
            names = z.namelist()
            info = {'name': name, 'url': final, 'size': len(raw), 'files': names}
            if 'calendar.txt' in names:
                cal = list(csv.DictReader(io.TextIOWrapper(z.open('calendar.txt'), 'utf-8-sig')))
                info['calendar'] = (min(c['start_date'] for c in cal), max(c['end_date'] for c in cal)) if cal else None
            if 'calendar_dates.txt' in names:
                cd = list(csv.DictReader(io.TextIOWrapper(z.open('calendar_dates.txt'), 'utf-8-sig')))
                info['calendar_dates'] = (min(c['date'] for c in cd), max(c['date'] for c in cd)) if cd else None
            stops = list(csv.DictReader(io.TextIOWrapper(z.open('stops.txt'), 'utf-8-sig')))
            wb = {}
            for s in stops:
                wb[s.get('wheelchair_boarding', 'absent')] = wb.get(s.get('wheelchair_boarding', 'absent'), 0) + 1
            info['stops'] = len(stops)
            info['wheelchair_boarding'] = wb
            trips = list(csv.DictReader(io.TextIOWrapper(z.open('trips.txt'), 'utf-8-sig')))
            wa = {}
            for t in trips:
                wa[t.get('wheelchair_accessible', 'absent')] = wa.get(t.get('wheelchair_accessible', 'absent'), 0) + 1
            info['trips'] = len(trips)
            info['wheelchair_accessible'] = wa
            if 'feed_info.txt' in names:
                info['feed_info'] = list(csv.DictReader(io.TextIOWrapper(z.open('feed_info.txt'), 'utf-8-sig')))
            print('GTFS', json.dumps(info, ensure_ascii=False), flush=True)
            report.append(info)
            emit(zone, f'gtfs-{name}.zip', raw)
        except Exception as ex:
            print(f'ERROR gtfs {name}: {ex!r}', flush=True)
    return report


def osm_stops(zone):
    """Arrêts de bus/tram avec tag wheelchair dans OSM (le GTFS STAN ne renseigne pas wheelchair_boarding)."""
    s, w, n, e = zone['events_bbox']
    q = f"""[out:json][timeout:120];
(
  node["highway"="bus_stop"]({s},{w},{n},{e});
  node["public_transport"="platform"]({s},{w},{n},{e});
);
out meta;"""
    body = urllib.parse.urlencode({'data': q}).encode()
    for attempt in range(6):
        url = ['https://overpass-api.de/api/interpreter', 'https://overpass.kumi.systems/api/interpreter'][attempt % 2]
        try:
            with urllib.request.urlopen(urllib.request.Request(url, data=body, headers=UA), timeout=300) as r:
                data = json.loads(r.read())
            els = data.get('elements', [])
            wb = {}
            for el in els:
                k = el.get('tags', {}).get('wheelchair', 'absent')
                wb[k] = wb.get(k, 0) + 1
            print('OSMSTOPS', len(els), json.dumps(wb), flush=True)
            return {'source': 'openstreetmap', 'license': 'ODbL 1.0', 'osm_base': data.get('osm3s', {}).get('timestamp_osm_base'), 'elements': els}
        except Exception as ex:
            print(f'OSMSTOPS retry {attempt + 1}: {ex!r}', flush=True)
            time.sleep(15 * (attempt + 1))
    raise RuntimeError('overpass indisponible')



def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument('--zone', default=os.environ.get('PILOT_ZONE', 'nancy'), help='nancy, lyon ou all (défaut : nancy)')
    a = ap.parse_args(argv)
    zones = zones_from_arg(a.zone)
    parts = set(os.environ.get('PHASE2_PARTS', 'osm,events,gtfs').split(','))
    ok = True
    for zone in zones:
        # Arrêts OSM et GTFS : utiles seulement là où un GTFS exploitable est branché.
        if not zone['gtfs']:
            if parts & {'osm', 'gtfs'}:
                print(f"::notice::{zone['id']} : transports « à venir » (GTFS non branché, voir DATA_SOURCES.md) ; arrêts OSM et GTFS ignorés.", flush=True)
            continue
        try:
            if 'osm' in parts:
                emit(zone, 'osm-stops.json', json.dumps(osm_stops(zone), ensure_ascii=False).encode())
        except Exception as ex:
            ok = False
            print(f"ERROR {zone['id']} osm stops: {ex!r}", flush=True)
        try:
            if 'gtfs' in parts:
                gtfs(zone)
        except Exception as ex:
            ok = False
            print(f"ERROR {zone['id']} gtfs: {ex!r}", flush=True)
    if 'events' in parts:
        try:
            ev = events_csv(zones)
            for zone in zones:
                emit(zone, 'events-csv.json', json.dumps(ev[zone['id']], ensure_ascii=False).encode())
            try:
                ids = {z: {r['id'].rsplit('/', 1)[-1] for r in ev[z]['rows'] if r.get('id')} for z in ev}
                details = events_jsonld(ids, zones)
                for zone in zones:
                    emit(zone, 'events-jsonld.json', json.dumps(details[zone['id']], ensure_ascii=False).encode())
            except Exception as ex:
                ok = False
                print(f'ERROR events jsonld: {ex!r}', flush=True)
        except Exception as ex:
            ok = False
            print(f'ERROR events: {ex!r}', flush=True)
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
