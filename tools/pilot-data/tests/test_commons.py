"""Tests hors ligne du client Wikimedia Commons (tentatives, Retry-After, budget, cache, repli).

Aucun accès réseau : un faux transport HTTP renvoie des réponses construites ici.
Les photos et objets OSM ci-dessous sont des FIXTURES DE TEST fictives (identifiants inventés),
jamais utilisées comme données de l'application.

Lancer : python3 -m unittest discover -s tools/pilot-data/tests -v
"""
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import commons_client as cc  # noqa: E402
import fetch  # noqa: E402


class FakeTime:
    def __init__(self):
        self.t = 0.0
        self.sleeps = []

    def clock(self):
        return self.t

    def sleep(self, s):
        self.sleeps.append(s)
        self.t += s


class FakeOpener:
    """Renvoie, pour chaque appel, l'élément suivant du script (HttpResponse ou exception)."""

    def __init__(self, script, default=None):
        self.script = list(script)
        self.default = default
        self.calls = []

    def __call__(self, url, headers, timeout):
        self.calls.append((url, dict(headers)))
        item = self.script.pop(0) if self.script else self.default
        if item is None:
            raise AssertionError('appel HTTP inattendu : ' + url)
        if isinstance(item, Exception):
            raise item
        return item


def ok(body):
    return cc.HttpResponse(200, {'Content-Type': 'application/json'}, json.dumps(body).encode())


def status(code, retry_after=None):
    return cc.HttpResponse(code, {'Retry-After': retry_after} if retry_after is not None else {}, b'')


def quiet(*a, **k):
    pass


def client(opener, t, **kw):
    kw.setdefault('rng', lambda: 1.0)  # gigue neutralisée : délai = base * 2**tentative
    kw.setdefault('log', quiet)
    return cc.CommonsClient(opener=opener, sleep=t.sleep, clock=t.clock, **kw)


# --- fixtures de test (fictives) ---
EL_CAT = {'type': 'node', 'id': 1, 'tags': {'name': 'Lieu fictif A', 'wikimedia_commons': 'Category:Fixture A'}}
EL_FILE = {'type': 'way', 'id': 2, 'tags': {'name': 'Lieu fictif B', 'wikimedia_commons': 'File:Fixture B.jpg'}}
EL_NONE = {'type': 'node', 'id': 3, 'tags': {'name': 'Sans photo'}}


def imageinfo(title, lic='CC BY-SA 4.0', w=1600, h=900, artist='Auteur fictif'):
    return {'query': {'pages': {'1': {'title': title, 'imageinfo': [{
        'thumburl': f'https://upload.example.invalid/{title}', 'descriptionurl': f'https://commons.example.invalid/wiki/{title}',
        'width': w, 'height': h, 'extmetadata': {'LicenseShortName': {'value': lic}, 'Artist': {'value': artist}}}]}}}}


CATMEMBERS = {'query': {'categorymembers': [{'title': 'File:Fixture A.jpg'}]}}
PREVIOUS = {'source': 'wikimedia_commons', 'fetched_at': '2026-12-01T00:00:00Z', 'photos': {
    'node/1': {'file': 'File:Old A.jpg', 'thumb': 'https://upload.example.invalid/old-a', 'page': 'https://commons.example.invalid/old-a',
               'license': 'CC BY 4.0', 'artist': 'Ancien auteur', 'date': ''},
    'way/2': {'file': 'File:Old B.jpg', 'thumb': 'https://upload.example.invalid/old-b', 'page': 'https://commons.example.invalid/old-b',
              'license': 'CC0', 'artist': 'Autre auteur', 'date': ''}}}


