#!/usr/bin/env bash
set -Eeuo pipefail

# Interactively set niri output scale(s) from live display info, instead of
# hand-copying host/example/outputs.kdl and eyeballing a scale.
#
# For each connected output, shows its resolution and physical size (and the
# PPI those imply), then prompts for a scale, defaulting to whatever niri is
# currently using for it. Updates stow/niri/.config/niri/conf.d/outputs.kdl
# in place: that file lists every display this machine uses, and a block only
# applies while its output is connected. For an output that already has a
# block, only its `scale` line changes (mode, position, focus-at-startup and
# comments are kept). An output without one gets a new block appended, placed
# right of the others. Blocks for disconnected outputs are left untouched.
#
# External monitors are written as "make model serial" so their settings
# follow the monitor rather than the port; internal panels (eDP-*, LVDS-*,
# DSI-*) keep their connector name.
#
# Must be run inside a running niri session, since it asks niri for the
# live display list.
#
# Usage: install/display-scale.sh [--dry-run]
#   --dry-run  show detected displays and current scale, but don't prompt or write

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_FILE="${REPO_DIR}/stow/niri/.config/niri/conf.d/outputs.kdl"

dry_run=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            -h|--help) sed -n '3,24p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

require_tools() {
    local missing=()
    for tool in niri python3; do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    [ "${#missing[@]}" -eq 0 ] || die "missing required tools: ${missing[*]}"
    niri msg --json outputs >/dev/null 2>&1 \
        || die "could not reach niri (run this from inside a niri session)"
}

# One tab-separated row per output:
#   connector  model  WxH  physW,physH(mm)  ppi  scale  key
# key is the name outputs.kdl uses: the connector for internal panels,
# "make model serial" (niri's own output name) for everything else.
detect_outputs() {
    local json
    json="$(niri msg --json outputs)"
    python3 - "$json" <<'PYEOF'
import json, sys
data = json.loads(sys.argv[1])
for name, o in data.items():
    mode = o["modes"][o["current_mode"]]
    w, h = mode["width"], mode["height"]
    phys = o.get("physical_size")
    pw = phys[0] if phys else 0
    ph = phys[1] if phys else 0
    scale = o["logical"]["scale"] if o.get("logical") else 1.0
    ppi = round(w / (pw / 25.4)) if pw else 0
    model = " ".join(p for p in (o.get("make"), o.get("model")) if p)
    if name.startswith(("eDP", "LVDS", "DSI")):
        key = name
    else:
        key = " ".join(p or "Unknown" for p in (o.get("make"), o.get("model"), o.get("serial")))
    print(f"{name}\t{model}\t{w}x{h}\t{pw}x{ph}\t{ppi}\t{scale}\t{key}")
PYEOF
}

main() {
    parse_args "$@"
    require_tools

    local rows
    rows="$(detect_outputs)"
    [ -n "$rows" ] || die "niri reported no outputs"

    local row_array
    mapfile -t row_array <<<"$rows"

    log "detected displays:"
    printf '  %-8s %-28s %-10s %-10s %-6s %-6s\n' "OUTPUT" "MODEL" "MODE" "PHYS(mm)" "PPI" "SCALE"
    local row name model mode phys ppi scale key
    for row in "${row_array[@]}"; do
        IFS=$'\t' read -r name model mode phys ppi scale key <<<"$row"
        printf '  %-8s %-28s %-10s %-10s %-6s %-6s\n' "$name" "$model" "$mode" "$phys" "$ppi" "$scale"
    done

    if [ "$dry_run" -eq 1 ]; then
        log "dry run: not prompting or writing ${OUT_FILE#"$REPO_DIR"/}"
        return 0
    fi

    local answers=() chosen
    for row in "${row_array[@]}"; do
        IFS=$'\t' read -r name model mode phys ppi scale key <<<"$row"
        read -r -p "Scale for ${name} (${model}, ${mode}, ~${ppi} ppi) [${scale}]: " chosen
        answers+=("${row}"$'\t'"${chosen:-$scale}")
    done

    ANSWERS="$(printf '%s\n' "${answers[@]}")" python3 - "$OUT_FILE" <<'PYEOF'
import os, re, sys

path = sys.argv[1]
text = open(path).read() if os.path.exists(path) else ""
lines = text.splitlines()

block_re = re.compile(r'^output\s+"((?:[^"\\]|\\.)*)"\s*\{\s*$')

def find_block(key):
    for i, line in enumerate(lines):
        m = block_re.match(line)
        if m and m.group(1).replace('\\"', '"') == key:
            for j in range(i + 1, len(lines)):
                if lines[j].strip() == "}":
                    return i, j
    return None

def right_edge():
    # Rightmost logical x across existing blocks, from position + mode / scale.
    edge, i = 0, 0
    while i < len(lines):
        if block_re.match(lines[i]):
            x = w = None
            sc = 1.0
            i += 1
            while i < len(lines) and lines[i].strip() != "}":
                t = lines[i].strip()
                if m := re.match(r"position\s+x=(-?\d+)", t): x = int(m.group(1))
                if m := re.match(r'mode\s+"(\d+)x', t): w = int(m.group(1))
                if m := re.match(r"scale\s+([\d.]+)", t): sc = float(m.group(1))
                i += 1
            if x is not None and w is not None:
                edge = max(edge, x + round(w / sc))
        i += 1
    return edge

for row in os.environ["ANSWERS"].splitlines():
    name, model, mode, phys, ppi, _old, key, scale = row.split("\t")
    found = find_block(key)
    if found:
        i, j = found
        for k in range(i + 1, j):
            if re.match(r"\s*scale\s", lines[k]):
                lines[k] = re.sub(r"scale\s+\S+", f"scale {scale}", lines[k])
                break
        else:
            lines.insert(i + 1, f"    scale {scale}")
        print(f"==> {key}: scale {scale} (updated)")
    else:
        x = right_edge()
        if lines and lines[-1].strip():
            lines.append("")
        lines += [
            f"// {name}: {model}, {mode}, {phys}mm, ~{ppi} ppi.",
            f'output "{key}" {{',
            f"    scale {scale}",
            f"    position x={x} y=0",
            "}",
        ]
        print(f"==> {key}: scale {scale}, position x={x} (added)")

open(path, "w").write("\n".join(lines).rstrip("\n") + "\n")
PYEOF

    log "updated ${OUT_FILE#"$REPO_DIR"/}"
}

main "$@"
