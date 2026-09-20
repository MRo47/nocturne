#!/usr/bin/env bash
set -Eeuo pipefail

# Install the McMojave-circle icon theme.
#
# Not packaged for Fedora and publishes no release artifacts, so it is
# installed from a pinned commit using upstream's own install.sh. Same author
# and same pattern as install/gtk-theme.sh.
#
# The blue variant is the one this machine has always run. install.sh builds
# the base, -light and -dark directories for it in one pass.
#
# Usage: install/icon-theme.sh [--dry-run] [--force]

MCMOJAVE_REPO="https://github.com/vinceliuice/McMojave-circle.git"
# Pinned commit. Bump deliberately: upstream reshuffles install.sh's flags and
# the per-variant directory layout between revisions.
MCMOJAVE_COMMIT="a9e4b9b59d39970516f1bca182934fd727be4e1d"

# -t blue   the colourful-folder set, giving McMojave-circle-blue*
#
# No -d: upstream's argument parser shifts once too often after the -t list, so
# any option following it is swallowed and the next one errors out. Its
# non-root default destination is already the directory we want.
MCMOJAVE_ARGS=(-t blue)

# Upstream hardcodes this path and does not consult XDG_DATA_HOME, so neither
# do we; reading the variable here would just point the checks somewhere the
# icons were never written.
ICON_ROOT="${HOME}/.local/share/icons"

# install.sh emits three directories for the variant. The base one carries the
# icons; -light and -dark hold the recoloured parts and symlink the rest back
# into the base with relative paths, so all three have to stay side by side.
UPSTREAM_NAME="McMojave-circle"
BASE_NAME="${UPSTREAM_NAME}-blue"
THEME_NAME="${BASE_NAME}-dark"
BASE_DIR="${ICON_ROOT}/${BASE_NAME}"
THEME_DIR="${ICON_ROOT}/${THEME_NAME}"
STAMP="${BASE_DIR}/.nocturne-version"
STAMP_VALUE="${MCMOJAVE_COMMIT}-${MCMOJAVE_ARGS[*]}"

dry_run=0
force=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '3,13p' "$0"; exit 0 ;;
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

# Upstream seeds its theme list with the default variant before it parses any
# arguments, so -t blue builds McMojave-circle* alongside the blue set that was
# actually asked for. Nothing references it: the blue -light and -dark
# directories symlink into McMojave-circle-blue, not into the default.
prune_default_variant() {
    local dir
    for dir in "${ICON_ROOT}/${UPSTREAM_NAME}" \
               "${ICON_ROOT}/${UPSTREAM_NAME}-light" \
               "${ICON_ROOT}/${UPSTREAM_NAME}-dark"; do
        [ -d "$dir" ] || continue
        rm -rf "$dir"
        log "removed unrequested variant $(basename "$dir")"
    done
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
        log "${THEME_NAME} already installed from ${MCMOJAVE_COMMIT}"
        return 0
    fi

    if [ "$dry_run" -eq 1 ]; then
        log "would clone ${MCMOJAVE_REPO} at ${MCMOJAVE_COMMIT}"
        log "would run ./install.sh ${MCMOJAVE_ARGS[*]} into ${ICON_ROOT}"
        log "would drop the ${UPSTREAM_NAME} variant that -t blue builds alongside"
        log "would set the icon theme to ${THEME_NAME}"
        return 0
    fi

    local tmp
    tmp="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '${tmp}'" EXIT

    log "cloning McMojave-circle at ${MCMOJAVE_COMMIT}"
    git -C "$tmp" init -q mcmojave
    git -C "${tmp}/mcmojave" remote add origin "$MCMOJAVE_REPO"
    git -C "${tmp}/mcmojave" fetch -q --depth 1 origin "$MCMOJAVE_COMMIT"
    git -C "${tmp}/mcmojave" checkout -q FETCH_HEAD

    log "installing into ${ICON_ROOT}"
    mkdir -p "$ICON_ROOT"
    # install.sh removes and rewrites each theme directory it touches, so a
    # rerun after a bumped pin replaces the old icons instead of merging.
    (cd "${tmp}/mcmojave" && ./install.sh "${MCMOJAVE_ARGS[@]}")

    [ -f "${THEME_DIR}/index.theme" ] || die "install.sh produced no ${THEME_DIR}"

    prune_default_variant

    printf '%s\n' "$STAMP_VALUE" >"$STAMP"

    log "setting gsettings"
    gsettings set org.gnome.desktop.interface icon-theme "$THEME_NAME"

    log "done: ${THEME_DIR} (restart GTK apps to pick it up)"
}

main "$@"