class RetryTests(unittest.TestCase):
    def test_retry_after_respected_then_success(self):
        t = FakeTime()
        op = FakeOpener([status(429, '7'), ok({'x': 1})])
        self.assertEqual(client(op, t).get_json('https://commons.wikimedia.org/w/api.php?a=1'), {'x': 1})
        self.assertEqual(t.sleeps, [7.0])

    def test_exponential_backoff_on_errors_and_disconnects(self):
        t = FakeTime()
        op = FakeOpener([ConnectionResetError('coupure'), status(503), TimeoutError('délai'), ok({'x': 2})])
        c = client(op, t, base_delay=2.0)
        self.assertEqual(c.get_json('u'), {'x': 2})
        self.assertEqual(t.sleeps, [2.0, 4.0, 8.0])
        self.assertEqual(c.stats['retries'], 3)

    def test_jitter_keeps_delay_between_half_and_full(self):
        t = FakeTime()
        c = client(FakeOpener([status(500), ok({})]), t, rng=lambda: 0.0, base_delay=4.0)
        c.get_json('u')
        self.assertEqual(t.sleeps, [2.0])

    def test_retry_after_capped(self):
        t = FakeTime()
        client(FakeOpener([status(429, '3600'), ok({})]), t, max_delay=60).get_json('u')
        self.assertEqual(t.sleeps, [60])

    def test_retry_after_http_date(self):
        self.assertAlmostEqual(cc.parse_retry_after('Wed, 21 Oct 2015 07:28:10 GMT', now_epoch=1445412480.0), 10.0)
        self.assertIsNone(cc.parse_retry_after('n importe quoi'))

    def test_api_maxlag_is_retried(self):
        t = FakeTime()
        lag = cc.HttpResponse(200, {'Retry-After': '5'}, json.dumps({'error': {'code': 'maxlag', 'info': 'lag'}}).encode())
        self.assertEqual(client(FakeOpener([lag, ok({'y': 1})]), t).get_json('u'), {'y': 1})
        self.assertEqual(t.sleeps, [5.0])

    def test_non_retryable_status_fails_fast(self):
        t = FakeTime()
        with self.assertRaises(cc.CommonsError):
            client(FakeOpener([status(404)]), t).get_json('u')
        self.assertEqual(t.sleeps, [])

    def test_gives_up_after_max_attempts(self):
        t = FakeTime()
        op = FakeOpener([], default=status(429))
        with self.assertRaises(cc.CommonsError):
            client(op, t, max_attempts=3).get_json('u')
        self.assertEqual(len(op.calls), 3)

    def test_total_budget_is_a_hard_cap(self):
        t = FakeTime()
        op = FakeOpener([], default=status(503))
        c = client(op, t, base_delay=10, max_attempts=50, total_budget=35)
        with self.assertRaises(cc.BudgetExceeded):
            c.get_json('u')
        self.assertLessEqual(t.t, 35)

    def test_user_agent_is_generic_policy_compliant(self):
        t = FakeTime()
        op = FakeOpener([ok({})])
        client(op, t).get_json('u')
        ua = op.calls[0][1]['User-Agent']
        self.assertIn('UNLIMITED-pilot-data/', ua)
        self.assertIn('https://github.com/', ua)
        self.assertNotIn('@', ua)  # aucune adresse e-mail


class CacheTests(unittest.TestCase):
    def test_cache_hit_avoids_network_and_persists(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'c.json')
            t = FakeTime()
            cache = cc.ResponseCache(path, now=lambda: 1000.0)
            client(FakeOpener([ok({'z': 1})]), t, cache=cache).get_json('u')
            cache.save()
            cache2 = cc.ResponseCache(path, now=lambda: 2000.0)
            c2 = client(FakeOpener([]), t, cache=cache2)  # tout appel réseau ferait échouer le test
            self.assertEqual(c2.get_json('u'), {'z': 1})
            self.assertEqual(c2.stats['cacheHits'], 1)

    def test_expired_entry_is_refetched(self):
        cache = cc.ResponseCache(None, ttl_seconds=10, now=lambda: 100.0)
        cache.data['u'] = {'t': 0.0, 'body': {'old': True}}
        t = FakeTime()
        self.assertEqual(client(FakeOpener([ok({'new': True})]), t, cache=cache).get_json('u'), {'new': True})

    def test_corrupt_cache_is_ignored(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'c.json')
            with open(path, 'w') as f:
                f.write('{pas du json')
            self.assertEqual(cc.ResponseCache(path).data, {})

    def test_failures_are_not_cached(self):
        cache = cc.ResponseCache(None)
        t = FakeTime()
        with self.assertRaises(cc.CommonsError):
            client(FakeOpener([status(404)]), t, cache=cache).get_json('u')
        self.assertEqual(cache.data, {})


