#!/usr/bin/env python3
"""Compacte un GTFS (STAN, Fluo Grand Est, Licence Ouverte) en un instantané JSON gzip
lisible par l'API (backend/src/modules/move/transit.ts).

Usage : python3 -I build_transit.py <gtfs.zip> <osm-stops.json|-> <sortie.json.gz>

Rien n'est inventé : l'accessibilité vient uniquement de wheelchair_boarding (GTFS) et des
balises wheelchair=* d'OpenStreetMap ; absente → null (« non renseignée »).
"""
import csv, gzip, io, json, math, sys, zipfile, hashlib, datetime

def rows(z, name):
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

def main(zip_path, osm_path, out_path):
    raw = open(zip_path, 'rb').read()
    z = zipfile.ZipFile(io.BytesIO(raw))
    feed = next(rows(z, 'feed_info.txt'))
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
        routes.append({'id': r['route_id'], 'short': r['route_short_name'], 'long': r['route_long_name'],
                       'type': int(r['route_type']), 'color': r.get('route_color') or None})
    # Services : liste explicite des dates actives (calendar + exceptions).
    active = {}
    for r in rows(z, 'calendar.txt'):
        d0 = datetime.date(int(r['start_date'][:4]), int(r['start_date'][4:6]), int(r['start_date'][6:]))
        d1 = datetime.date(int(r['end_date'][:4]), int(r['end_date'][4:6]), int(r['end_date'][6:]))
        days = [r[k] == '1' for k in ('monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday')]
        s = active.setdefault(r['service_id'], set())
        d = d0
        while d <= d1:
            if days[d.weekday()]:
                s.add(d.strftime('%Y%m%d'))
            d += datetime.timedelta(days=1)
    for r in rows(z, 'calendar_dates.txt'):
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
    st = {}
    for r in rows(z, 'stop_times.txt'):
        if r['stop_id'] not in sidx:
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
    for r in rows(z, 'transfers.txt'):
        if r['from_stop_id'] in sidx and r['to_stop_id'] in sidx and r['from_stop_id'] != r['to_stop_id']:
            transfers.append([sidx[r['from_stop_id']], sidx[r['to_stop_id']], int(r['min_transfer_time'] or 0)])
    out = {
        'source': {'name': 'GTFS STAN (Fluo Grand Est)', 'agency': agency['agency_name'], 'agencyUrl': agency['agency_url'],
                   'agencyPhone': agency.get('agency_phone') or None,
                   'licence': 'Licence Ouverte / Etalab 2.0',
                   'url': 'https://www.data.gouv.fr/api/1/datasets/r/6fa33c41-dc16-4328-a010-8ce2fcac10f0',
                   'feedVersion': feed.get('feed_version'), 'validFrom': feed['feed_start_date'], 'validTo': feed['feed_end_date'],
                   'sha256': hashlib.sha256(raw).hexdigest(), 'osmMatchedStops': osm_matched,
                   'gtfsWheelchairStops': sum(1 for s in stops if s['gtfsWheelchair']),
                   'gtfsWheelchairTrips': sum(1 for t in trips if t[3])},
        'stops': stops, 'routes': routes, 'services': services, 'headsigns': headsigns,
        'patterns': patterns, 'trips': trips, 'transfers': transfers,
    }
    with gzip.open(out_path, 'wt', encoding='utf-8') as f:
        json.dump(out, f, ensure_ascii=False, separators=(',', ':'))
    print(json.dumps({k: (len(v) if isinstance(v, list) else v) for k, v in out.items() if k != 'source'}), json.dumps(out['source']))

if __name__ == '__main__':
    main(*sys.argv[1:4])
