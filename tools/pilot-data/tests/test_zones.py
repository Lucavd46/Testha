"""Tests hors ligne du paramétrage par zone (Nancy inchangé, Lyon ajouté).

Toutes les lignes Acceslibre, objets OSM, toilettes et événements ci-dessous sont des FIXTURES DE TEST
construites à la main (noms et identifiants fictifs, « fixture » dans le nom). Ce ne sont pas des
données réelles de Lyon et elles ne sont jamais écrites dans backend/data/pilot/.
"""
import base64
import gzip
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import build_events  # noqa: E402
import build_snapshot  # noqa: E402
import decode_log  # noqa: E402
import fetch  # noqa: E402
import zones  # noqa: E402

LYON = zones.get_zone('lyon')
NANCY = zones.get_zone('nancy')


def write_gz(d, name, obj):
    with open(os.path.join(d, name + '.json.gz'), 'wb') as f:
        f.write(gzip.compress(json.dumps(obj).encode()))


def acc_row(id_, name, commune, cp, lat, lon, activite='Restaurant', **kw):
    r = {'id': id_, 'name': name, 'commune': commune, 'postal_code': cp, 'latitude': str(lat), 'longitude': str(lon),
         'activite': activite, 'numero': '1', 'voie': 'rue Fixture'}
    r.update(kw)
    return r


class ZoneTests(unittest.TestCase):
    def test_metropole_has_58_communes(self):
        self.assertEqual(len(zones.LYON_COMMUNES), 58)
        self.assertEqual(len(set(zones.LYON_COMMUNES)), 58)

    def test_commune_matching(self):
        for c in ('Lyon', 'Lyon 3e Arrondissement', 'LYON 1ER ARRONDISSEMENT', 'Villeurbanne', 'Écully', 'ecully',
                  "Marcy-l'Étoile", 'Sainte-Foy-lès-Lyon', 'Oullins', 'Oullins-Pierre-Bénite'):
            self.assertTrue(zones.commune_in_zone(LYON, c), c)
        for c in ('Lyonnais', 'Vienne', 'Miribel', 'Nancy', ''):
            self.assertFalse(zones.commune_in_zone(LYON, c), c)

    def test_acceslibre_filters(self):
        self.assertTrue(zones.acceslibre_row_in_zone(LYON, {'commune': 'Lyon 7e Arrondissement', 'postal_code': '69007'}))
        self.assertFalse(zones.acceslibre_row_in_zone(LYON, {'commune': 'Lyon', 'postal_code': '01000'}))
        self.assertFalse(zones.acceslibre_row_in_zone(LYON, {'commune': 'Tarare', 'postal_code': '69170'}))
        # Nancy : règle historique conservée
        self.assertTrue(zones.acceslibre_row_in_zone(NANCY, {'commune': 'Vandœuvre-lès-Nancy', 'code_postal': '54500'}))
        self.assertTrue(zones.acceslibre_row_in_zone(NANCY, {'commune': 'Vandoeuvre-lès-Nancy', 'code_postal': '54500'}))
        self.assertFalse(zones.acceslibre_row_in_zone(NANCY, {'commune': 'Lyon', 'postal_code': '69001'}))

    def test_zones_from_arg(self):
        self.assertEqual([z['id'] for z in zones.zones_from_arg('all')], ['nancy', 'lyon'])
        self.assertEqual([z['id'] for z in zones.zones_from_arg('lyon')], ['lyon'])
        with self.assertRaises(SystemExit):
            zones.zones_from_arg('paris')

    def test_zone_bboxes_do_not_overlap(self):
        a, b = NANCY['events_bbox'], LYON['events_bbox']
        self.assertTrue(a[2] < b[0] or b[2] < a[0] or a[3] < b[1] or b[3] < a[1])

    def test_overpass_query(self):
        qn = fetch.overpass_query(NANCY)
        self.assertNotIn('toilets:wheelchair', qn)  # requête Nancy historique inchangée
        self.assertIn('48.64,6.12,48.72,6.23', qn)
        ql = fetch.overpass_query(LYON)
        self.assertIn('["toilets:wheelchair"]', ql)
        self.assertIn('45.55,4.66,45.93,5.07', ql)
        self.assertIn('out center meta', ql)

    def test_block_names(self):
        self.assertEqual(fetch.block_name(NANCY, 'osm'), 'osm')
        self.assertEqual(fetch.block_name(LYON, 'osm'), 'lyon-osm')


