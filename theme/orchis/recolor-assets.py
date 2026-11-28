#!/usr/bin/env python3
"""Recolour Orchis's pre-rendered PNG assets to one of our palettes.

Orchis draws a few widgets from bitmaps rather than CSS: most visibly the
Nautilus sidebar's selected row, which is a 9-slice PNG whose edges are baked
with Orchis's stock grey ramp. Those bitmaps cannot follow the SCSS palette, so
a selected row renders as a warm-grey shape sitting on our blue-grey
background, offset by the slice widths.

This remaps the stock colours in those PNGs onto ours, preserving alpha. It is
a narrow fix: only pixels matching a stock grey stop, or the stock accent
blended with a grey, are touched, so anything already palette-neutral is left
alone. Accent blends keep their blend: a checkmark that was 12% stock blue
over black becomes 12% of our accent over black.

The target colours, and which accent the theme was built with, are read from
the palette file (its "// orchis-accent: NAME" line) rather than repeated here,
so editing the ramp cannot leave the bitmaps behind.

Usage: recolor-assets.py --palette FILE <assets-dir> [<assets-dir> ...]
"""

import re
import sys
from pathlib import Path

try:
    from PIL import Image
except ImportError:
    sys.exit("error: python3-pillow is required")

# Orchis's stock dark ramp, from upstream src/_sass/_color-palette-default.scss,
# keyed by grey stop. These are what the shipped bitmaps were rendered against.
STOCK_GREYS = {
    "650": (0x3C, 0x3C, 0x3C),
    "700": (0x2C, 0x2C, 0x2C),
    "750": (0x24, 0x24, 0x24),
    "800": (0x21, 0x21, 0x21),
    "850": (0x12, 0x12, 0x12),
    "900": (0x0F, 0x0F, 0x0F),
}
# Tolerance per channel. The assets are anti-aliased, so exact matches alone
# would leave halos of the old colour along every edge.
TOLERANCE = 6


def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


# Orchis's stock accent pairs (-light, -dark), from upstream
# src/_sass/_color-palette-default.scss, keyed by the -t name. "default" is
# blue. Grey is absent: its accent is a grey stop, which the ramp handles.
STOCK_ACCENTS = {
    "default": ("#3281EA", "#1A73E8"),
    "red": ("#F44336", "#E53935"),
    "pink": ("#F06292", "#EC407A"),
    "purple": ("#BA68C8", "#AB47BC"),
    "teal": ("#4DB6AC", "#009688"),
    "green": ("#66BB6A", "#4CAF50"),
    "yellow": ("#FBC02D", "#FFD600"),
    "orange": ("#FB8C00", "#F57C00"),
}
SLOT_VAR = {"default": "blue"}

# In every stock build the only saturated pixels in the assets are the accent
# and its anti-aliased blends (checked against all nine -t builds at the pinned
# commit), so saturation is what identifies an accent pixel.
MIN_SATURATION = 0.12
# How far (RMS per channel) a pixel may sit from "stock accent blended with a
# grey" and still count as one; anything further is left alone.
MAX_RESIDUAL = 14


def unblend(p, s):
    """Fit p ~= alpha * s + grey; return (alpha, grey, rms_residual)."""
    ss = sum(v * v for v in s)
    sm = sum(s)
    ps = sum(a * b for a, b in zip(p, s))
    pm = sum(p)
    det = 3 * ss - sm * sm
    alpha = (3 * ps - sm * pm) / det if det else 0.0
    alpha = min(1.0, max(0.0, alpha))
    grey = sum(a - alpha * b for a, b in zip(p, s)) / 3
    grey = min(255 * (1 - alpha), max(0.0, grey))
    err = sum((a - alpha * b - grey) ** 2 for a, b in zip(p, s)) / 3
    return alpha, grey, err ** 0.5


def load_palette(path):
    """Return (grey_map, stock_pair, target_pair) from the SCSS palette."""
    text = Path(path).read_text()
    greys = dict(re.findall(r"\$grey-(\d+):\s*(#[0-9A-Fa-f]{6})", text))
    name = re.search(r"^//\s*orchis-accent:\s*(\w+)", text, re.M)
    if not name:
        sys.exit(f"error: no '// orchis-accent: NAME' line in {path}")
    name = name.group(1)
    if name not in STOCK_ACCENTS:
        sys.exit(f"error: unknown accent '{name}'; expected one of "
                 f"{', '.join(STOCK_ACCENTS)}")
    var = SLOT_VAR.get(name, name)
    target = []
    for half in ("light", "dark"):
        m = re.search(rf"\${var}-{half}:\s*(#[0-9A-Fa-f]{{6}})", text)
        if not m:
            sys.exit(f"error: no ${var}-{half} in {path}")
        target.append(rgb(m.group(1)))
    missing = [s for s in STOCK_GREYS if s not in greys]
    if missing:
        sys.exit(f"error: {path} is missing grey stops: {', '.join(missing)}")
    grey_map = {STOCK_GREYS[s]: rgb(greys[s]) for s in STOCK_GREYS}
    stock = tuple(rgb(h) for h in STOCK_ACCENTS[name])
    return grey_map, stock, tuple(target)


def build_lut(grey_map, stock, target):
    """Map a source pixel to its replacement, or None to leave it alone."""
    def accent_of(r, g, b):
        hi, lo = max(r, g, b), min(r, g, b)
        if hi == 0 or (hi - lo) / hi < MIN_SATURATION:
            return None
        # The dark variant's assets (*-dark.png) carry the stock -light accent
        # and the light variant's the -dark one, so each maps to its own half.
        fits = [unblend((r, g, b), s) + (t,) for s, t in zip(stock, target)]
        alpha, grey, err, t = min(fits, key=lambda f: f[2])
        if err > MAX_RESIDUAL:
            return None
        return tuple(max(0, min(255, round(alpha * c + grey))) for c in t)

    def lookup(r, g, b):
        accent = accent_of(r, g, b)
        if accent is not None:
            return accent
        if abs(r - g) > 8 or abs(g - b) > 8:
            return None
        best, best_d = None, None
        for src, dst in grey_map.items():
            d = abs(r - src[0]) + abs(g - src[1]) + abs(b - src[2])
            if best_d is None or d < best_d:
                best, best_d = dst, d
        return best if best_d is not None and best_d <= TOLERANCE * 3 else None
    return lookup


def recolor(path, lookup):
    im = Image.open(path).convert("RGBA")
    data = bytearray(im.tobytes())
    cache, changed = {}, 0
    for i in range(0, len(data), 4):
        a = data[i + 3]
        if a == 0:
            continue
        key = bytes(data[i:i + 3])
        if key not in cache:
            cache[key] = lookup(key[0], key[1], key[2])
        dst = cache[key]
        if dst is not None and tuple(key) != dst:
            data[i:i + 3] = bytes(dst)
            changed += 1
    if changed:
        Image.frombytes("RGBA", im.size, bytes(data)).save(path)
    return changed


def main(argv):
    palette = None
    dirs = []
    it = iter(argv)
    for arg in it:
        if arg == "--palette":
            palette = next(it, None) or sys.exit("error: --palette needs a path")
        else:
            dirs.append(arg)
    if not dirs or not palette:
        sys.exit(__doc__.strip().splitlines()[-1])

    grey_map, stock, target = load_palette(palette)
    lookup = build_lut(grey_map, stock, target)

    total = 0
    for d in dirs:
        for path in sorted(Path(d).rglob("*.png")):
            if recolor(path, lookup):
                total += 1
    print(f"==> recoloured {total} asset(s) from {Path(palette).name}")


if __name__ == "__main__":
    main(sys.argv[1:])
