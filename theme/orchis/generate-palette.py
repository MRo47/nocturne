#!/usr/bin/env python3
"""Generate an Orchis colour palette from a Noctalia palette JSON.

install/gtk-theme.sh calls this when a Noctalia palette has no hand-written
theme/orchis/_color-palette-<name>.scss. A hand-written file always wins, so
generate one, copy it into theme/orchis/ and tune it when the automatic result
needs work.

Where each Orchis colour comes from:

  accent slot    mPrimary, in whichever free Orchis slot (blue, teal, green or
                 pink) is nearest in hue. The other slots carry meaning: red is
                 error, yellow warning, sea success, purple visited links and
                 orange drop targets, so the accent never takes those.
  red            mError
  purple/blue/teal/green/yellow
                 the terminal ANSI colours (magenta, blue, cyan, green, yellow)
  pink, orange   mixes: red+magenta and red+yellow
  grey ramp      anchored on the surfaces (see GREY_ANCHORS) and interpolated

Orchis's "-light" accents are the ones its DARK variant uses, and they come
from the palette's "dark" block. "-dark" accents come from the "light" block;
a palette with no light block gets its dark colours darkened to 4.5:1 on white.

Usage: generate-palette.py PALETTE.json [-o OUT.scss]
"""

import colorsys
import json
import sys
from pathlib import Path

# Orchis's -t names for the slots the accent may take, with the hue of the
# stock -light colour (degrees) used to pick the nearest. "default" is blue.
FREE_SLOTS = {"default": 216, "teal": 174, "green": 123, "pink": 340}
SLOT_VAR = {"default": "blue"}

STOPS = ["050", "100", "150", "200", "250", "300", "350", "400", "450", "500",
         "550", "600", "650", "700", "750", "800", "850", "900", "950"]


# ---- colour maths ----------------------------------------------------------

def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def hexc(c):
    return "#%02x%02x%02x" % tuple(max(0, min(255, round(v))) for v in c)


def mix(a, b, t):
    """t = 0 gives a, t = 1 gives b."""
    a, b = rgb(a), rgb(b)
    return hexc(tuple(x + (y - x) * t for x, y in zip(a, b)))


def luminance(h):
    def ch(v):
        v /= 255
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (ch(v) for v in rgb(h))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def hue_sat(h):
    r, g, b = (v / 255 for v in rgb(h))
    hh, _, s = colorsys.rgb_to_hls(r, g, b)
    return hh * 360, s


def darken_for_white(h, target=4.5):
    """Lower HLS lightness until h reads on white; keeps hue and saturation."""
    r, g, b = (v / 255 for v in rgb(h))
    hh, l, s = colorsys.rgb_to_hls(r, g, b)
    while l > 0.05 and contrast(h, "#ffffff") < target:
        l -= 0.01
        h = hexc(tuple(v * 255 for v in colorsys.hls_to_rgb(hh, l, s)))
    return h


# ---- palette ---------------------------------------------------------------

def pick_slot(primary):
    hue, sat = hue_sat(primary)
    if sat < 0.06:
        sys.exit(f"error: mPrimary {primary} has no hue to match an Orchis accent "
                 "slot; write the palette by hand")

    def dist(slot):
        d = abs(hue - FREE_SLOTS[slot]) % 360
        return min(d, 360 - d)
    return min(FREE_SLOTS, key=dist)


def accents(dark, light):
    """Return {name: (light_hex, dark_hex)} in Orchis's naming."""
    dt, lt = dark["terminal"]["normal"], (light or {}).get("terminal", {}).get("normal")

    def pair(dark_value, light_value):
        if light_value is None:
            light_value = darken_for_white(dark_value)
        return dark_value, light_value

    def term(name):
        return pair(dt[name], lt[name] if lt else None)

    out = {
        "red": pair(dark["mError"], light["mError"] if light else None),
        "purple": term("magenta"),
        "blue": term("blue"),
        "teal": term("cyan"),
        "green": term("green"),
        "yellow": term("yellow"),
    }
    # The light-variant mixes are mixed from the light-variant pair, not
    # darkened again, so they keep the same relation as the dark ones.
    out["pink"] = tuple(mix(out["red"][i], out["purple"][i], 0.5) for i in (0, 1))
    out["orange"] = tuple(mix(out["red"][i], out["yellow"][i], 0.5) for i in (0, 1))
    lbright = (light or {}).get("terminal", {}).get("bright")
    out["sea"] = pair(out["green"][0], lbright["green"] if lbright else None)
    return out