class FetchPhotosTests(unittest.TestCase):
    def test_nominal_licence_and_orientation_filters(self):
        t = FakeTime()
        op = FakeOpener([ok(CATMEMBERS), ok(imageinfo('File:Fixture A.jpg')),
                         ok(imageinfo('File:Fixture B.jpg', lic='All rights reserved'))])
        res, good = cc.fetch_photos([EL_CAT, EL_FILE, EL_NONE], client(op, t), log=quiet)
        self.assertTrue(good)
        self.assertEqual(set(res['photos']), {'node/1'})
        self.assertEqual(res['photos']['node/1']['license'], 'CC BY-SA 4.0')
        self.assertNotIn('stale', res)
        self.assertEqual(res['stats']['candidates'], 2)

    def test_partial_failure_reuses_previous_photo_for_failed_element(self):
        t = FakeTime()
        # node/1 réussit ; way/2 échoue (404 non réessayable) → photo de l'extraction précédente reprise.
        op = FakeOpener([ok(CATMEMBERS), ok(imageinfo('File:Fixture A.jpg')), status(404)])
        res, good = cc.fetch_photos([EL_CAT, EL_FILE], client(op, t), previous=PREVIOUS, log=quiet)
        self.assertTrue(good)
        self.assertEqual(res['photos']['node/1']['file'], 'File:Fixture A.jpg')
        self.assertEqual(res['photos']['way/2'], PREVIOUS['photos']['way/2'])
        self.assertTrue(res['partial'])
        self.assertEqual(res['stats']['reusedFromPrevious'], 1)

    def test_total_outage_falls_back_to_previous_snapshot(self):
        t = FakeTime()
        logs = []
        op = FakeOpener([], default=status(429, '1'))
        res, good = cc.fetch_photos([EL_CAT, EL_FILE], client(op, t, max_attempts=2), previous=PREVIOUS,
                                    log=lambda *a, **k: logs.append(' '.join(map(str, a))))
        self.assertTrue(good)
        self.assertTrue(res['stale'])
        self.assertEqual(res['photos'], PREVIOUS['photos'])
        self.assertEqual(res['fetched_at'], PREVIOUS['fetched_at'])  # date d'origine conservée, pas maquillée
        self.assertTrue(any(l.startswith('::warning::') for l in logs))

    def test_total_outage_without_previous_writes_nothing(self):
        t = FakeTime()
        res, good = cc.fetch_photos([EL_CAT], client(FakeOpener([], default=ConnectionResetError()), t, max_attempts=2), log=quiet)
        self.assertIsNone(res)
        self.assertFalse(good)

    def test_circuit_breaker_stops_calling_api(self):
        t = FakeTime()
        els = [{'type': 'node', 'id': i, 'tags': {'wikimedia_commons': f'File:F{i}.jpg'}} for i in range(10)]
        op = FakeOpener([], default=status(404))
        res, _ = cc.fetch_photos(els, client(op, t), previous=PREVIOUS, breaker=3, log=quiet)
        self.assertEqual(len(op.calls), 3)
        self.assertIn('stoppedEarly', res['stats'])
        self.assertEqual(res['stats']['failedElements'], 10)

    def test_budget_exhaustion_falls_back_for_remaining_elements(self):
        t = FakeTime()
        op = FakeOpener([ok(CATMEMBERS), ok(imageinfo('File:Fixture A.jpg'))], default=status(503))
        c = client(op, t, total_budget=20, base_delay=8)
        res, good = cc.fetch_photos([EL_CAT, EL_FILE], c, previous=PREVIOUS, polite_delay=0, log=quiet)
        self.assertTrue(good)
        self.assertEqual(res['photos']['node/1']['file'], 'File:Fixture A.jpg')
        self.assertEqual(res['photos']['way/2'], PREVIOUS['photos']['way/2'])
        self.assertIn('stoppedEarly', res['stats'])

    def test_no_sleep_when_everything_comes_from_cache(self):
        cache = cc.ResponseCache(None)
        t = FakeTime()
        url = cc.commons_api_url({'action': 'query', 'titles': 'File:Fixture B.jpg', 'prop': 'imageinfo',
                                  'iiprop': 'url|extmetadata|size', 'iiurlwidth': '1280'})
        cache.put(url, imageinfo('File:Fixture B.jpg'))
        res, _ = cc.fetch_photos([EL_FILE], client(FakeOpener([]), t, cache=cache), log=quiet)
        self.assertEqual(set(res['photos']), {'way/2'})
        self.assertEqual(t.sleeps, [])


