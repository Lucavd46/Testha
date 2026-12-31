#!/usr/bin/env python3
"""Galerie HTML d'un seul fichier, lisible sur téléphone, à partir des captures de l'émulateur.

Usage : gallery.py DOSSIER SORTIE.html COMMIT [suite=résultat ...]
Un sous-dossier par suite ; images réduites en JPEG et incluses dans la page (aucun chargement extérieur).
"""
import base64, html, io, pathlib, sys
from PIL import Image

TITLES = {
    'app': 'Application : plan, Explorer, planning, Pass, fauteuil', 'together': 'Together : amis, groupes, sorties, modération',
    'duo': 'Deux émulateurs, deux comptes', 'vagues': 'Vérifier, préparer, vivre et refaire une sortie', 'vagues2': 'Aide humaine, créneau commun, temps limité, voyage',
    'vagues3': 'Dossier, logements, frais, widget, Copilot', 'recits': 'Trois récits complets',
    'recette': 'Une soirée complète, avec coupures',
}

def name(stem: str) -> str:
    head, _, rest = stem.partition('-')
    return (rest or head).replace('-', ' ').capitalize()

def picture(path: pathlib.Path) -> str:
    im = Image.open(path).convert('RGB')
    im.thumbnail((432, 960), Image.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, 'JPEG', quality=72, progressive=True)
    return f'<figure><img loading="lazy" width="{im.width}" height="{im.height}" alt="{html.escape(name(path.stem))}" src="data:image/jpeg;base64,{base64.b64encode(buf.getvalue()).decode()}"><figcaption>{html.escape(name(path.stem))} <small>{html.escape(path.stem.split("-")[0])}</small></figcaption></figure>'

def main() -> None:
    root, out, commit = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
    results = dict(a.split('=', 1) for a in sys.argv[4:])
    parts, links = [], []
    for suite in [s for s in TITLES if (root / s).is_dir()]:
        shots = sorted(p for p in (root / suite).glob('*.png') if 'echec' not in p.stem)
        links.append(f'<li><a href="#{suite}">{html.escape(TITLES[suite])}</a> ({len(shots)})</li>')
        parts.append(f'<section id="{suite}"><h2>{html.escape(TITLES[suite])}</h2><p>{html.escape(results.get(suite, "Résultat non renseigné"))}</p><div class="grid">{"".join(map(picture, shots))}</div></section>')
    out.write_text(f'''<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>UNLIMITED, captures Android</title>
<style>:root{{color-scheme:light dark;--bg:#f7f6f2;--ink:#1c1b22;--soft:#55525f;--line:#d9d5cc;--link:#4a2fb8}}@media(prefers-color-scheme:dark){{:root{{--bg:#15141b;--ink:#f3f1fa;--soft:#b9b5c7;--line:#37343f;--link:#b9a8ff}}}}
body{{margin:0 auto;max-width:1200px;padding:20px 16px 48px;background:var(--bg);color:var(--ink);font:17px/1.5 system-ui,sans-serif}}h1{{font-size:1.7rem;line-height:1.2;margin:8px 0}}h2{{margin:40px 0 4px;font-size:1.3rem}}p{{color:var(--soft);margin:4px 0 12px}}
nav ul{{list-style:none;padding:0;margin:16px 0}}nav a{{display:inline-block;padding:12px 0;color:var(--link);font-weight:600}}.grid{{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:16px}}
figure{{margin:0}}img{{width:100%;height:auto;border-radius:12px;border:1px solid var(--line)}}figcaption{{font-size:.95rem;margin-top:4px;overflow-wrap:anywhere}}small{{color:var(--soft)}}@media(min-width:700px){{.grid{{grid-template-columns:repeat(auto-fill,minmax(220px,1fr))}}}}</style></head><body>
<h1>Captures de l’application sur Android</h1><p>Émulateur Android 14, format Pixel 7 (1080 × 2400), API réelle, comptes et lieux fictifs. Version {html.escape(commit)}. Aucun téléphone physique n’a été utilisé.</p><nav aria-label="Parcours"><ul>{"".join(links)}</ul></nav>{"".join(parts)}</body></html>''', encoding='utf-8')
    print(out, out.stat().st_size // 1024, 'Ko')

if __name__ == '__main__':
    main()