def grey_ramp(dark, light):
    term = dark["terminal"]
    base = term.get("background", dark["mSurface"])
    outline = dark["mOutline"]
    # 650 is the sidebar, one step above the base. ANSI black usually is that
    # step; when it is not lighter than the base, step toward the outline.
    sidebar = term["normal"]["black"]
    if luminance(sidebar) <= luminance(base):
        sidebar = mix(base, outline, 0.3)

    if light:
        snow = light["mSurface"]
        mist = light["mSurfaceVariant"]
    else:
        snow = mix(dark["mOnSurface"], "#ffffff", 0.45)
        mist = dark["mOnSurface"]

    anchors = {                      # stop index -> colour
        0: mix(snow, "#ffffff", 0.5),
        1: snow,                     # light window background
        3: mist,
        7: dark["mOnSurfaceVariant"],
        10: outline,
        12: sidebar,
        13: base,                    # dark $base: file list, text view, headerbar
        18: dark["mShadow"],
    }
    keys = sorted(anchors)
    ramp = {}
    for lo, hi in zip(keys, keys[1:]):
        for i in range(lo, hi + 1):
            ramp[STOPS[i]] = mix(anchors[lo], anchors[hi], (i - lo) / (hi - lo))

    lum = [luminance(ramp[s]) for s in STOPS]
    if any(a < b for a, b in zip(lum, lum[1:])):
        sys.exit("error: the grey ramp is not monotonic (a surface is lighter than "
                 "the colour above it); write the palette by hand")
    return ramp


def render(src, data):
    dark = data["dark"]
    light = data.get("light")
    slot = pick_slot(dark["mPrimary"])
    acc = accents(dark, light)
    var = SLOT_VAR.get(slot, slot)
    acc[var] = (dark["mPrimary"],
                light["mPrimary"] if light else darken_for_white(dark["mPrimary"]))
    # $sea (success) was taken from the palette's green before this override,
    # so success stays green even when the accent lands in the green slot.
    ramp = grey_ramp(dark, light)

    lines = [
        f"// orchis-accent: {slot}",
        "//",
        f"// GENERATED from {src.name} by theme/orchis/generate-palette.py.",
        "// Do not edit: copy it to theme/orchis/_color-palette-<name>.scss and",
        "// edit that instead; a hand-written file always wins.",
        "",
    ]
    for name in ["red", "pink", "purple", "blue", "teal", "green", "sea",
                 "yellow", "orange"]:
        lo, hi = acc[name]
        lines += [f"${name}-light: {lo};", f"${name}-dark: {hi};"]
    lines.append("")
    lines += [f"$grey-{s}: {ramp[s]};" for s in STOPS]
    lines += [
        "",
        "$white: #ffffff;",
        "$black: #000000;",
        "",
        f"$button-close: {acc['red'][0]};",
        f"$button-max: {acc['green'][0]};",
        f"$button-min: {acc['yellow'][0]};",
        "",
    ]
    return "\n".join(lines)


def main(argv):
    args = list(argv)
    out = None
    if "-o" in args:
        i = args.index("-o")
        if i + 1 >= len(args):
            sys.exit("error: -o needs a path")
        out = Path(args[i + 1])
        del args[i:i + 2]
    if len(args) != 1:
        sys.exit(__doc__.strip().splitlines()[-1])

    src = Path(args[0])
    scss = render(src, json.loads(src.read_text()))
    if out:
        out.write_text(scss)
    else:
        sys.stdout.write(scss)


if __name__ == "__main__":
    main(sys.argv[1:])
