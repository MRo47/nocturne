#!/usr/bin/env bash
set -Eeuo pipefail

# Make Noctalia Greeter, run by greetd, the login screen.
#
#   1. /etc/greetd/config.toml from system/greetd/config.toml, which points
#      greetd at noctalia-greeter-session as the greetd user
#   2. the greeter's state directory and its greeter.toml / sync.toml, via the
#      package's own `noctalia-greeter-apply-appearance --setup-system`
#   3. greeter.toml replaced by system/noctalia-greeter/greeter.toml (layout
#      close to the lock screen; the look itself comes from Noctalia's sync)
#   4. a check that Fedora's /etc/pam.d/greetd still unlocks gnome-keyring
#   5. greetd enabled as display-manager.service, graphical.target the default
#
# Upstream's setup_greeter_system.sh is not used: its PAM step adds a
# `session required pam_systemd.so` line to /etc/pam.d/greetd, which Fedora
# already gets through system-auth, so it would run twice.
#
# Nothing is started or stopped; the change takes effect on the next boot. If
# another display manager (GDM on Workstation) is enabled this step skips,
# unless --replace-dm is given, which disables that one first.
#
# Needs sudo. install/fedora.sh runs it last, forwarding --replace-dm.
#
# Usage: install/greeter.sh [--dry-run] [--force] [--replace-dm]

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_CONFIG="${REPO_DIR}/system/greetd/config.toml"
SRC_GREETER_TOML="${REPO_DIR}/system/noctalia-greeter/greeter.toml"
DST_CONFIG="/etc/greetd/config.toml"
PAM_FILE="/etc/pam.d/greetd"
GREETER_USER="greetd"
STATE_DIR="/var/lib/noctalia-greeter"
UNIT="greetd.service"
STAMP="$(date +%Y%m%d-%H%M%S)"

dry_run=0
force=0
replace_dm=0

log()  { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
skip() { printf '==> skipping: %s\n' "$*"; exit 0; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run)    dry_run=1 ;;
            --force)      force=1 ;;
            --replace-dm) replace_dm=1 ;;
            -h|--help)    sed -n '4,25p' "$0"; exit 0 ;;
            *)            die "unknown argument: $1" ;;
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

require_packages() {
    local pkg missing=()
    for pkg in greetd noctalia-greeter; do
        rpm -q --quiet "$pkg" || missing+=("$pkg")
    done
    [ "${#missing[@]}" -eq 0 ] ||
        skip "not installed: ${missing[*]} (install/fedora.sh installs them unless --skip-packages)"
}

# display-manager.service is a symlink to whichever unit claimed the alias.
current_dm() {
    local target
    target="$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)"
    [ -n "$target" ] && [ -e "$target" ] && basename "$target"
    return 0
}

check_display_manager() {
    local dm
    dm="$(current_dm)"
    [ -z "$dm" ] || [ "$dm" = "$UNIT" ] && return 0

    if [ "$replace_dm" -eq 0 ]; then
        skip "${dm} is the enabled display manager; rerun with --replace-dm to
     switch to greetd on the next boot (${dm} is disabled, not stopped)"
    fi
    log "disabling ${dm} (it keeps running until reboot)"
    run sudo systemctl disable "$dm"
}

install_config() {
    if [ "$force" -eq 0 ] && cmp -s "$SRC_CONFIG" "$DST_CONFIG"; then
        log "${DST_CONFIG} already points at noctalia-greeter-session"
        return 0
    fi
    if [ -f "$DST_CONFIG" ] && ! cmp -s "$SRC_CONFIG" "$DST_CONFIG"; then
        log "replacing ${DST_CONFIG} (old copy kept as config.toml.nocturne-bak-${STAMP})"
        run sudo cp -p "$DST_CONFIG" "${DST_CONFIG}.nocturne-bak-${STAMP}"
    else
        log "installing ${DST_CONFIG}"
    fi
    run sudo install -m 0644 -o root -g root "$SRC_CONFIG" "$DST_CONFIG"
}

