"""Icône originale UNLIMITED (identité « Horizon ») : un U ouvert dont le bras droit
s'élance en flèche au-delà du cadre, au-dessus d'une ligne d'horizon, et un soleil levant.
Couleurs : iris #4B36D6 → lagon #09665B. Génère les mipmaps Android (legacy + adaptive + monochrome)
et une version 1024 px pour la documentation. Usage : python3 tools/brand/make_icon.py
"""
import math
import os
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
RES = os.path.join(ROOT, 'mobile', 'android', 'app', 'src', 'main', 'res')
IRIS = (0x4B, 0x36, 0xD6)
LAGON = (0x09, 0x66, 0x5B)
SUN = (0xFF, 0xC8, 0x57)
S = 1024  # travail en 1024, réduit ensuite (anti-crénelage)


def gradient(size):
    img = Image.new('RGB', (size, size))
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * (size - 1))
            px[x, y] = tuple(round(IRIS[i] * (1 - t) + LAGON[i] * t) for i in range(3))
    return img


def _stroke(d, pts, w, color):
    """Trait à extrémités et jonctions arrondies : disques le long de la polyligne."""
    r = w / 2
    for (xa, ya), (xb, yb) in zip(pts, pts[1:]):
        n = max(1, int(math.hypot(xb - xa, yb - ya) / (r * 0.05)))
        for i in range(n + 1):
            x, y = xa + (xb - xa) * i / n, ya + (yb - ya) * i / n
            d.ellipse([x - r, y - r, x + r, y + r], fill=color)


def mark(size, color=(255, 255, 255, 255), sun=True, scale=1.0):
    """Le symbole seul, centré, sur fond transparent. `scale` < 1 pour la zone sûre adaptative."""
    k = 4
    W = size * k
    img = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    c = W / 2
    sc = W * scale
    u = sc * 0.24            # rayon de la courbe du U
    w = sc * 0.085           # épaisseur
    cy = c + sc * 0.04       # centre de la courbe
    top = c - sc * 0.17      # haut du bras gauche
    if sun:
        r = sc * 0.105
        sy = c - sc * 0.13
        d.ellipse([c - r, sy - r, c + r, sy + r], fill=SUN + (255,))
    pts = [(c - u, top), (c - u, cy)]
    for i in range(0, 181, 1):
        a = math.radians(180 - i)
        pts.append((c + u * math.cos(a), cy + u * math.sin(a)))
    # Bras droit : monte puis s'élance en diagonale (au-delà du U, « sans limite »).
    pts += [(c + u, cy), (c + u, c - sc * 0.08)]
    ex, ey = c + u + sc * 0.13, c - sc * 0.30
    pts.append((ex, ey))
    _stroke(d, pts, w, color)
    # Pointe de flèche orientée dans l'axe du dernier segment.
    dx, dy = ex - (c + u), ey - (c - sc * 0.08)
    n = math.hypot(dx, dy)
    ux, uy = dx / n, dy / n
    px, py = -uy, ux
    ah = w * 1.25
    tip = (ex + ux * ah * 1.3, ey + uy * ah * 1.3)
    base = (ex - ux * ah * 0.2, ey - uy * ah * 0.2)
    d.polygon([tip, (base[0] + px * ah, base[1] + py * ah), (base[0] - px * ah, base[1] - py * ah)], fill=color)
    # Ligne d'horizon, sous le U.
    hy = cy + u + w * 1.25
    _stroke(d, [(c - u * 1.45, hy), (c + u * 1.45, hy)], w * 0.55, color)
    return img.resize((size, size), Image.LANCZOS)


def legacy(size):
    base = gradient(S).convert('RGBA')
    mask = Image.new('L', (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=S * 0.23, fill=255)
    out = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    out.paste(base, (0, 0), mask)
    m = mark(S, scale=0.92)
    shadow = m.copy().filter(ImageFilter.GaussianBlur(S * 0.012))
    shadow = Image.eval(shadow.split()[3], lambda a: a // 3)
    out.paste((0, 0, 0, 255), (0, int(S * 0.008)), Image.composite(shadow, Image.new('L', (S, S), 0), mask))
    out.alpha_composite(m)
    return out.resize((size, size), Image.LANCZOS)


DENS = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}


def main():
    for name, f in DENS.items():
        d = os.path.join(RES, f'mipmap-{name}')
        os.makedirs(d, exist_ok=True)
        legacy(round(48 * f)).save(os.path.join(d, 'ic_launcher.png'))
        fg = round(108 * f)
        # Zone sûre adaptative : 66/108 du cadre → symbole réduit.
        mark(fg, scale=0.60).save(os.path.join(d, 'ic_launcher_foreground.png'))
        mark(fg, color=(255, 255, 255, 255), sun=False, scale=0.60).save(os.path.join(d, 'ic_launcher_monochrome.png'))
        gradient(fg).save(os.path.join(d, 'ic_launcher_background.png'))
    anydpi = os.path.join(RES, 'mipmap-anydpi-v26')
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, 'ic_launcher.xml'), 'w') as fh:
        fh.write('''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@mipmap/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>
</adaptive-icon>
''')
    os.makedirs(os.path.join(ROOT, 'docs', 'brand'), exist_ok=True)
    legacy(1024).save(os.path.join(ROOT, 'docs', 'brand', 'unlimited-icon-1024.png'))
    print('ok')


if __name__ == '__main__':
    main()
