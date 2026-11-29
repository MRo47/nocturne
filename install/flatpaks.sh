#!/usr/bin/env bash
set -Eeuo pipefail

# Install the Flatpak apps declared in packages/flatpaks.list from Flathub.
#
# Fedora configures Flathub as a *filtered* remote (fedora-flathub-remote): only
# an allow-listed subset of apps is visible, and com.google.Chrome is not in it.
# So the filter is removed first, or the remote added if it is missing, as on a
# minimal install. Both are system-wide changes and go through sudo.
#
# Apps are installed system-wide, matching the ones already on this machine.
# Only missing apps are installed; nothing is ever uninstalled.
#
# Usage: install/flatpaks.sh [--dry-run] [--force]

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="${REPO_DIR}/packages/flatpaks.list"
REMOTE="flathub"
REMOTE_URL="https://dl.flathub.org/repo/flathub.flatpakrepo"

dry_run=0
force=0

log()  { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
skip() { printf '==> skipping: %s\n' "$*"; exit 0; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '4,14p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

run() {
    if [ "$dry_run" -eq 1 ]; then
        note "would run: $*"
    else
        "$@"
    fi
}

read_manifest() {
    sed -e 's/#.*//' -e 's/[[:space:]]//g' "$MANIFEST" | grep -v '^$' || true
}

# The options column reads e.g. "system,filtered".
remote_options() {
    flatpak remotes --system --columns=name,options 2>/dev/null |
        awk -v r="$REMOTE" '$1 == r { print $2 }'
}

ensure_remote() {
    local opts
    opts="$(remote_options)"
    if [ -z "$opts" ]; then
        log "adding the ${REMOTE} remote"
        run sudo flatpak remote-add --system --if-not-exists "$REMOTE" "$REMOTE_URL"
    elif [[ ",${opts}," == *,filtered,* ]]; then
        log "removing Fedora's filter from the ${REMOTE} remote"
        run sudo flatpak remote-modify --system --no-filter "$REMOTE"
    else
        log "${REMOTE} remote is configured and unfiltered"
    fi
}

installed() {
    flatpak info --system "$1" >/dev/null 2>&1
}

main() {
    parse_args "$@"
    command -v flatpak >/dev/null 2>&1 || skip "flatpak is not installed"
    [ -f "$MANIFEST" ] || die "no ${MANIFEST}"

    ensure_remote

    local apps=() missing=() app
    mapfile -t apps < <(read_manifest)
    for app in "${apps[@]}"; do
        if [ "$force" -eq 1 ] || ! installed "$app"; then
            missing+=("$app")
        fi
    done

    if [ "${#missing[@]}" -eq 0 ]; then
        log "all ${#apps[@]} declared Flatpaks are installed"
        return 0
    fi

    log "installing ${#missing[@]} Flatpak(s): ${missing[*]}"
    # --or-update makes --force reinstall-safe: an installed app is updated
    # rather than failing the run.
    run sudo flatpak install --system --noninteractive -y --or-update "$REMOTE" "${missing[@]}"
}

main "$@"