class PreviousAndIntegrationTests(unittest.TestCase):
    def test_load_previous_prefers_last_valid_file(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, 'commons-last.json.gz')
            cc.write_gz_json(p, PREVIOUS)
            obj, src = cc.load_previous([os.path.join(d, 'absent.gz'), p])
            self.assertEqual(src, p)
            self.assertEqual(obj['photos'], PREVIOUS['photos'])

    def test_load_previous_reconstructs_from_snapshot(self):
        snap = {'meta': {'sources': [{'name': 'wikimedia_commons', 'fetchedAt': '2026-12-19T12:36:17Z'}]}, 'places': [
            {'sourceName': 'openstreetmap', 'externalId': 'node/9', 'photo': {'url': 'https://upload.example.invalid/x.jpg',
             'pageUrl': 'https://commons.wikimedia.org/wiki/File:X.jpg', 'license': 'CC BY-SA 4.0', 'author': 'Auteur fictif'}},
            {'sourceName': 'acceslibre', 'externalId': 'abc', 'photo': {'url': 'u', 'pageUrl': 'p', 'license': 'CC0', 'author': 'a'}}]}
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, 'snap.json')
            with open(p, 'w') as f:
                json.dump(snap, f)
            obj, src = cc.load_previous([os.path.join(d, 'absent.gz')], snapshot_path=p)
        self.assertEqual(list(obj['photos']), ['node/9'])
        self.assertEqual(obj['photos']['node/9']['artist'], 'Auteur fictif')
        self.assertEqual(obj['photos']['node/9']['file'], 'File:X.jpg')
        self.assertEqual(obj['fetched_at'], '2026-12-19T12:36:17Z')

    def test_fetch_commons_outage_reuses_cached_last_valid_and_keeps_it(self):
        zone = {'id': 'testzone', 'snapshot': 'inexistant.json'}
        with tempfile.TemporaryDirectory() as d:
            cache_dir, out_dir = os.path.join(d, 'cache'), os.path.join(d, 'out')
            last = os.path.join(cache_dir, 'testzone', 'commons-last.json.gz')
            cc.write_gz_json(last, PREVIOUS)
            t = FakeTime()
            c = client(FakeOpener([], default=status(429)), t, max_attempts=2)
            res = fetch.commons(zone, {'elements': [EL_CAT, EL_FILE]}, out_dir, cache_dir, client=c, log=quiet)
            self.assertTrue(res['stale'])
            self.assertEqual(res['photos'], PREVIOUS['photos'])
            # La dernière extraction valide n'est pas remplacée par une extraction « reprise ».
            self.assertEqual(cc.read_gz_json(last), PREVIOUS)

    def test_fetch_commons_success_updates_last_valid_and_cache(self):
        zone = {'id': 'testzone', 'snapshot': 'inexistant.json'}
        with tempfile.TemporaryDirectory() as d:
            cache_dir, out_dir = os.path.join(d, 'cache'), os.path.join(d, 'out')
            t = FakeTime()
            c = client(FakeOpener([ok(imageinfo('File:Fixture B.jpg'))]), t)
            res = fetch.commons(zone, {'elements': [EL_FILE]}, out_dir, cache_dir, client=c, log=quiet)
            self.assertEqual(set(res['photos']), {'way/2'})
            saved = cc.read_gz_json(os.path.join(cache_dir, 'testzone', 'commons-last.json.gz'))
            self.assertEqual(saved['photos'], res['photos'])
            self.assertTrue(os.path.exists(os.path.join(cache_dir, 'testzone', 'commons-responses.json')))

    def test_fetch_commons_never_raises(self):
        zone = {'id': 'testzone', 'snapshot': 'inexistant.json'}

        class Boom(cc.CommonsClient):
            def get_json(self, url):
                raise RuntimeError('bug inattendu')

        with tempfile.TemporaryDirectory() as d:
            t = FakeTime()
            c = Boom(opener=FakeOpener([]), sleep=t.sleep, clock=t.clock, log=quiet)
            res = fetch.commons(zone, {'elements': [EL_FILE]}, os.path.join(d, 'o'), os.path.join(d, 'c'), client=c, log=quiet)
            self.assertIsNone(res)


if __name__ == '__main__':
    unittest.main()