class BuildLyonSnapshotTests(unittest.TestCase):
    def build(self, toilets_props=None, extra_osm=()):
        d = tempfile.mkdtemp()
        self.addCleanup(lambda: __import__('shutil').rmtree(d))
        write_gz(d, 'acceslibre', {'last_modified': '2026-12-20T00:00:00Z', 'fetched_at': '2026-12-20T10:00:00Z', 'rows': [
            acc_row('fixture-acc-1', 'RESTAURANT FIXTURE', 'Lyon 2e Arrondissement', '69002', 45.7500, 4.8300,
                    entree_plain_pied='True', sanitaires_presence='True', sanitaires_adaptes='True'),
            acc_row('fixture-acc-2', 'Bar fixture', 'Villeurbanne', '69100', 45.7700, 4.8800, activite='Café, bar, brasserie'),
            acc_row('fixture-acc-3', 'Toilettes fixture', 'Oullins', '69600', 45.7140, 4.8070, activite='Toilettes publiques'),
        ]})
        write_gz(d, 'osm', {'osm_base': '2026-12-20T09:00:00Z', 'fetched_at': '2026-12-20T09:05:00Z', 'elements': [
            {'type': 'node', 'id': 101, 'lat': 45.7600, 'lon': 4.8400, 'timestamp': '2025-01-01T00:00:00Z',
             'tags': {'amenity': 'bar', 'name': 'Bar OSM fixture', 'wheelchair': 'limited', 'toilets:wheelchair': 'no'}},
            {'type': 'node', 'id': 102, 'lat': 45.7500, 'lon': 4.8301, 'tags': {'amenity': 'restaurant', 'name': 'Restaurant Fixture', 'wheelchair': 'yes'}},
            {'type': 'node', 'id': 103, 'lat': 45.7650, 'lon': 4.8350, 'tags': {'amenity': 'toilets', 'wheelchair': 'yes'}},
            *extra_osm,
        ]})
        if toilets_props is not None:
            write_gz(d, 'toilets', {'source': 'ville_de_lyon', 'license': 'Licence Ouverte 2.0',
                                    'attribution': 'Ville de Lyon – fixture', 'dataset': 'https://example.invalid/dataset',
                                    'last_modified': None, 'fetched_at': '2026-12-20T09:10:00Z', 'geojson': {'type': 'FeatureCollection', 'features': [
                                        {'type': 'Feature', 'geometry': {'type': 'Point', 'coordinates': [4.8350, 45.7650]}, 'properties': toilets_props},
                                        {'type': 'Feature', 'geometry': {'type': 'Point', 'coordinates': [4.8500, 45.7400]},
                                         'properties': {'gid': 'fixture-t2', 'nom': 'Sanisette fixture'}},
                                    ]}})
        return build_snapshot.build(d, LYON)

    def test_sources_licences_dates_and_cities(self):
        snap = self.build()
        by = {p['externalId']: p for p in snap['places']}
        self.assertEqual(snap['meta']['zoneId'], 'lyon')
        self.assertEqual(snap['meta']['bbox'], list(LYON['bbox']))
        self.assertEqual(by['fixture-acc-1']['city'], 'Lyon')
        self.assertEqual(by['fixture-acc-1']['name'], 'Restaurant Fixture')
        self.assertEqual(by['fixture-acc-2']['city'], 'Villeurbanne')
        self.assertEqual(by['fixture-acc-3']['city'], 'Oullins-Pierre-Bénite')
        self.assertEqual(by['fixture-acc-3']['category'], 'TOILET')
        osm = by['node/101']
        self.assertEqual(osm['city'], 'Lyon et Métropole de Lyon')  # pas de commune devinée sans addr:city
        self.assertIn('ODbL', osm['license'])
        self.assertEqual(osm['sourceUrl'], 'https://www.openstreetmap.org/node/101')
        self.assertEqual(osm['sourceUpdatedAt'], '2025-01-01T00:00:00Z')
        attrs = {a['key']: a['value'] for a in osm['attributes']}
        self.assertEqual(attrs, {'ENTRANCE_STEP_FREE': 'partial', 'ACCESSIBLE_TOILET': 'no'})
        self.assertNotIn('node/102', by)  # doublon du restaurant Acceslibre
        for p in snap['places']:
            self.assertTrue(p['license'])
            for a in p['attributes']:
                self.assertIn(a['value'], ('yes', 'no', 'partial') + tuple(str(i) for i in range(30, 401)))

    def test_city_toilets_open_data_pmr_and_dedup(self):
        snap = self.build(toilets_props={'gid': 'fixture-t1', 'nom': 'Toilette fixture', 'acces_pmr': 'Oui'})
        by = {p['externalId']: p for p in snap['places']}
        t1 = by['fixture-t1']
        self.assertEqual(t1['sourceName'], 'ville_de_lyon')
        self.assertIn('Licence Ouverte 2.0', t1['license'])
        self.assertEqual(t1['attributes'], [{'key': 'ACCESSIBLE_TOILET', 'value': 'yes', 'source': 'Ville de Lyon (données ouvertes, déclaratif)'}])
        self.assertNotIn('node/103', by)  # même toilette décrite par la Ville (avec info PMR) : OSM écarté
        self.assertEqual(by['fixture-t2']['attributes'], [])  # pas de champ PMR → inconnu, jamais « oui »
        self.assertEqual(snap['meta']['counts']['ville_de_lyon'], 2)
        self.assertTrue(any(s['name'] == 'ville_de_lyon' for s in snap['meta']['sources']))

    def test_city_toilet_without_pmr_info_gives_way_to_osm(self):
        snap = self.build(toilets_props={'gid': 'fixture-t1', 'nom': 'Toilette fixture'})
        ids = {p['externalId'] for p in snap['places']}
        self.assertNotIn('fixture-t1', ids)
        self.assertIn('node/103', ids)

    def test_unknown_or_contradictory_pmr_values_stay_unknown(self):
        self.assertIsNone(build_snapshot.toilet_pmr({'acces_pmr': 'peut-être'}))
        self.assertIsNone(build_snapshot.toilet_pmr({'acces_pmr': 'oui', 'handicap': 'non'}))
        self.assertEqual(build_snapshot.toilet_pmr({'accesPMR': 'non'}), 'no')
        self.assertEqual(build_snapshot.toilet_pmr({'pmr': True}), 'yes')
        self.assertIsNone(build_snapshot.toilet_pmr({'acces': 'oui'}))  # champ non PMR ignoré

    def test_stale_commons_is_flagged_in_meta(self):
        d = tempfile.mkdtemp()
        self.addCleanup(lambda: __import__('shutil').rmtree(d))
        write_gz(d, 'acceslibre', {'last_modified': None, 'fetched_at': 'x', 'rows': []})
        write_gz(d, 'osm', {'osm_base': None, 'fetched_at': 'x', 'elements': [
            {'type': 'node', 'id': 7, 'lat': 45.76, 'lon': 4.84, 'tags': {'amenity': 'cafe', 'name': 'Café fixture', 'wheelchair': 'yes'}}]})
        write_gz(d, 'commons', {'fetched_at': '2026-12-01T00:00:00Z', 'stale': True, 'photos': {'node/7': {
            'file': 'File:F.jpg', 'thumb': 'https://upload.example.invalid/f', 'page': 'https://commons.example.invalid/f',
            'license': 'CC BY 4.0', 'artist': 'Auteur fictif', 'date': ''}}})
        snap = build_snapshot.build(d, LYON)
        com = next(s for s in snap['meta']['sources'] if s['name'] == 'wikimedia_commons')
        self.assertIn('dernière extraction valide', com['note'])
        self.assertEqual(com['fetchedAt'], '2026-12-01T00:00:00Z')
        self.assertEqual(snap['places'][0]['photo']['author'], 'Auteur fictif')

    def test_nancy_city_rules_unchanged(self):
        self.assertEqual(build_snapshot.acceslibre_city(NANCY, {'commune': 'Vandoeuvre-lès-Nancy'}), 'Vandœuvre-lès-Nancy')
        # Correctif : la ligature « œ » était supprimée par la normalisation (Vandœuvre classée à Nancy ou écartée).
        self.assertEqual(build_snapshot.acceslibre_city(NANCY, {'commune': 'Vandœuvre-lès-Nancy'}), 'Vandœuvre-lès-Nancy')
        self.assertEqual(build_snapshot.acceslibre_city(NANCY, {'commune': 'NANCY'}), 'Nancy')
        self.assertEqual(build_snapshot.osm_city(NANCY, {}, 48.66), 'Vandœuvre-lès-Nancy')
        self.assertEqual(build_snapshot.osm_city(NANCY, {}, 48.69), 'Nancy')


