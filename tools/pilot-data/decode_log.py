#!/usr/bin/env python3
"""Reconstruit les fichiers bruts à partir du journal du workflow pilot-data.yml.

Les artefacts GitHub ne sont pas téléchargeables depuis l'environnement de développement : le
workflow recopie chaque fichier dans le journal (lignes « PILOT_DATA <nom> i/n <base64 gzip> »).

Usage : python3 -I tools/pilot-data/decode_log.py <journal.txt> [dossier de sortie, défaut tools/pilot-data/out]
Résultat : out/<zone>/<fichier>.gz (ex. out/nancy/acceslibre.json.gz, out/lyon/osm.json.gz,
out/lyon/events-jsonld.json.gz), prêts pour build_snapshot.py / build_events.py.
Un bloc incomplet (morceau manquant) est signalé et n'est pas écrit.
"""
import base64
import os
import re
import sys

LINE = re.compile(r'PILOT_DATA (\S+) (\d+)/(\d+) (\S+)')
ZONE_PREFIXES = ('lyon',)


def target(name):
    """Nom de bloc → (zone, fichier). Nancy n'a pas de préfixe (noms historiques)."""
    zone, base = 'nancy', name
    for z in ZONE_PREFIXES:
        if name.startswith(z + '-'):
            zone, base = z, name[len(z) + 1:]
    return zone, base + ('.gz' if '.' in base else '.json.gz')


def decode(lines):
    blocks = {}
    for line in lines:
        m = LINE.search(line)
        if m:
            name, i, n, data = m[1], int(m[2]), int(m[3]), m[4]
            blocks.setdefault(name, {'n': n, 'parts': {}})['parts'][i] = data
    out, incomplete = {}, []
    for name, b in blocks.items():
        if len(b['parts']) != b['n']:
            incomplete.append(name)
            continue
        out[name] = base64.b64decode(''.join(b['parts'][i] for i in range(1, b['n'] + 1)))
    return out, incomplete


def main(argv):
    log = argv[0]
    dest = argv[1] if len(argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out')
    with open(log, encoding='utf-8', errors='replace') as f:
        files, incomplete = decode(f)
    for name, blob in sorted(files.items()):
        zone, fname = target(name)
        p = os.path.join(dest, zone, fname)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, 'wb') as f:
            f.write(blob)
        print(f'{name} → {p} ({len(blob)} octets)')
    for name in incomplete:
        print(f'INCOMPLET : {name} (morceaux manquants, non écrit)', file=sys.stderr)
    return 1 if incomplete else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
