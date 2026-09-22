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
ENV_DIR="${HOME}/.config/environment.d"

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

# stow debris. A systemd-user package used to live in this repository; when it
# was dropped, the symlink stow had already made in ~/.config was left pointing
# at a directory that is no longer there. systemd cannot create
# sockets.target.wants inside a dangling link, and says so by naming the path it
# could not reach: "Failed to enable unit: Unit .../sockets.target.wants/
# gcr-ssh-agent.socket does not exist". Clearing the link lets systemd make a
# real directory on the next enable. Only ever removes a link with nothing at
# the end of it, never a directory or a live symlink.
clear_dangling_systemd_link() {
    local link="${HOME}/.config/systemd"
    [ -L "$link" ] && [ ! -e "$link" ] || return 0

    log "removing the dangling ~/.config/systemd symlink"
    note "it points at $(readlink "$link"), which does not exist"
    if [ "$dry_run" -eq 1 ]; then
        note "would run: rm ${link}"
        return 0
    fi
    rm "$link"
}

# environment.d files are applied in filename order, so a later one silently
# wins. A hand-rolled SSH_AUTH_SOCK left over from getting the agent working
# before this repository existed usually sorts after stow/environment's
# 50-ssh-agent.conf and points at a different agent, which is hard to see: the
# stowed file is present and correct and simply has no effect. Anything here
# that sets SSH_AUTH_SOCK and is not ours is moved aside.
clear_conflicting_env_files() {
    local ours file found=()
    ours="$(readlink -f "${ENV_DIR}/50-ssh-agent.conf" 2>/dev/null || true)"

    for file in "${ENV_DIR}"/*.conf; do
        [ -e "$file" ] || continue
        [ "$(readlink -f "$file")" = "$ours" ] && continue
        grep -q '^[[:space:]]*SSH_AUTH_SOCK=' "$file" && found+=("$file")
    done
    [ "${#found[@]}" -gt 0 ] || return 0

    log "these environment.d files also set SSH_AUTH_SOCK and override ours:"
    printf '    %s\n' "${found[@]}"
    if [ "$dry_run" -eq 1 ]; then
        note "would move them to ${ENV_DIR}/<name>.bak-$(date +%Y%m%d-%H%M%S)"
        return 0
    fi
    for file in "${found[@]}"; do
        mv "$file" "${file}.bak-$(date +%Y%m%d-%H%M%S)"
        note "moved aside: ${file}"
    done
    note "log out and in once for the change to reach the user manager"
}

# Same leftover, third copy: an export in ~/.bashrc beats environment.d for
# every interactive shell, so terminals keep talking to the old agent even once
# the user manager is right. ~/.bashrc is Fedora's file with local edits in it,
# so comment the line out rather than rewrite the file.
clear_bashrc_override() {
    local rc="${HOME}/.bashrc"
    [ -f "$rc" ] || return 0
    grep -qE '^[[:space:]]*export[[:space:]]+SSH_AUTH_SOCK=' "$rc" || return 0
    grep -qE '^[[:space:]]*export[[:space:]]+SSH_AUTH_SOCK=.*gcr/ssh' "$rc" && return 0

    log "~/.bashrc exports SSH_AUTH_SOCK and overrides environment.d"
    grep -nE '^[[:space:]]*export[[:space:]]+SSH_AUTH_SOCK=' "$rc" | sed 's/^/    /'
    if [ "$dry_run" -eq 1 ]; then
        note "would comment that line out"
        return 0
    fi
    cp -p "$rc" "${rc}.bak-$(date +%Y%m%d-%H%M%S)"
    sed -i -E 's|^([[:space:]]*export[[:space:]]+SSH_AUTH_SOCK=.*)$|# nocturne: superseded by ~/.config/environment.d/50-ssh-agent.conf\n#\1|' "$rc"
    note "commented it out; backup alongside ~/.bashrc"
}

# Enabled with `systemctl --global enable`, it runs a second agent for every
# user on the machine and is what this setup replaces. Undoing that needs root,
# and this script deliberately does not use sudo, so only report it.
report_openssh_agent() {
    systemctl --user is-enabled --quiet ssh-agent.socket 2>/dev/null || return 0

    log "ssh-agent.socket is also enabled, so two agents are running"
    note "disable it with: sudo systemctl --global disable ssh-agent.socket"
    note "then log out and in; ssh-add your keys again against the gcr agent"
}

main() {
    parse_args "$@"

    if ! systemctl --user cat "$UNIT" >/dev/null 2>&1; then
        log "skipping: ${UNIT} is not installed (is the gcr package present?)"
        return 0
    fi

    clear_conflicting_env_files
    clear_bashrc_override
    report_openssh_agent

    if systemctl --user is-enabled --quiet "$UNIT" && systemctl --user is-active --quiet "$UNIT"; then
        log "${UNIT} is already enabled and running"
        return 0
    fi

    clear_dangling_systemd_link

    log "enabling ${UNIT}"
    if [ "$dry_run" -eq 1 ]; then
        note "would run: systemctl --user enable --now ${UNIT}"
        return 0
    fi
    systemctl --user enable --now "$UNIT"
}

main "$@"