def event(id_, city, cp, lat, lon, date='2027-01-15'):
    return {'@id': f'https://data.datatourisme.fr/fixture/{id_}', '@type': ['schema:Event', 'Concert'],
            'rdfs:label': {'@value': f'Concert fixture {id_}'},
            'isLocatedAt': {'schema:address': {'schema:addressLocality': city, 'schema:postalCode': cp, 'schema:streetAddress': ['Salle fixture']},
                            'schema:geo': {'schema:latitude': str(lat), 'schema:longitude': str(lon)}},
            'takesPlaceAt': [{'startDate': date, 'startTime': '20:00:00'}]}


class BuildEventsTests(unittest.TestCase):
    def run_build(self, items, zone):
        d = tempfile.mkdtemp()
        self.addCleanup(lambda: __import__('shutil').rmtree(d))
        src, out = os.path.join(d, 'in.json'), os.path.join(d, 'out.json')
        with open(src, 'w') as f:
            json.dump(items, f)
        build_events.main(src, out, '2027-01-01', zone_id=zone)
        with open(out) as f:
            return json.load(f)

    def test_lyon_filter_by_bbox_postcode_and_commune(self):
        items = [event('a', 'Lyon 1er Arrondissement', '69001', 45.767, 4.834),
                 event('b', 'Villeurbanne', '69100', 45.771, 4.880),
                 event('c', 'Miribel', '01700', 45.825, 4.954),       # Ain, dans l'emprise : écarté
                 event('d', 'Tarare', '69170', 45.896, 4.433),         # Rhône hors Métropole et hors emprise
                 event('e', 'Nancy', '54000', 48.69, 6.18)]
        res = self.run_build(items, 'lyon')
        self.assertEqual(sorted(e['title'] for e in res['events']), ['Concert fixture a', 'Concert fixture b'])
        self.assertEqual(res['meta']['zoneId'], 'lyon')
        self.assertEqual(res['meta']['counts']['outOfZoneSkipped'], 3)
        self.assertIsNone(res['events'][0]['bookingUrl'])
        self.assertIsNone(res['events'][0]['accessibilityText'])

    def test_nancy_unchanged_no_extra_filter(self):
        res = self.run_build([event('n', 'Nancy', '54000', 48.69, 6.18)], 'nancy')
        self.assertEqual(len(res['events']), 1)
        self.assertEqual(res['meta']['zone'], 'Grand Nancy (48.60–48.76 N, 6.05–6.32 E)')


