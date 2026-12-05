#!/usr/bin/env bash
set -Eeuo pipefail

# Seed data for the Noctalia plugins enabled in
# stow/noctalia/.config/noctalia/plugins.toml.
#
# Noctalia installs the plugins themselves from that list. What it cannot know
# is data a plugin keeps in its own state directory, which the settings GUI
# edits and the repository therefore only seeds:
#
#   system/noctalia-plugins/world_clock-zones.json
#     -> ~/.local/state/noctalia/plugins/data/noctalia/world_clock/zones.json
#
# An existing file is left alone (--force overwrites it), since the panel's
# "add zone" writes there. Restart Noctalia for a seeded file to show.
#
# Usage: install/noctalia-plugins.sh [--dry-run] [--force]

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${REPO_DIR}/system/noctalia-plugins/world_clock-zones.json"
DST="${HOME}/.local/state/noctalia/plugins/data/noctalia/world_clock/zones.json"

dry_run=0
force=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '4,17p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

main() {
    parse_args "$@"
    [ -f "$SRC" ] || die "no ${SRC}"

    if [ -f "$DST" ] && [ "$force" -eq 0 ]; then
        log "World Clock zones already set (${DST})"
        return 0
    fi
    if [ "$dry_run" -eq 1 ]; then
        log "would seed World Clock zones into ${DST}"
        return 0
    fi
    log "seeding World Clock zones into ${DST}"
    install -D -m 0644 "$SRC" "$DST"
}

main "$@"
