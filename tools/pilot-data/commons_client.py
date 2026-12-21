"""Client Wikimedia Commons / Wikidata robuste pour la récupération des photos (CI).

Pourquoi : l'API Commons renvoie régulièrement des 429 (quota) ou coupe la connexion depuis les
runners GitHub. Le job « fetch » ne doit plus échouer pour cette seule raison.

  - nouvelles tentatives avec backoff exponentiel (avec gigue), respect de l'en-tête Retry-After
    et des erreurs API « maxlag » / « ratelimited » ;
  - plafond total de temps (budget) et coupe-circuit après plusieurs échecs consécutifs ;
  - User-Agent générique conforme à la politique Wikimedia (nom de l'outil + URL du dépôt, pas d'e-mail) ;
  - cache disque des réponses réussies (restauré/sauvé par actions/cache en CI) ;
  - repli : photo par photo sur la dernière extraction valide, puis extraction complète en cas de panne.

Aucune photo n'est inventée : une photo reprise vient d'une extraction antérieure réelle et garde son
crédit (auteur, licence, page Commons). Le résultat indique ce qui a été repris (`stale`, `stats`).
"""
import gzip
import json
import os
import random
import re
import time
import urllib.error
import urllib.parse
import urllib.request

USER_AGENT = 'UNLIMITED-pilot-data/0.3 (https://github.com/Lucavd46/Testha; open data reuse) python-urllib'
RETRY_STATUS = {429, 500, 502, 503, 504}
RETRY_API_CODES = {'maxlag', 'ratelimited', 'readonly', 'internal_api_error_DBQueryError'}
LICENSES_OK = ('CC BY', 'CC0', 'Public domain', 'Domaine public')


class CommonsError(Exception):
    """Échec définitif d'une requête (après tentatives) ou erreur non réessayable."""


class BudgetExceeded(CommonsError):
    """Plafond total de temps atteint : on arrête d'appeler l'API."""


class HttpResponse:
    def __init__(self, status, headers, body):
        self.status, self.headers, self.body = status, {k.lower(): v for k, v in (headers or {}).items()}, body


def urllib_opener(url, headers, timeout):
    """Transport réel. Les erreurs réseau (coupure, délai) sont levées, les statuts HTTP renvoyés."""
    req = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return HttpResponse(r.status, dict(r.headers.items()), r.read())
    except urllib.error.HTTPError as e:
        return HttpResponse(e.code, dict(e.headers.items()) if e.headers else {}, e.read() if e.fp else b'')


def parse_retry_after(value, now_epoch=None):
    """Retry-After : secondes, ou date HTTP. None si absent ou illisible."""
    if value is None:
        return None
    value = str(value).strip()
    if re.fullmatch(r'\d+(\.\d+)?', value):
        return float(value)
    try:
        from email.utils import parsedate_to_datetime
        dt = parsedate_to_datetime(value)
        return max(0.0, dt.timestamp() - (now_epoch if now_epoch is not None else time.time()))
    except (TypeError, ValueError, IndexError):
        return None


class ResponseCache:
    """Cache JSON des réponses réussies, par URL, avec durée de validité."""

    def __init__(self, path, ttl_seconds=30 * 86400, now=time.time):
        self.path, self.ttl, self.now = path, ttl_seconds, now
        self.data = {}
        self.hits = 0
        if path and os.path.exists(path):
            try:
                with open(path, encoding='utf-8') as f:
                    self.data = json.load(f)
            except (OSError, ValueError):
                self.data = {}  # cache corrompu : ignoré, jamais bloquant

    def get(self, url):
        e = self.data.get(url)
        if e and self.now() - e.get('t', 0) <= self.ttl:
            self.hits += 1
            return e['body']
        return None

    def put(self, url, body):
        self.data[url] = {'t': self.now(), 'body': body}

    def save(self):
        if not self.path:
            return
        os.makedirs(os.path.dirname(self.path) or '.', exist_ok=True)
        # Purge des entrées expirées, écriture atomique.
        self.data = {k: v for k, v in self.data.items() if self.now() - v.get('t', 0) <= self.ttl}
        tmp = self.path + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump(self.data, f, ensure_ascii=False)
        os.replace(tmp, self.path)