# The state directory is 0750 greetd:greetd, so even its contents' existence
# takes root to see. --setup-system writes greeter.toml (declarative, never
# touched again by the UI or sync) and an empty sync.toml; rerunning it would
# only rewrite the defaults, so it is skipped once greeter.toml is there.
setup_state() {
    if [ "$dry_run" -eq 1 ]; then
        note "would create ${STATE_DIR} and run --setup-system unless greeter.toml exists"
        return 0
    fi
    if [ "$force" -eq 0 ] && sudo test -f "${STATE_DIR}/greeter.toml"; then
        log "${STATE_DIR}/greeter.toml already set up"
        return 0
    fi
    log "setting up ${STATE_DIR} for the ${GREETER_USER} user"
    sudo systemd-tmpfiles --create noctalia-greeter.conf
    sudo env GREETER_USER="$GREETER_USER" noctalia-greeter-apply-appearance --setup-system
}

# Root only: the state directory is 0750 greetd:greetd. --setup-system's
# default greeter.toml is kept aside the first time.
install_greeter_toml() {
    local dst="${STATE_DIR}/greeter.toml"
    if [ "$dry_run" -eq 1 ]; then
        note "would install ${dst} from ${SRC_GREETER_TOML}"
        return 0
    fi
    if [ "$force" -eq 0 ] && sudo cmp -s "$SRC_GREETER_TOML" "$dst"; then
        log "${dst} is up to date"
        return 0
    fi
    if sudo test -f "$dst"; then
        log "replacing ${dst} (old copy kept as greeter.toml.nocturne-bak-${STAMP})"
        sudo cp -p "$dst" "${dst}.nocturne-bak-${STAMP}"
    else
        log "installing ${dst}"
    fi
    sudo install -m 0644 -o "$GREETER_USER" -g "$GREETER_USER" "$SRC_GREETER_TOML" "$dst"
}

# Fedora's file has both lines, as `-auth` / `-session` (skipped silently if the
# module is missing, hence gnome-keyring-pam in packages/desktop.txt). Only
# report; the file belongs to the greetd RPM.
check_pam() {
    local ok=1
    grep -qE '^-?auth[[:space:]].*pam_gnome_keyring\.so' "$PAM_FILE" || ok=0
    grep -qE '^-?session[[:space:]].*pam_gnome_keyring\.so.*auto_start' "$PAM_FILE" || ok=0
    if [ "$ok" -eq 1 ]; then
        log "${PAM_FILE} unlocks gnome-keyring at login"
    else
        log "warning: ${PAM_FILE} does not call pam_gnome_keyring.so for both auth and session"
        note "the keyring will stay locked after login; see docs/recovery.md"
    fi
}

enable_greetd() {
    if systemctl is-enabled --quiet "$UNIT" 2>/dev/null; then
        log "${UNIT} is already enabled"
    else
        log "enabling ${UNIT} for the next boot"
        run sudo systemctl enable "$UNIT"
    fi

    if [ "$(systemctl get-default)" != "graphical.target" ]; then
        log "setting graphical.target as the default boot target"
        run sudo systemctl set-default graphical.target
    fi
}

main() {
    parse_args "$@"
    [ -f "$SRC_CONFIG" ] || die "no ${SRC_CONFIG}"
    [ -f "$SRC_GREETER_TOML" ] || die "no ${SRC_GREETER_TOML}"
    require_packages
    check_display_manager
    install_config
    setup_state
    install_greeter_toml
    check_pam
    enable_greetd

    [ "$dry_run" -eq 1 ] && return 0
    log "done -- the greeter takes over tty1 on the next boot"
    note "optional, so Noctalia's auto-sync to the greeter stops asking for a password:"
    note "  sudo noctalia-greeter passwordless-sync enable ${USER}"
}

main "$@"
