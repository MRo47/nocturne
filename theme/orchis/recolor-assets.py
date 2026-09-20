#!/usr/bin/env python3
"""Recolour Orchis's pre-rendered PNG assets to the GulfGlass palette.

Orchis draws a few widgets from bitmaps rather than CSS: most visibly the
Nautilus sidebar's selected row, which is a 9-slice PNG whose edges are baked
with Orchis's stock grey ramp. Those bitmaps cannot follow the SCSS palette, so
a selected row renders as a warm-grey shape sitting on our blue-grey
background, offset by the slice widths.

This remaps the stock colours in those PNGs onto ours, preserving alpha. It is
a narrow fix: only pixels matching a stock grey stop or the stock accent are
touched, so anything already palette-neutral is left alone.

The target colours are read from _color-palette-gulf.scss rather than repeated
here, so editing the ramp cannot leave the bitmaps behind.

Usage: recolor-assets.py <assets-dir> [<assets-dir> ...] [--palette FILE]
"""

import re
import sys
from pathlib import Path

try:
    from PIL import Image
except ImportError:
    sys.exit("error: python3-pillow is required")

DEFAULT_PALETTE = Path(__file__).resolve().parent / "_color-palette-gulf.scss"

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


def load_palette(path):
    """Return (grey_map, accent) from the SCSS palette."""
    text = Path(path).read_text()
    greys = dict(re.findall(r"\$grey-(\d+):\s*(#[0-9A-Fa-f]{6})", text))
    accent = re.search(r"\$orange-light:\s*(#[0-9A-Fa-f]{6})", text)
    if not accent:
        sys.exit(f"error: no $orange-light in {path}")
    missing = [s for s in STOCK_GREYS if s not in greys]
    if missing:
        sys.exit(f"error: {path} is missing grey stops: {', '.join(missing)}")
    return {STOCK_GREYS[s]: rgb(greys[s]) for s in STOCK_GREYS}, rgb(accent.group(1))


def build_lut(grey_map, accent):
    """Map a source pixel to its replacement, or None to leave it alone."""
    def lookup(r, g, b):
        # Orchis's stock accent for the orange build is #FB8C00; the assets use
        # a couple of near variants, so match the hue band rather than the hex.
        if r > 200 and 100 < g < 180 and b < 60:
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
    palette = DEFAULT_PALETTE
    dirs = []
    it = iter(argv)
    for arg in it:
        if arg == "--palette":
            palette = next(it, None) or sys.exit("error: --palette needs a path")
        else:
            dirs.append(arg)
    if not dirs:
        sys.exit(__doc__.strip().splitlines()[-1])

    grey_map, accent = load_palette(palette)
    lookup = build_lut(grey_map, accent)

    total = 0
    for d in dirs:
        for path in sorted(Path(d).rglob("*.png")):
            if recolor(path, lookup):
                total += 1
    print(f"==> recoloured {total} asset(s) from {Path(palette).name}")


if __name__ == "__main__":
    main(sys.argv[1:])
