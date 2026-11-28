#!/usr/bin/env bash
set -Eeuo pipefail

# Crop an avatar into the circular PNG the lock screen draws.
#
# Noctalia's sticker widget renders an image file as-is: it has no radius, clip
# or fit setting, so a round avatar has to be round in the file itself, which
# means a format with an alpha channel. A JPEG source cannot be circular -- it
# has no transparency, so it renders as a square. This centre-crops the source
# to a square, scales it to 256px and punches a transparent circle out of the
# corners, always writing PNG.
#
# The source defaults to avatar.jpg next to the output, then to the
# AccountsService icon -- the same picture GNOME's user settings writes. Pass a
# path to use something else.
#
# The result is committed to the repository, so this only needs running when the
# picture changes. stow/noctalia/.config/noctalia/session.toml points the
# "lockscreen-avatar@eDP-1" widget at the stowed copy.
#
# Usage: install/avatar.sh [SOURCE_IMAGE] [--dry-run] [--force]

SIZE=256
DST="$(cd "$(dirname "$0")/.." && pwd)/stow/noctalia/.config/noctalia/avatar.png"
SRC=""

dry_run=0
force=0

log()  { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '4,21p' "$0"; exit 0 ;;
            -*)        die "unknown argument: $1" ;;
            *)         [ -n "$SRC" ] && die "more than one source image given"
                       SRC="$1" ;;
        esac
        shift
    done
}

main() {
    parse_args "$@"

    if [ -z "$SRC" ]; then
        for candidate in "$(dirname "$DST")/avatar.jpg" "/var/lib/AccountsService/icons/${USER}"; do
            [ -f "$candidate" ] && { SRC="$candidate"; break; }
        done
    fi

    if [ -z "$SRC" ] || [ ! -f "$SRC" ]; then
        log "skipping: no source image found"
        note "pass one as an argument, or set an account picture in GNOME's settings"
        return 0
    fi

    if [ -f "$DST" ] && [ "$force" -eq 0 ] && [ "$DST" -nt "$SRC" ]; then
        log "avatar.png is already newer than the account picture"
        return 0
    fi

    python3 -c 'import PIL' 2>/dev/null || die "python3 Pillow is required (dnf install python3-pillow)"

    log "cropping ${SRC} to a ${SIZE}px circle"
    if [ "$dry_run" -eq 1 ]; then
        note "would write: ${DST}"
        return 0
    fi

    SRC="$SRC" DST="$DST" SIZE="$SIZE" python3 - <<'PY'
import os
from PIL import Image, ImageDraw

src, dst, n = os.environ["SRC"], os.environ["DST"], int(os.environ["SIZE"])
ss = 4  # supersample the mask, so the circle's edge is not a staircase

img = Image.open(src).convert("RGBA")
side = min(img.size)
left, top = (img.width - side) // 2, (img.height - side) // 2
img = img.crop((left, top, left + side, top + side)).resize((n, n), Image.LANCZOS)

mask = Image.new("L", (n * ss, n * ss), 0)
ImageDraw.Draw(mask).ellipse((0, 0, n * ss - 1, n * ss - 1), fill=255)
img.putalpha(mask.resize((n, n), Image.LANCZOS))

img.save(dst)
PY
    note "wrote ${DST}"
}

main "$@"
