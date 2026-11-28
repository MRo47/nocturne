#!/usr/bin/env bash
set -Eeuo pipefail

# Strip GUI-written overrides out of Noctalia's state file.
#
# Noctalia merges two layers key by key: the handwritten TOML in
# ~/.config/noctalia/ (this repository, via stow/noctalia) and whatever the
# settings GUI saves to ~/.local/state/noctalia/settings.toml. State wins.
#
# Because the merge is per key and not per table, one stale value in state is
# enough to defeat a whole block of handwritten config -- an `enabled = false`,
# or a `widget_order` naming one widget -- while the rest of that block still
# shows up in `noctalia config export` and looks applied. So the fix is to
# delete the table from state outright rather than to match it key for key.
#
# Each table named in STRIP_TABLES is removed; everything else in the file is
# left untouched, because the GUI legitimately owns settings this repository
# does not carry.
#
# Noctalia keeps its settings in memory and rewrites this file, so a restart is
# needed for the change to show. config-reload is not enough.
#
# Usage: install/noctalia-state.sh [--dry-run] [--force]

STATE_FILE="${HOME}/.local/state/noctalia/settings.toml"

# Top-level tables this repository owns under stow/noctalia/.config/noctalia/.
# Name the parent only; subtables go with it. Add one here once its settings
# live in the repository and the GUI's copy is only getting in the way.
STRIP_TABLES=(lockscreen_widgets)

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
            -h|--help) sed -n '4,24p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

# Tables present in the file, in STRIP_TABLES order. A header may be indented
# and may be a subtable, so match the first path segment of each.
present_tables() {
    local table
    for table in "${STRIP_TABLES[@]}"; do
        grep -qE "^[[:space:]]*\[\[?${table}[].]" "$STATE_FILE" && printf '%s\n' "$table"
    done
    return 0
}

# Drop every line of a listed table, from its header to the next header that
# belongs to something else. Blank lines inside the block go with it; the one
# before the header is kept, so the file keeps its spacing.
strip_tables() {
    awk -v tables="${STRIP_TABLES[*]}" '
        BEGIN { split(tables, t, " "); for (i in t) strip[t[i]] = 1 }
        /^[[:space:]]*\[/ {
            path = $0
            sub(/^[[:space:]]*\[\[?/, "", path)
            # The first segment is always a bare key, so cut at the first
            # separator; a quoted subtable key may itself contain dots.
            name = substr(path, 1, match(path, /[.\]]/) - 1)
            dropping = (name in strip)
        }
        !dropping { print }
    ' "$STATE_FILE"
}

# Both files must parse, and the new one must differ from the old in exactly
# the stripped tables -- nothing else added, removed or rewritten.
verify_strip() {
    local candidate="$1"
    OLD="$STATE_FILE" NEW="$candidate" TABLES="${STRIP_TABLES[*]}" python3 - <<'PY'
import os, sys, tomllib

def load(path):
    with open(path, "rb") as fh:
        return tomllib.load(fh)

try:
    old, new = load(os.environ["OLD"]), load(os.environ["NEW"])
except tomllib.TOMLDecodeError as exc:
    sys.exit(f"the rewritten file is not valid TOML: {exc}")

expected = {k: v for k, v in old.items() if k not in os.environ["TABLES"].split()}
if new != expected:
    lost = sorted(set(expected) - set(new))
    gained = sorted(set(new) - set(expected))
    changed = sorted(k for k in set(new) & set(expected) if new[k] != expected[k])
    sys.exit("rewrite would not be clean: "
             f"lost={lost} gained={gained} changed={changed}")
PY
}

main() {
    parse_args "$@"

    if [ ! -f "$STATE_FILE" ]; then
        log "skipping: no ${STATE_FILE}"
        note "Noctalia writes it the first time a setting is changed in the GUI"
        return 0
    fi

    local found=()
    mapfile -t found < <(present_tables)

    if [ "${#found[@]}" -eq 0 ] && [ "$force" -eq 0 ]; then
        log "no GUI overrides to strip from settings.toml"
        return 0
    fi

    if [ "${#found[@]}" -eq 0 ]; then
        log "nothing to strip; rewriting anyway (--force)"
    else
        log "stripping from settings.toml: ${found[*]}"
    fi

    local candidate
    candidate="$(mktemp)"
    # shellcheck disable=SC2064  # expand the path now, while it is known
    trap "rm -f '${candidate}'" EXIT
    strip_tables >"$candidate"
    verify_strip "$candidate" || die "refusing to write; settings.toml is unchanged"

    if [ "$dry_run" -eq 1 ]; then
        note "would rewrite ${STATE_FILE}:"
        diff -u --label "settings.toml" --label "settings.toml (stripped)" \
            "$STATE_FILE" "$candidate" | sed 's/^/    /' || true
        return 0
    fi

    local backup="${STATE_FILE}.bak-$(date +%Y%m%d-%H%M%S)"
    cp -p "$STATE_FILE" "$backup"
    cat "$candidate" >"$STATE_FILE"
    note "wrote ${STATE_FILE}"
    note "backup: ${backup}"

    if pgrep -x noctalia >/dev/null 2>&1; then
        log "Noctalia is running and still holds the old settings in memory"
        note "restart it -- config-reload will not do -- then check with:"
        note "  noctalia config export | grep -A3 '^\\[lockscreen_widgets\\]'"
    fi
}

main "$@"
