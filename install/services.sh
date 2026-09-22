#!/usr/bin/env bash
set -Eeuo pipefail

# Start the SSH agent at login, so ssh and git find their keys without an
# `eval $(ssh-agent)` in every shell.
#
# GNOME used to do this as part of its session. Outside it nothing does: current
# gnome-keyring no longer has an SSH component, and gcr-ssh-agent -- the
# replacement, from the gcr package -- ships with its socket unit disabled.
# Enabling the socket makes systemd start the agent on first use. The matching
# SSH_AUTH_SOCK export lives in stow/environment.
#
# Usage: install/services.sh [--dry-run] [--force]

UNIT="gcr-ssh-agent.socket"

dry_run=0

log()  { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   ;;   # accepted for uniformity; enabling is already idempotent
            -h|--help) sed -n '4,15p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

main() {
    parse_args "$@"

    if ! systemctl --user cat "$UNIT" >/dev/null 2>&1; then
        log "skipping: ${UNIT} is not installed (is the gcr package present?)"
        return 0
    fi

    if systemctl --user is-enabled --quiet "$UNIT" && systemctl --user is-active --quiet "$UNIT"; then
        log "${UNIT} is already enabled and running"
        return 0
    fi

    log "enabling ${UNIT}"
    if [ "$dry_run" -eq 1 ]; then
        note "would run: systemctl --user enable --now ${UNIT}"
        return 0
    fi
    systemctl --user enable --now "$UNIT"
}

main "$@"
