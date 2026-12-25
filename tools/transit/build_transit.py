#!/usr/bin/env python3
"""Compacte un GTFS en un instantané JSON gzip lisible par l'API (backend/src/modules/move/transit.ts).

Usage : python3 -I build_transit.py <gtfs.zip> <osm-stops.json|-> <sortie.json.gz> [stan|tcl]

Réseaux : stan (Nancy, par défaut) ou tcl (Lyon). Pour TCL, le fichier se télécharge avec un compte
data.grandlyon.com et l'instantané ne doit pas être versionné : voir docs/TRANSPORTS_LYON.md.

Rien n'est inventé : l'accessibilité vient uniquement de wheelchair_boarding (GTFS) et des
balises wheelchair=* d'OpenStreetMap ; absente → null (« non renseignée »). Un passage sans horaire
publié est ignoré, jamais estimé.
"""
import csv, gzip, io, json, math, sys, zipfile, hashlib, datetime

NETWORKS = {
    'stan': {'name': 'GTFS STAN (Fluo Grand Est)', 'licence': 'Licence Ouverte / Etalab 2.0',
             'url': 'https://www.data.gouv.fr/api/1/datasets/r/6fa33c41-dc16-4328-a010-8ce2fcac10f0'},
    'tcl': {'name': 'GTFS TCL (SYTRAL Mobilités)', 'licence': 'Licence Mobilités',
            'url': 'https://www.data.gouv.fr/datasets/horaires-theoriques-du-reseau-transports-en-commun-lyonnais'},
}

def rows(z, name, optional=False):
    if optional and name not in z.namelist():
        return
    with z.open(name) as f:
        yield from csv.DictReader(io.TextIOWrapper(f, encoding='utf-8-sig', newline=''))

def secs(t):
    h, m, s = (int(x) for x in t.split(':'))
    return h * 3600 + m * 60 + s

def dist_m(a, b, c, d):
    r = 6371000
    p1, p2 = math.radians(a), math.radians(c)
    dp, dl = p2 - p1, math.radians(d - b)
    x = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(x))