class CommonsClient:
    def __init__(self, opener=urllib_opener, sleep=time.sleep, clock=time.monotonic, rng=random.random,
                 cache=None, max_attempts=6, base_delay=2.0, max_delay=120.0, total_budget=900.0, timeout=60,
                 user_agent=USER_AGENT, log=print):
        self.opener, self.sleep, self.clock, self.rng = opener, sleep, clock, rng
        self.cache, self.max_attempts, self.base_delay, self.max_delay = cache, max_attempts, base_delay, max_delay
        self.deadline = clock() + total_budget
        self.timeout, self.log = timeout, log
        self.headers = {'User-Agent': user_agent, 'Accept': 'application/json'}
        self.stats = {'requests': 0, 'ok': 0, 'retries': 0, 'failed': 0, 'cacheHits': 0}

    def remaining(self):
        return self.deadline - self.clock()

    def _wait(self, delay, reason):
        if self.clock() + delay > self.deadline:
            raise BudgetExceeded(f'plafond de temps atteint ({reason})')
        self.stats['retries'] += 1
        self.sleep(delay)

    def _backoff(self, attempt, retry_after):
        if retry_after is not None:
            return min(self.max_delay, max(retry_after, 0.0))
        return min(self.max_delay, self.base_delay * (2 ** attempt)) * (0.5 + self.rng() / 2)

    def get_json(self, url):
        if self.cache is not None:
            hit = self.cache.get(url)
            if hit is not None:
                self.stats['cacheHits'] += 1
                return hit
        last = None
        for attempt in range(self.max_attempts):
            if self.remaining() <= 0:
                raise BudgetExceeded('plafond de temps atteint')
            self.stats['requests'] += 1
            retry_after = None
            try:
                r = self.opener(url, self.headers, min(self.timeout, max(1.0, self.remaining())))
            except Exception as ex:  # coupure, délai, DNS… : réessayable
                last = f'{type(ex).__name__}: {ex}'
            else:
                if r.status == 200:
                    try:
                        body = json.loads(r.body)
                    except ValueError:
                        last = 'réponse JSON illisible'
                    else:
                        err = body.get('error') if isinstance(body, dict) else None
                        if err and err.get('code') in RETRY_API_CODES:
                            last = f"erreur API {err.get('code')}"
                            retry_after = parse_retry_after(r.headers.get('retry-after'))
                        elif err:
                            self.stats['failed'] += 1
                            raise CommonsError(f"erreur API {err.get('code')}: {err.get('info', '')}")
                        else:
                            self.stats['ok'] += 1
                            if self.cache is not None:
                                self.cache.put(url, body)
                            return body
                elif r.status in RETRY_STATUS:
                    last = f'HTTP {r.status}'
                    retry_after = parse_retry_after(r.headers.get('retry-after'))
                else:
                    self.stats['failed'] += 1
                    raise CommonsError(f'HTTP {r.status} (non réessayable)')
            if attempt + 1 < self.max_attempts:
                delay = self._backoff(attempt, retry_after)
                self.log(f'COMMONS retry {attempt + 1}/{self.max_attempts - 1} dans {delay:.1f} s : {last}', flush=True)
                self._wait(delay, last)
        self.stats['failed'] += 1
        raise CommonsError(f'échec après {self.max_attempts} tentatives : {last}')


def commons_api_url(params):
    # maxlag=5 : politique Wikimedia pour les robots (l'API demande d'attendre si les serveurs sont en retard).
    return 'https://commons.wikimedia.org/w/api.php?' + urllib.parse.urlencode({**params, 'format': 'json', 'maxlag': '5'})


def wikidata_p18_url(qid):
    return 'https://www.wikidata.org/w/api.php?' + urllib.parse.urlencode(
        {'action': 'wbgetclaims', 'entity': qid, 'property': 'P18', 'format': 'json', 'maxlag': '5'})


def now_iso():
    return time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())


def photos_for_element(client, el):
    """Photo libre (paysage, CC BY/BY-SA/CC0/domaine public) pour un objet OSM, ou None.

    Lève CommonsError si l'API ne répond pas (le repli est décidé par l'appelant)."""
    tags = el.get('tags', {})
    cat = tags.get('wikimedia_commons', '')
    files = []
    if cat.startswith('File:'):
        files = [cat]
    elif cat.startswith('Category:'):
        m = client.get_json(commons_api_url({'action': 'query', 'list': 'categorymembers', 'cmtitle': cat, 'cmtype': 'file', 'cmlimit': '20'}))
        files = [x['title'] for x in m.get('query', {}).get('categorymembers', [])]
    if not files and re.fullmatch(r'Q\d+', tags.get('wikidata', '')):
        claims = client.get_json(wikidata_p18_url(tags['wikidata'])).get('claims', {}).get('P18', [])
        files = ['File:' + c['mainsnak']['datavalue']['value'] for c in claims if 'datavalue' in c.get('mainsnak', {})]
    files = [f for f in files if f.lower().endswith(('.jpg', '.jpeg'))]
    if not files:
        return None
    ii = client.get_json(commons_api_url({'action': 'query', 'titles': '|'.join(files[:20]), 'prop': 'imageinfo',
                                          'iiprop': 'url|extmetadata|size', 'iiurlwidth': '1280'}))
    for page in sorted(ii.get('query', {}).get('pages', {}).values(), key=lambda p: p.get('title', '')):
        if not page.get('imageinfo'):
            continue
        i = page['imageinfo'][0]
        md = i.get('extmetadata', {})
        lic = md.get('LicenseShortName', {}).get('value', '')
        if not any(k in lic for k in LICENSES_OK) or i.get('width', 0) < i.get('height', 0):
            continue
        return {'file': page['title'], 'thumb': i.get('thumburl'), 'page': i['descriptionurl'], 'license': lic,
                'artist': md.get('Artist', {}).get('value', ''), 'date': md.get('DateTimeOriginal', {}).get('value', '')}
    return None


def is_candidate(el):
    t = el.get('tags', {})
    return bool(t.get('wikimedia_commons') or re.fullmatch(r'Q\d+', t.get('wikidata', '') or ''))


