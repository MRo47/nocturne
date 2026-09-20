#!/usr/bin/env bash
set -Eeuo pipefail

# Install the Tela-circle icon theme.
#
# Tela-circle is not packaged for Fedora and publishes no release artifacts,
# so it is installed from a pinned commit using upstream's own install.sh.
# Same author and same pattern as install/gtk-theme.sh.
#
# Only the blue colour variant is built. Upstream's blue is #5677fc, which is
# the folder colour the machine already ran with under McMojave-circle-blue,
# and it stays readable against the GulfGlass surfaces where the orange accent
# would fight the Orchis accent it sits next to.
#
# Usage: install/icon-theme.sh [--dry-run] [--force]

TELA_REPO="https://github.com/vinceliuice/Tela-circle-icon-theme.git"
# Pinned commit. Bump deliberately: upstream rewrites install.sh's flags and
# directory layout between releases, and TELA_ARGS below has to keep matching.
TELA_COMMIT="ee3cf47bcb05c3d99a0860b54254d2ff3d1d2c69"

TELA_COLOR="blue"
# The repository name refers to the circular *app* icons, which are the
# default. Upstream's -c flag is a separate toggle that also rounds the folder
# icons; add it here if the square folders ever look wrong next to Orchis.
TELA_ARGS=("$TELA_COLOR")

ICON_ROOT="${XDG_DATA_HOME:-${HOME}/.local/share}/icons"
# install.sh emits three directories per colour. The base one carries the app,
# device and mimetype icons; -light and -dark hold only the panel/action icons
# that differ and symlink the rest back into the base, so all three are kept
# even though gsettings names just the dark one.
BASE_NAME="Tela-circle-${TELA_COLOR}"
THEME_NAME="${BASE_NAME}-dark"
BASE_DIR="${ICON_ROOT}/${BASE_NAME}"
THEME_DIR="${ICON_ROOT}/${THEME_NAME}"
STAMP="${BASE_DIR}/.nocturne-version"
STAMP_VALUE="${TELA_COMMIT}-${TELA_COLOR}"

dry_run=0
force=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '3,16p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

require_tools() {
    local missing=()
    # gtk-update-icon-cache is called by upstream's install.sh, not by us.
    for tool in git gtk-update-icon-cache gsettings; do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    [ "${#missing[@]}" -eq 0 ] || die "missing required tools: ${missing[*]}"
}

already_installed() {
    [ "$force" -eq 0 ] || return 1
    [ -f "$STAMP" ] || return 1
    [ "$(cat "$STAMP")" = "$STAMP_VALUE" ] || return 1
    [ -f "${THEME_DIR}/index.theme" ]
}

main() {
    parse_args "$@"
    require_tools

    if already_installed; then
        log "${THEME_NAME} already installed from ${TELA_COMMIT}"
        return 0
    fi

    if [ "$dry_run" -eq 1 ]; then
        log "would clone ${TELA_REPO} at ${TELA_COMMIT}"
        log "would run ./install.sh ${TELA_ARGS[*]} -d ${ICON_ROOT}"
        log "would set the icon theme to ${THEME_NAME}"
        return 0
    fi

    local tmp
    tmp="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '${tmp}'" EXIT

    log "cloning Tela-circle at ${TELA_COMMIT}"
    git -C "$tmp" init -q tela
    git -C "${tmp}/tela" remote add origin "$TELA_REPO"
    git -C "${tmp}/tela" fetch -q --depth 1 origin "$TELA_COMMIT"
    git -C "${tmp}/tela" checkout -q FETCH_HEAD

    log "installing into ${ICON_ROOT}"
    mkdir -p "$ICON_ROOT"
    # install.sh removes and rewrites each theme directory it touches, so a
    # rerun after a bumped pin replaces the old icons instead of merging.
    (cd "${tmp}/tela" && ./install.sh "${TELA_ARGS[@]}" -d "$ICON_ROOT")

    [ -f "${THEME_DIR}/index.theme" ] || die "install.sh produced no ${THEME_DIR}"

    printf '%s\n' "$STAMP_VALUE" >"$STAMP"

    log "setting gsettings"
    gsettings set org.gnome.desktop.interface icon-theme "$THEME_NAME"

    log "done: ${THEME_DIR} (restart GTK apps to pick it up)"
}

main "$@"