class DecodeLogTests(unittest.TestCase):
    def test_roundtrip_and_zone_routing(self):
        blob = gzip.compress(b'{"ok": true}')
        b = base64.b64encode(blob).decode()
        half = len(b) // 2
        lines = [f'2026-12-21T10:00:00.0Z PILOT_DATA lyon-osm 1/2 {b[:half]}', 'bruit',
                 f'2026-12-21T10:00:01.0Z PILOT_DATA lyon-osm 2/2 {b[half:]}',
                 f'PILOT_DATA acceslibre 1/1 {b}', f'PILOT_DATA lyon-events-jsonld.json 1/1 {b}',
                 f'PILOT_DATA commons 1/2 {b}']
        files, incomplete = decode_log.decode(lines)
        self.assertEqual(files['lyon-osm'], blob)
        self.assertEqual(incomplete, ['commons'])
        self.assertEqual(decode_log.target('lyon-osm'), ('lyon', 'osm.json.gz'))
        self.assertEqual(decode_log.target('acceslibre'), ('nancy', 'acceslibre.json.gz'))
        self.assertEqual(decode_log.target('lyon-events-jsonld.json'), ('lyon', 'events-jsonld.json.gz'))
        self.assertEqual(decode_log.target('gtfs-fluo-stan.zip'), ('nancy', 'gtfs-fluo-stan.zip.gz'))


if __name__ == '__main__':
    unittest.main()