def fetch_photos(elements, client, previous=None, polite_delay=1.0, breaker=5, log=print):
    """Photos Commons des objets OSM, avec repli sur `previous` (dernière extraction valide).

    Renvoie (résultat, ok) : ok=False si aucune requête n'a abouti et qu'aucun repli n'existe ;
    le résultat vaut alors None (ne jamais écrire un fichier vide à la place de données valides)."""
    prev_photos = (previous or {}).get('photos', {})
    out, reused, failed_keys = {}, 0, []
    consecutive, stopped = 0, None
    candidates = [el for el in elements if is_candidate(el)]
    for el in candidates:
        key = f"{el['type']}/{el['id']}"
        if stopped is None:
            try:
                before = client.stats['requests']
                photo = photos_for_element(client, el)
                consecutive = 0
                if photo:
                    out[key] = photo
                # Politesse envers l'API, sauf si tout venait du cache.
                if polite_delay and client.stats['requests'] > before and client.remaining() > polite_delay:
                    client.sleep(polite_delay)
                continue
            except BudgetExceeded as ex:
                stopped = str(ex)
            except CommonsError as ex:
                consecutive += 1
                log(f'COMMONS échec {key} : {ex}', flush=True)
                if consecutive >= breaker:
                    stopped = f'{consecutive} échecs consécutifs'
        failed_keys.append(key)
        if key in prev_photos:
            out[key] = prev_photos[key]
            reused += 1
    stats = {**client.stats, 'candidates': len(candidates), 'photos': len(out), 'reusedFromPrevious': reused,
             'failedElements': len(failed_keys)}
    if stopped:
        stats['stoppedEarly'] = stopped
    succeeded_any = client.stats['ok'] + client.stats['cacheHits'] > 0
    if candidates and not succeeded_any:
        if previous:
            log('::warning::Wikimedia Commons injoignable : photos reprises de la dernière extraction valide '
                f"({previous.get('fetched_at', 'date inconnue')}).", flush=True)
            res = dict(previous)
            res['stale'] = True
            res['staleReason'] = stopped or 'API Commons indisponible'
            res['stats'] = {**stats, 'photos': len(prev_photos), 'reusedFromPrevious': len(prev_photos)}
            return res, True
        log('::warning::Wikimedia Commons injoignable et aucune extraction antérieure : photos non mises à jour '
            '(aucun fichier commons écrit).', flush=True)
        return None, False
    if failed_keys:
        log(f'::warning::Wikimedia Commons : {len(failed_keys)} objet(s) non interrogé(s) ou en échec, '
            f'{reused} photo(s) reprise(s) de la dernière extraction valide.', flush=True)
    res = {'source': 'wikimedia_commons', 'fetched_at': now_iso(), 'photos': out, 'stats': stats}
    if failed_keys:
        res['partial'] = True
        res['previousFetchedAt'] = (previous or {}).get('fetched_at')
    return res, True


# ---------- dernière extraction valide ----------

def read_gz_json(path):
    try:
        with open(path, 'rb') as f:
            return json.loads(gzip.decompress(f.read()))
    except (OSError, ValueError, EOFError):
        return None


def write_gz_json(path, obj):
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    tmp = path + '.tmp'
    with open(tmp, 'wb') as f:
        f.write(gzip.compress(json.dumps(obj, ensure_ascii=False).encode(), 9))
    os.replace(tmp, path)


def photos_from_snapshot(snapshot_path):
    """Dernier recours : photos déjà publiées dans l'instantané livré (objets OSM uniquement,
    la clé « type/id » étant l'identifiant externe). Crédit et licence conservés tels quels."""
    try:
        with open(snapshot_path, encoding='utf-8') as f:
            snap = json.load(f)
    except (OSError, ValueError):
        return None
    photos = {}
    for p in snap.get('places', []):
        ph = p.get('photo')
        if not ph or p.get('sourceName') != 'openstreetmap':
            continue
        page = ph.get('pageUrl') or ''
        photos[p['externalId']] = {'file': 'File:' + urllib.parse.unquote(page.rsplit('File:', 1)[-1]) if 'File:' in page else None,
                                   'thumb': ph.get('url'), 'page': page, 'license': ph.get('license', ''),
                                   'artist': ph.get('author', ''), 'date': ''}
    if not photos:
        return None
    fetched = next((s.get('fetchedAt') for s in snap.get('meta', {}).get('sources', []) if s.get('name') == 'wikimedia_commons'), None)
    return {'source': 'wikimedia_commons', 'fetched_at': fetched, 'photos': photos, 'reconstructedFrom': os.path.basename(snapshot_path)}


def load_previous(candidates, snapshot_path=None):
    """Première extraction valide trouvée parmi les fichiers candidats, sinon reconstruction depuis l'instantané."""
    for p in candidates:
        if p and os.path.exists(p):
            obj = read_gz_json(p)
            if obj and isinstance(obj.get('photos'), dict):
                return obj, p
    if snapshot_path:
        obj = photos_from_snapshot(snapshot_path)
        if obj:
            return obj, snapshot_path
    return None, None