def main(zip_path, osm_path, out_path, network='stan'):
    if network not in NETWORKS:
        sys.exit(f'Réseau inconnu : {network} (attendu : {", ".join(NETWORKS)})')
    raw = open(zip_path, 'rb').read()
    z = zipfile.ZipFile(io.BytesIO(raw))
    if any(True for _ in rows(z, 'frequencies.txt', True)):
        sys.exit('frequencies.txt non pris en charge : des passages manqueraient sans le dire')
    feed = next(rows(z, 'feed_info.txt', True), {})  # facultatif dans la norme GTFS
    agency = next(rows(z, 'agency.txt'))
    # Arrêts physiques (location_type 0/vide) seulement.
    stops, sidx = [], {}
    for r in rows(z, 'stops.txt'):
        if r.get('location_type') not in ('', '0', None):
            continue
        wb = r.get('wheelchair_boarding') or ''
        sidx[r['stop_id']] = len(stops)
        stops.append({'id': r['stop_id'], 'name': r['stop_name'].strip(), 'lat': round(float(r['stop_lat']), 6),
                      'lon': round(float(r['stop_lon']), 6), 'parent': r.get('parent_station') or None,
                      'gtfsWheelchair': {'1': 'yes', '2': 'no'}.get(wb), 'osmWheelchair': None, 'osmId': None})
    # Accessibilité déclarée dans OSM : arrêt OSM le plus proche (≤ 30 m) portant le même nom ou un nom proche.
    osm_matched = 0
    if osm_path != '-':
        osm = json.load(open(osm_path, encoding='utf-8'))
        els = [e for e in osm.get('elements', []) if e.get('type') == 'node' and 'wheelchair' in e.get('tags', {})]
        for s in stops:
            best = None
            for e in els:
                d = dist_m(s['lat'], s['lon'], e['lat'], e['lon'])
                if d <= 30 and (best is None or d < best[0]):
                    best = (d, e)
            if best:
                w = best[1]['tags']['wheelchair']
                if w in ('yes', 'no', 'limited'):
                    s['osmWheelchair'] = w
                    s['osmId'] = best[1]['id']
                    osm_matched += 1
    routes, ridx = [], {}
    for r in rows(z, 'routes.txt'):
        ridx[r['route_id']] = len(routes)
        routes.append({'id': r['route_id'], 'short': r.get('route_short_name') or r.get('route_long_name') or '', 'long': r.get('route_long_name') or '',
                       'type': int(r['route_type']), 'color': r.get('route_color') or None})
    # Services : liste explicite des dates actives (calendar + exceptions).
    active = {}
    for r in rows(z, 'calendar.txt', True):
        d0 = datetime.date(int(r['start_date'][:4]), int(r['start_date'][4:6]), int(r['start_date'][6:]))
        d1 = datetime.date(int(r['end_date'][:4]), int(r['end_date'][4:6]), int(r['end_date'][6:]))
        days = [r[k] == '1' for k in ('monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday')]
        s = active.setdefault(r['service_id'], set())
        d = d0
        while d <= d1:
            if days[d.weekday()]:
                s.add(d.strftime('%Y%m%d'))
            d += datetime.timedelta(days=1)
    for r in rows(z, 'calendar_dates.txt', True):
        s = active.setdefault(r['service_id'], set())
        (s.add if r['exception_type'] == '1' else s.discard)(r['date'])
    services, svidx = [], {}
    for k, v in active.items():
        svidx[k] = len(services)
        services.append(sorted(v))
    trips_meta = {}
    for r in rows(z, 'trips.txt'):
        trips_meta[r['trip_id']] = (ridx[r['route_id']], svidx.get(r['service_id']), r.get('trip_headsign') or '',
                                    {'1': 'yes', '2': 'no'}.get(r.get('wheelchair_accessible') or ''))
    st, untimed = {}, 0
    for r in rows(z, 'stop_times.txt'):
        if r['stop_id'] not in sidx:
            continue
        if not r['arrival_time'].strip() or not r['departure_time'].strip():
            untimed += 1
            continue
        st.setdefault(r['trip_id'], []).append((int(r['stop_sequence']), sidx[r['stop_id']], secs(r['arrival_time']), secs(r['departure_time'])))
    # Trajets : [route, service, headsign, wheelchair, pattern, t0, deltas...]
    patterns, pidx, trips, headsigns, hidx = [], {}, [], [], {}
    for tid, seq in st.items():
        meta = trips_meta.get(tid)
        if not meta or meta[1] is None or len(seq) < 2:
            continue
        seq.sort()
        pat = tuple(s[1] for s in seq)
        if pat not in pidx:
            pidx[pat] = len(patterns)
            patterns.append(list(pat))
        h = meta[2]
        if h not in hidx:
            hidx[h] = len(headsigns)
            headsigns.append(h)
        times = []
        prev = seq[0][3]
        times.append(prev)
        for s in seq[1:]:
            times.append(s[2] - prev)  # arrivée relative au départ précédent
            times.append(s[3] - s[2])  # arrêt
            prev = s[3]
        trips.append([meta[0], meta[1], hidx[h], meta[3], pidx[pat], times])
    transfers = []
    for r in rows(z, 'transfers.txt', True):
        if r.get('transfer_type') == '3':
            continue  # correspondance déclarée impossible
        if r['from_stop_id'] in sidx and r['to_stop_id'] in sidx and r['from_stop_id'] != r['to_stop_id']:
            transfers.append([sidx[r['from_stop_id']], sidx[r['to_stop_id']], int(r.get('min_transfer_time') or 0)])
    # Période annoncée par le fichier, sinon celle où quelque chose circule.
    used = sorted({d for sv in {t[1] for t in trips} for d in services[sv]})
    if not used:
        sys.exit('Aucune course datée dans ce fichier')
    net = NETWORKS[network]
    out = {
        'source': {'name': net['name'], 'agency': agency['agency_name'], 'agencyUrl': agency['agency_url'],
                   'agencyPhone': agency.get('agency_phone') or None,
                   'licence': net['licence'],
                   'url': net['url'],
                   'feedVersion': feed.get('feed_version') or None, 'validFrom': feed.get('feed_start_date') or used[0],
                   'validTo': feed.get('feed_end_date') or used[-1],
                   'sha256': hashlib.sha256(raw).hexdigest(), 'osmMatchedStops': osm_matched,
                   'gtfsWheelchairStops': sum(1 for s in stops if s['gtfsWheelchair']),
                   'gtfsWheelchairTrips': sum(1 for t in trips if t[3])},
        'stops': stops, 'routes': routes, 'services': services, 'headsigns': headsigns,
        'patterns': patterns, 'trips': trips, 'transfers': transfers,
    }
    with gzip.open(out_path, 'wt', encoding='utf-8') as f:
        json.dump(out, f, ensure_ascii=False, separators=(',', ':'))
    print(json.dumps({k: (len(v) if isinstance(v, list) else v) for k, v in out.items() if k != 'source'}), json.dumps(out['source'], ensure_ascii=False))
    if untimed:
        print(f'{untimed} passage(s) sans horaire publié, ignoré(s)')

if __name__ == '__main__':
    if len(sys.argv) not in (4, 5):
        sys.exit(__doc__)
    main(*sys.argv[1:5])
